import CoreGraphics
import Foundation
import SnapTextCore
import Vision

struct CaptureRecognitionResult: Sendable {
    let text: String
    let barcodePayloads: [String]
    let detectedURL: URL?
    let isFromBarcode: Bool
}

enum TextRecognitionService {
    private static let supportedBarcodeSymbologies: [VNBarcodeSymbology] = [
        .qr,
        .microQR,
        .code128,
        .code39,
        .ean13,
        .ean8,
        .upce,
        .pdf417,
        .aztec,
        .dataMatrix
    ]

    static func recognizeText(in image: CGImage, keepLineBreaks: Bool) async throws -> String {
        try await recognize(in: image, keepLineBreaks: keepLineBreaks, scanBarcodes: false).text
    }

    static func recognize(
        in image: CGImage,
        keepLineBreaks: Bool,
        scanBarcodes: Bool
    ) async throws -> CaptureRecognitionResult {
        try await Task.detached(priority: .userInitiated) {
            let fullWidth = image.width
            let fullHeight = image.height
            let tiles = OCRTextLayout.makeVerticalTiles(
                imageWidth: fullWidth,
                imageHeight: fullHeight
            )

            var allTextObservations: [TiledTextObservation] = []
            var allBarcodes: [ScannedBarcode] = []

            for tile in tiles {
                let isSingleFullImageTile = tiles.count == 1
                    && Int(tile.cropRect.origin.x) == 0
                    && Int(tile.cropRect.origin.y) == 0
                    && Int(tile.cropRect.width) == fullWidth
                    && Int(tile.cropRect.height) == fullHeight

                let tileImage: CGImage
                if isSingleFullImageTile {
                    tileImage = image
                } else if let cropped = image.cropping(to: tile.cropRect) {
                    tileImage = cropped
                } else {
                    continue
                }

                let conditioned = OCRImageConditioner.condition(
                    tileImage,
                    padding: OCRImageConditioner.defaultPaddingPixels
                )

                let textRequest = makeTextRequest()
                var requests: [VNRequest] = [textRequest]
                let barcodeRequest: VNDetectBarcodesRequest?
                if scanBarcodes {
                    let request = VNDetectBarcodesRequest()
                    request.symbologies = supportedBarcodeSymbologies
                    barcodeRequest = request
                    requests.append(request)
                } else {
                    barcodeRequest = nil
                }

                let handler = VNImageRequestHandler(
                    cgImage: conditioned.image,
                    orientation: .up,
                    options: [:]
                )
                try handler.perform(requests)

                collectTextObservations(
                    from: textRequest.results ?? [],
                    tile: tile,
                    padding: conditioned.equivalentTilePadding,
                    fullWidth: fullWidth,
                    fullHeight: fullHeight,
                    into: &allTextObservations
                )

                if let barcodeResults = barcodeRequest?.results {
                    for observation in barcodeResults {
                        guard let payload = observation.payloadStringValue else {
                            continue
                        }
                        let mapped = OCRTextLayout.mapTileBoundingBox(
                            observation.boundingBox,
                            tile: tile,
                            padding: conditioned.equivalentTilePadding,
                            fullImageWidth: CGFloat(fullWidth),
                            fullImageHeight: CGFloat(fullHeight)
                        )
                        allBarcodes.append(
                            ScannedBarcode(
                                payload: payload,
                                symbology: observation.symbology.rawValue,
                                boundingBox: mapped.boundingBox
                            )
                        )
                    }
                }
            }

            if scanBarcodes {
                let uniqueBarcodes = BarcodePayloadHelper.deduplicate(allBarcodes)
                if !uniqueBarcodes.isEmpty {
                    let payloads = uniqueBarcodes.map(\.payload)
                    let combined = payloads.joined(separator: "\n")
                    let url = BarcodePayloadHelper.firstHTTPURL(inBarcodePayloads: payloads)
                    return CaptureRecognitionResult(
                        text: combined,
                        barcodePayloads: payloads,
                        detectedURL: url,
                        isFromBarcode: true
                    )
                }
            }

            if let compactedGrid = OCRImageConditioner.extractCompactedGridImage(image) {
                let gridRequest = makeTextRequest(
                    usesLanguageCorrection: false,
                    multilingual: false
                )
                let gridHandler = VNImageRequestHandler(
                    cgImage: compactedGrid.conditioned.image,
                    orientation: .up,
                    options: [:]
                )
                try gridHandler.perform([gridRequest])

                let gridBlocks: [RecognizedTextBlock] = (gridRequest.results ?? []).compactMap { observation in
                    guard let candidate = observation.topCandidates(1).first else {
                        return nil
                    }
                    return RecognizedTextBlock(
                        text: candidate.string,
                        boundingBox: observation.boundingBox
                    )
                }
                let gridText = OCRTextLayout.assemble(
                    blocks: gridBlocks,
                    keepLineBreaks: keepLineBreaks
                )
                if !gridText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    let url = BarcodePayloadHelper.extractFirstHTTPURL(from: gridText)
                    return CaptureRecognitionResult(
                        text: gridText,
                        barcodePayloads: [],
                        detectedURL: url,
                        isFromBarcode: false
                    )
                }
            }

            let primaryText = assembleText(
                from: allTextObservations,
                keepLineBreaks: keepLineBreaks
            )
            let primaryCount = nonWhitespaceCount(in: primaryText)
            let isWideStrip = OCRImageConditioner.isWideShortFormStrip(
                width: fullWidth,
                height: fullHeight
            )

            var assembled = primaryText

            if isWideStrip && primaryCount < 4 {
                let passAText = try runDigitFriendlyPass(
                    on: image,
                    suppressGridBorders: true,
                    keepLineBreaks: keepLineBreaks
                )
                let passACount = nonWhitespaceCount(in: passAText)

                var bestText = primaryText
                var bestCount = primaryCount
                if passACount > bestCount || (passACount == bestCount && passACount > 0) {
                    bestText = passAText
                    bestCount = passACount
                }

                if passACount < 4 {
                    let passBText = try runDigitFriendlyPass(
                        on: image,
                        suppressGridBorders: false,
                        keepLineBreaks: keepLineBreaks
                    )
                    let passBCount = nonWhitespaceCount(in: passBText)
                    if passBCount > bestCount {
                        bestText = passBText
                    }
                }

                assembled = bestText
            } else if allTextObservations.isEmpty,
                      fullWidth < OCRImageConditioner.smallDimensionThreshold
                        || fullHeight < OCRImageConditioner.smallDimensionThreshold {
                let fullTile = OCRImageTile(
                    index: 0,
                    cropRect: CGRect(x: 0, y: 0, width: fullWidth, height: fullHeight),
                    hasTopSeam: false,
                    hasBottomSeam: false
                )
                let recoveryConditioned = OCRImageConditioner.condition(
                    image,
                    padding: OCRImageConditioner.defaultPaddingPixels,
                    highContrastFallback: true
                )
                let recoveryRequest = makeTextRequest()
                let recoveryHandler = VNImageRequestHandler(
                    cgImage: recoveryConditioned.image,
                    orientation: .up,
                    options: [:]
                )
                try recoveryHandler.perform([recoveryRequest])
                var recoveryObservations: [TiledTextObservation] = []
                collectTextObservations(
                    from: recoveryRequest.results ?? [],
                    tile: fullTile,
                    padding: recoveryConditioned.equivalentTilePadding,
                    fullWidth: fullWidth,
                    fullHeight: fullHeight,
                    into: &recoveryObservations
                )
                assembled = assembleText(
                    from: recoveryObservations,
                    keepLineBreaks: keepLineBreaks
                )
            }

            let url = BarcodePayloadHelper.extractFirstHTTPURL(from: assembled)
            return CaptureRecognitionResult(
                text: assembled,
                barcodePayloads: [],
                detectedURL: url,
                isFromBarcode: false
            )
        }.value
    }

    private static func runDigitFriendlyPass(
        on image: CGImage,
        suppressGridBorders: Bool,
        keepLineBreaks: Bool
    ) throws -> String {
        let fullWidth = image.width
        let fullHeight = image.height
        let fullTile = OCRImageTile(
            index: 0,
            cropRect: CGRect(x: 0, y: 0, width: fullWidth, height: fullHeight),
            hasTopSeam: false,
            hasBottomSeam: false
        )
        let conditioned = OCRImageConditioner.condition(
            image,
            padding: OCRImageConditioner.defaultPaddingPixels,
            highContrastFallback: true,
            suppressGridBorders: suppressGridBorders
        )
        let request = makeTextRequest(usesLanguageCorrection: false, multilingual: false)
        let handler = VNImageRequestHandler(
            cgImage: conditioned.image,
            orientation: .up,
            options: [:]
        )
        try handler.perform([request])

        var observations: [TiledTextObservation] = []
        collectTextObservations(
            from: request.results ?? [],
            tile: fullTile,
            padding: conditioned.equivalentTilePadding,
            fullWidth: fullWidth,
            fullHeight: fullHeight,
            into: &observations
        )
        return assembleText(from: observations, keepLineBreaks: keepLineBreaks)
    }

    private static func assembleText(
        from observations: [TiledTextObservation],
        keepLineBreaks: Bool
    ) -> String {
        let blocks = OCRTextLayout.deduplicateTiledObservations(observations)
        return OCRTextLayout.assemble(blocks: blocks, keepLineBreaks: keepLineBreaks)
    }

    private static func nonWhitespaceCount(in text: String) -> Int {
        text.filter { !$0.isWhitespace }.count
    }

    private static func makeTextRequest(
        usesLanguageCorrection: Bool = true,
        multilingual: Bool = true
    ) -> VNRecognizeTextRequest {
        let request = VNRecognizeTextRequest()
        request.revision = VNRecognizeTextRequestRevision3
        request.recognitionLevel = .accurate
        request.usesLanguageCorrection = usesLanguageCorrection
        request.minimumTextHeight = 0.0

        if usesLanguageCorrection && multilingual {
            request.automaticallyDetectsLanguage = true
            let supported = try? request.supportedRecognitionLanguages()
            request.recognitionLanguages = OCRImageConditioner.resolveRecognitionLanguages(
                supportedLanguages: supported
            )
        } else {
            request.automaticallyDetectsLanguage = false
            request.recognitionLanguages = ["en-US"]
        }

        return request
    }

    private static func collectTextObservations(
        from observations: [VNRecognizedTextObservation],
        tile: OCRImageTile,
        padding: CGFloat,
        fullWidth: Int,
        fullHeight: Int,
        into results: inout [TiledTextObservation]
    ) {
        for observation in observations {
            guard let candidate = observation.topCandidates(1).first else {
                continue
            }

            let mapped = OCRTextLayout.mapTileBoundingBox(
                observation.boundingBox,
                tile: tile,
                padding: padding,
                fullImageWidth: CGFloat(fullWidth),
                fullImageHeight: CGFloat(fullHeight)
            )

            results.append(
                TiledTextObservation(
                    text: candidate.string,
                    boundingBox: mapped.boundingBox,
                    tileIndex: tile.index,
                    confidence: candidate.confidence,
                    isNearInteriorSeam: mapped.isNearInteriorSeam
                )
            )
        }
    }
}
