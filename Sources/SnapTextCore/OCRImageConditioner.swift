import CoreGraphics
import CoreImage
import CoreImage.CIFilterBuiltins
import Foundation

/// A conditioned image ready for Vision OCR/barcode recognition, along with
/// the scaling and border padding metadata needed to map bounding boxes back.
public struct ConditionedOCRImage: Sendable {
    public let image: CGImage
    public let scaleFactor: CGFloat
    public let appliedPadding: Int

    /// Border padding expressed in pre-upscale tile pixel units so
    /// `OCRTextLayout.mapTileBoundingBox` maps coordinates cleanly back to the source image.
    public var equivalentTilePadding: CGFloat {
        CGFloat(appliedPadding) / max(1.0, scaleFactor)
    }

    public init(image: CGImage, scaleFactor: CGFloat, appliedPadding: Int) {
        self.image = image
        self.scaleFactor = scaleFactor
        self.appliedPadding = appliedPadding
    }
}

/// Pre-OCR conditioning helpers: upscales small/blurry captures via Lanczos + contrast/sharpening,
/// pads edges so tight crops stay legible, and resolves multilingual Vision recognition languages.
public enum OCRImageConditioner {
    public static let defaultPaddingPixels: Int = 40
    public static let smallDimensionThreshold: Int = 300
    public static let wideFormStripMaxHeight: Int = 220
    public static let wideFormStripMinAspectRatio: CGFloat = 2.5
    public static let maxUpscaledDimension: CGFloat = 4096
    public static let defaultRecognitionLanguages: [String] = ["en-US", "fr-FR", "ms-MY", "zh-Hans"]

    public struct CompactedGridResult: Sendable {
        public let conditioned: ConditionedOCRImage
        public let dividerCount: Int
        public let nonEmptyCellCount: Int

        public init(
            conditioned: ConditionedOCRImage,
            dividerCount: Int,
            nonEmptyCellCount: Int
        ) {
            self.conditioned = conditioned
            self.dividerCount = dividerCount
            self.nonEmptyCellCount = nonEmptyCellCount
        }
    }

    public static func isWideShortFormStrip(width: Int, height: Int) -> Bool {
        guard width > 0, height > 0 else { return false }
        return height < wideFormStripMaxHeight && (CGFloat(width) / CGFloat(height)) > wideFormStripMinAspectRatio
    }

    public static func upscaleFactor(
        forWidth width: Int,
        height: Int,
        suppressGridBorders: Bool = false
    ) -> CGFloat {
        guard width > 0, height > 0 else { return 1.0 }

        if suppressGridBorders && isWideShortFormStrip(width: width, height: height) {
            let maxDimension = CGFloat(max(width, height))
            return min(4.0, max(1.0, maxUpscaledDimension / maxDimension))
        }

        if width >= smallDimensionThreshold && height >= smallDimensionThreshold {
            return 1.0
        }

        let baseScale: CGFloat = min(width, height) < 100 ? 3.0 : 2.0
        let maxDimension = CGFloat(max(width, height))
        return min(baseScale, max(1.0, maxUpscaledDimension / maxDimension))
    }

    /// Merges default multilingual recognition languages with system preferred languages,
    /// deduplicating in order and optionally filtering against Vision's supported list.
    public static func resolveRecognitionLanguages(
        preferredLanguages: [String] = Locale.preferredLanguages,
        supportedLanguages: [String]? = nil
    ) -> [String] {
        var merged: [String] = []
        var seenMerged = Set<String>()

        for language in defaultRecognitionLanguages + preferredLanguages {
            let trimmed = language.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { continue }
            let key = trimmed.lowercased()
            if seenMerged.insert(key).inserted {
                merged.append(trimmed)
            }
        }

        guard let supportedLanguages, !supportedLanguages.isEmpty else {
            return merged.isEmpty ? ["en-US"] : merged
        }

        var supportedByLower: [String: String] = [:]
        var supportedByBase: [String: String] = [:]
        for lang in supportedLanguages {
            let lower = lang.lowercased()
            if supportedByLower[lower] == nil {
                supportedByLower[lower] = lang
            }
            let base = baseLanguageCode(for: lower)
            if supportedByBase[base] == nil {
                supportedByBase[base] = lang
            }
        }

        var resolved: [String] = []
        var seenResolved = Set<String>()

        for candidate in merged {
            let lower = candidate.lowercased()
            let match = supportedByLower[lower] ?? supportedByBase[baseLanguageCode(for: lower)]
            if let match {
                let matchKey = match.lowercased()
                if seenResolved.insert(matchKey).inserted {
                    resolved.append(match)
                }
            }
        }

        return resolved.isEmpty ? ["en-US"] : resolved
    }

    /// Conditions an input image for Vision OCR: upscales and enhances small/blurry regions,
    /// optionally suppresses thin grid borders on wide form strips, and adds border padding.
    public static func condition(
        _ image: CGImage,
        padding: Int = defaultPaddingPixels,
        highContrastFallback: Bool = false,
        suppressGridBorders: Bool = false
    ) -> ConditionedOCRImage {
        let sRGB = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
        let scale = upscaleFactor(
            forWidth: image.width,
            height: image.height,
            suppressGridBorders: suppressGridBorders
        )

        var workingImage = image
        var appliedScale: CGFloat = 1.0

        if scale > 1.0 || highContrastFallback || suppressGridBorders {
            if let enhanced = enhanceWithCoreImage(
                image,
                scale: scale,
                highContrastFallback: highContrastFallback,
                suppressGridBorders: suppressGridBorders,
                colorSpace: sRGB
            ) {
                workingImage = enhanced
                appliedScale = scale
            } else if scale > 1.0,
                      let upscaled = upscaleWithCoreGraphics(
                          image,
                          scale: scale,
                          colorSpace: sRGB
                      ) {
                workingImage = upscaled
                appliedScale = scale
            }
        }

        let (paddedImage, appliedPadding) = padImage(
            workingImage,
            padding: max(0, padding),
            colorSpace: sRGB
        )

        return ConditionedOCRImage(
            image: paddedImage,
            scaleFactor: appliedScale,
            appliedPadding: appliedPadding
        )
    }

    /// Detects boxed form grid strips (horizontal cell borders + repeating vertical dividers),
    /// surgically erases the grid lines, compacts the character glyphs, upscales to ~42px cap height,
    /// and pads with a white border so Vision reads boxed sequences accurately.
    public static func extractCompactedGridImage(
        _ image: CGImage,
        padding: Int = defaultPaddingPixels
    ) -> CompactedGridResult? {
        let w = image.width
        let h = image.height
        guard w >= 30, h >= 12, h <= 600 else {
            return nil
        }

        let sRGB = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
        var buf = [UInt8](repeating: 255, count: w * h * 4)

        let drew = buf.withUnsafeMutableBytes { rawPtr -> Bool in
            guard let baseAddress = rawPtr.baseAddress,
                  let ctx = CGContext(
                      data: baseAddress,
                      width: w,
                      height: h,
                      bitsPerComponent: 8,
                      bytesPerRow: w * 4,
                      space: sRGB,
                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
                  ) else {
                return false
            }
            ctx.setFillColor(CGColor(colorSpace: sRGB, components: [1, 1, 1, 1])!)
            ctx.fill(CGRect(x: 0, y: 0, width: w, height: h))
            ctx.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
            return true
        }
        guard drew else { return nil }

        @inline(__always)
        func luma(_ x: Int, _ y: Int) -> Double {
            let i = (y * w + x) * 4
            return 0.2126 * Double(buf[i]) + 0.7152 * Double(buf[i + 1]) + 0.0722 * Double(buf[i + 2])
        }

        var lumas = [Double]()
        lumas.reserveCapacity(w * h)
        for y in 0..<h {
            for x in 0..<w {
                lumas.append(luma(x, y))
            }
        }
        lumas.sort()
        let bgLuma = lumas[Int(Double(lumas.count - 1) * 0.80)]
        guard bgLuma >= 170.0 else {
            return nil
        }

        let borderThreshold = min(225.0, max(90.0, bgLuma - 38.0))
        let inkThreshold = min(210.0, max(80.0, bgLuma - 50.0))

        // 1. Detect horizontal grid border rows via longest contiguous dark run (tolerating <= 2px gaps).
        struct HorizontalBorderRow {
            let y: Int
            let minX: Int
            let maxX: Int
        }

        let minHBorderLength = max(40, Int(Double(w) * 0.25))
        var detectedHRows: [HorizontalBorderRow] = []

        for y in 0..<h {
            var bestRunStart = 0
            var bestRunEnd = -1
            var bestRunLen = 0
            var curStart = -1
            var lastDarkX = -1
            var gapCount = 0

            for x in 0..<w {
                if luma(x, y) < borderThreshold {
                    if curStart < 0 {
                        curStart = x
                    }
                    lastDarkX = x
                    gapCount = 0
                } else if curStart >= 0 {
                    gapCount += 1
                    if gapCount > 2 {
                        let len = lastDarkX - curStart + 1
                        if len > bestRunLen {
                            bestRunLen = len
                            bestRunStart = curStart
                            bestRunEnd = lastDarkX
                        }
                        curStart = -1
                        gapCount = 0
                    }
                }
            }
            if curStart >= 0 {
                let len = lastDarkX - curStart + 1
                if len > bestRunLen {
                    bestRunLen = len
                    bestRunStart = curStart
                    bestRunEnd = lastDarkX
                }
            }

            if bestRunLen >= minHBorderLength && bestRunEnd >= bestRunStart {
                detectedHRows.append(HorizontalBorderRow(y: y, minX: bestRunStart, maxX: bestRunEnd))
            }
        }

        struct HorizontalBorderBand {
            var rows: ClosedRange<Int>
            var minX: Int
            var maxX: Int
        }

        var hBands: [HorizontalBorderBand] = []
        for row in detectedHRows {
            if let lastIdx = hBands.indices.last, row.y == hBands[lastIdx].rows.upperBound + 1 {
                hBands[lastIdx].rows = hBands[lastIdx].rows.lowerBound...row.y
                hBands[lastIdx].minX = min(hBands[lastIdx].minX, row.minX)
                hBands[lastIdx].maxX = max(hBands[lastIdx].maxX, row.maxX)
            } else {
                hBands.append(HorizontalBorderBand(rows: row.y...row.y, minX: row.minX, maxX: row.maxX))
            }
        }

        // 2. Evaluate candidate interior bands strictly between horizontal borders (never outer white margins).
        struct CandidateBand {
            let topY: Int
            let bottomY: Int
            let minX: Int
            let maxX: Int
            let hasTopBorder: Bool
            let hasBottomBorder: Bool
            let topBorderH: Int
            let bottomBorderH: Int
        }

        func detectDividers(in band: CandidateBand) -> [ClosedRange<Int>] {
            let bandH = band.bottomY - band.topY + 1
            guard bandH >= 6, band.maxX > band.minX else { return [] }

            let spanWidth = band.maxX - band.minX + 1
            var isVBorder = [Bool](repeating: false, count: spanWidth)

            for offset in 0..<spanWidth {
                let x = band.minX + offset
                var darkCount = 0
                var maxRun = 0
                var curRun = 0
                for y in band.topY...band.bottomY {
                    if luma(x, y) < borderThreshold {
                        darkCount += 1
                        curRun += 1
                        if curRun > maxRun {
                            maxRun = curRun
                        }
                    } else {
                        curRun = 0
                    }
                }
                if Double(darkCount) >= Double(bandH) * 0.70 && Double(maxRun) >= Double(bandH) * 0.60 {
                    isVBorder[offset] = true
                }
            }

            var dividers: [ClosedRange<Int>] = []
            let maxDividerWidth = max(8, spanWidth / 15)
            var offset = 0
            while offset < spanWidth {
                if isVBorder[offset] {
                    let startOffset = offset
                    while offset + 1 < spanWidth && isVBorder[offset + 1] {
                        offset += 1
                    }
                    let range = (band.minX + startOffset)...(band.minX + offset)
                    if range.count <= maxDividerWidth {
                        dividers.append(range)
                    }
                }
                offset += 1
            }

            guard dividers.count >= 3 else { return [] }
            let gridWidth = dividers.last!.upperBound - dividers.first!.lowerBound
            guard Double(gridWidth) / Double(bandH) >= 1.8 else { return [] }
            return dividers
        }

        var interBorderCandidates: [CandidateBand] = []
        if hBands.count >= 2 {
            for i in 0..<(hBands.count - 1) {
                let topY = hBands[i].rows.upperBound + 1
                let bottomY = hBands[i + 1].rows.lowerBound - 1
                let bandH = bottomY - topY + 1
                guard bandH >= 6 && bandH <= 180 else { continue }
                let minX = max(0, min(hBands[i].minX, hBands[i + 1].minX))
                let maxX = min(w - 1, max(hBands[i].maxX, hBands[i + 1].maxX))
                interBorderCandidates.append(
                    CandidateBand(
                        topY: topY,
                        bottomY: bottomY,
                        minX: minX,
                        maxX: maxX,
                        hasTopBorder: true,
                        hasBottomBorder: true,
                        topBorderH: hBands[i].rows.count,
                        bottomBorderH: hBands[i + 1].rows.count
                    )
                )
            }
        }

        var bestBand: CandidateBand?
        var bestDividers: [ClosedRange<Int>] = []

        for candidate in interBorderCandidates {
            let dividers = detectDividers(in: candidate)
            guard !dividers.isEmpty else { continue }
            let candidateH = candidate.bottomY - candidate.topY + 1
            let currentBestH = bestBand.map { $0.bottomY - $0.topY + 1 } ?? 0
            if dividers.count > bestDividers.count ||
                (dividers.count == bestDividers.count && candidateH > currentBestH) {
                bestBand = candidate
                bestDividers = dividers
            }
        }

        if bestBand == nil {
            let fullCandidate = CandidateBand(
                topY: 0,
                bottomY: h - 1,
                minX: 0,
                maxX: w - 1,
                hasTopBorder: false,
                hasBottomBorder: false,
                topBorderH: 0,
                bottomBorderH: 0
            )
            let dividers = detectDividers(in: fullCandidate)
            if !dividers.isEmpty {
                bestBand = fullCandidate
                bestDividers = dividers
            }
        }

        guard let band = bestBand, bestDividers.count >= 3 else {
            return nil
        }

        // 3. Extract non-empty cell glyph ink spans with scale-aware inward margins.
        let sortedDividerWidths = bestDividers.map(\.count).sorted()
        let medianDividerWidth = sortedDividerWidths[sortedDividerWidths.count / 2]
        let insetX = min(2, max(1, medianDividerWidth))
        let insetTop = band.hasTopBorder ? min(2, max(1, band.topBorderH)) : 0
        let insetBottom = band.hasBottomBorder ? min(2, max(1, band.bottomBorderH)) : 0

        let interiorTop = min(band.bottomY, band.topY + insetTop)
        let interiorBottom = max(interiorTop, band.bottomY - insetBottom)

        var candidateRanges: [ClosedRange<Int>] = []
        let leadingEnd = bestDividers[0].lowerBound - 1 - insetX
        if leadingEnd - band.minX + 1 >= 3 {
            candidateRanges.append(band.minX...leadingEnd)
        }
        for i in 0..<(bestDividers.count - 1) {
            let cellL = bestDividers[i].upperBound + 1 + insetX
            let cellR = bestDividers[i + 1].lowerBound - 1 - insetX
            if cellL <= cellR {
                candidateRanges.append(cellL...cellR)
            }
        }
        let trailingStart = bestDividers.last!.upperBound + 1 + insetX
        if band.maxX - trailingStart + 1 >= 3 {
            candidateRanges.append(trailingStart...band.maxX)
        }

        struct CellInkSpan {
            let minX: Int
            let maxX: Int
        }

        var rawCells: [CellInkSpan?] = []
        rawCells.reserveCapacity(candidateRanges.count)
        var globalInkMinY = Int.max
        var globalInkMaxY = Int.min

        for range in candidateRanges {
            var darkPixels = 0
            var minX = Int.max
            var maxX = Int.min
            for x in range {
                for y in interiorTop...interiorBottom where luma(x, y) < inkThreshold {
                    darkPixels += 1
                    if x < minX { minX = x }
                    if x > maxX { maxX = x }
                    if y < globalInkMinY { globalInkMinY = y }
                    if y > globalInkMaxY { globalInkMaxY = y }
                }
            }
            if darkPixels >= 2 && minX <= maxX {
                rawCells.append(CellInkSpan(minX: minX, maxX: maxX))
            } else {
                rawCells.append(nil)
            }
        }

        guard let firstNonEmpty = rawCells.firstIndex(where: { $0 != nil }),
              let lastNonEmpty = rawCells.lastIndex(where: { $0 != nil }) else {
            return nil
        }

        let trimmedCells = Array(rawCells[firstNonEmpty...lastNonEmpty])
        let nonEmptyCells = trimmedCells.compactMap { $0 }
        guard nonEmptyCells.count >= 2, globalInkMinY <= globalInkMaxY else {
            return nil
        }

        // 4. Render compacted white-background strip without borders.
        let sortedWidths = nonEmptyCells.map { $0.maxX - $0.minX + 1 }.sorted()
        let medianInkWidth = sortedWidths[sortedWidths.count / 2]
        let kern = max(2, Int((Double(medianInkWidth) * 0.45).rounded()))
        let wordSpace = max(kern * 3, Int((Double(medianInkWidth) * 1.6).rounded()))

        var contentWidth = 0
        var hasPlacedFirst = false
        var sawInteriorEmptyGap = false
        for cell in trimmedCells {
            if let span = cell {
                if hasPlacedFirst {
                    contentWidth += sawInteriorEmptyGap ? wordSpace : kern
                }
                contentWidth += (span.maxX - span.minX + 1)
                hasPlacedFirst = true
                sawInteriorEmptyGap = false
            } else if hasPlacedFirst {
                sawInteriorEmptyGap = true
            }
        }

        let interiorH = interiorBottom - interiorTop + 1
        let padX = max(6, medianInkWidth)
        let padY = max(4, interiorH / 3)
        let compactedW = contentWidth + padX * 2
        let compactedH = interiorH + padY * 2

        var outBuf = [UInt8](repeating: 255, count: compactedW * compactedH * 4)
        var cursorX = padX
        hasPlacedFirst = false
        sawInteriorEmptyGap = false

        let fringeCutoff = bgLuma - 22.0
        for cell in trimmedCells {
            if let span = cell {
                if hasPlacedFirst {
                    cursorX += sawInteriorEmptyGap ? wordSpace : kern
                }
                let spanW = span.maxX - span.minX + 1
                for srcY in interiorTop...interiorBottom {
                    let dstY = padY + (srcY - interiorTop)
                    for dx in 0..<spanW {
                        let srcX = span.minX + dx
                        if luma(srcX, srcY) < fringeCutoff {
                            let srcIdx = (srcY * w + srcX) * 4
                            let dstIdx = (dstY * compactedW + (cursorX + dx)) * 4
                            outBuf[dstIdx] = buf[srcIdx]
                            outBuf[dstIdx + 1] = buf[srcIdx + 1]
                            outBuf[dstIdx + 2] = buf[srcIdx + 2]
                            outBuf[dstIdx + 3] = 255
                        }
                    }
                }
                cursorX += spanW
                hasPlacedFirst = true
                sawInteriorEmptyGap = false
            } else if hasPlacedFirst {
                sawInteriorEmptyGap = true
            }
        }

        let compactedImage: CGImage? = outBuf.withUnsafeMutableBytes { rawPtr in
            guard let baseAddress = rawPtr.baseAddress,
                  let outCtx = CGContext(
                      data: baseAddress,
                      width: compactedW,
                      height: compactedH,
                      bitsPerComponent: 8,
                      bytesPerRow: compactedW * 4,
                      space: sRGB,
                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
                  ) else {
                return nil
            }
            return outCtx.makeImage()
        }
        guard let compactedImage else { return nil }

        // 5. Upscale glyphs to ~42px cap height and add white outer padding.
        let inkHeight = max(1, globalInkMaxY - globalInkMinY + 1)
        let desiredScale = min(6.0, max(4.0, (42.0 / CGFloat(inkHeight)).rounded()))
        let targetScale = min(
            desiredScale,
            max(1.0, maxUpscaledDimension / CGFloat(max(compactedW, compactedH)))
        )

        var workingImage = compactedImage
        var appliedScale: CGFloat = 1.0
        if let enhanced = enhanceGridWithCoreImage(
            compactedImage,
            scale: targetScale,
            colorSpace: sRGB
        ) {
            workingImage = enhanced
            appliedScale = targetScale
        } else if let upscaled = upscaleWithCoreGraphics(
            compactedImage,
            scale: targetScale,
            colorSpace: sRGB
        ) {
            workingImage = upscaled
            appliedScale = targetScale
        }

        let cleanPadding = max(0, padding)
        let (finalImage, appliedPadding) = padWithWhite(
            workingImage,
            padding: cleanPadding,
            colorSpace: sRGB
        )

        return CompactedGridResult(
            conditioned: ConditionedOCRImage(
                image: finalImage,
                scaleFactor: appliedScale,
                appliedPadding: appliedPadding
            ),
            dividerCount: bestDividers.count,
            nonEmptyCellCount: nonEmptyCells.count
        )
    }

    private static func enhanceGridWithCoreImage(
        _ image: CGImage,
        scale: CGFloat,
        colorSpace: CGColorSpace
    ) -> CGImage? {
        let targetWidth = max(1, Int((CGFloat(image.width) * scale).rounded()))
        let targetHeight = max(1, Int((CGFloat(image.height) * scale).rounded()))
        let targetExtent = CGRect(x: 0, y: 0, width: targetWidth, height: targetHeight)

        var ciImage = CIImage(cgImage: image)
        if scale > 1.0 {
            let lanczos = CIFilter.lanczosScaleTransform()
            lanczos.inputImage = ciImage
            lanczos.scale = Float(scale)
            lanczos.aspectRatio = 1.0
            if let output = lanczos.outputImage {
                ciImage = output
            }
        }

        let colorControls = CIFilter.colorControls()
        colorControls.inputImage = ciImage
        colorControls.contrast = 1.45
        colorControls.brightness = 0.0
        colorControls.saturation = 0.0
        if let output = colorControls.outputImage {
            ciImage = output
        }

        let unsharpMask = CIFilter.unsharpMask()
        unsharpMask.inputImage = ciImage.clampedToExtent()
        unsharpMask.radius = 1.4
        unsharpMask.intensity = 0.75
        if let output = unsharpMask.outputImage {
            ciImage = output.cropped(to: targetExtent)
        } else {
            ciImage = ciImage.cropped(to: targetExtent)
        }

        let hardwareContext = CIContext(options: [.workingColorSpace: colorSpace])
        if let rendered = hardwareContext.createCGImage(
            ciImage,
            from: targetExtent,
            format: .RGBA8,
            colorSpace: colorSpace
        ) {
            return rendered
        }

        let softwareContext = CIContext(options: [
            .workingColorSpace: colorSpace,
            .useSoftwareRenderer: true
        ])
        return softwareContext.createCGImage(
            ciImage,
            from: targetExtent,
            format: .RGBA8,
            colorSpace: colorSpace
        )
    }

    private static func padWithWhite(
        _ image: CGImage,
        padding: Int,
        colorSpace: CGColorSpace
    ) -> (image: CGImage, appliedPadding: Int) {
        let width = image.width
        let height = image.height
        guard width > 0, height > 0, padding > 0 else {
            return (image, 0)
        }

        let paddedWidth = width + padding * 2
        let paddedHeight = height + padding * 2

        guard let ctx = CGContext(
            data: nil,
            width: paddedWidth,
            height: paddedHeight,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else {
            return (image, 0)
        }

        ctx.setFillColor(CGColor(colorSpace: colorSpace, components: [1, 1, 1, 1])!)
        ctx.fill(CGRect(x: 0, y: 0, width: paddedWidth, height: paddedHeight))
        ctx.draw(image, in: CGRect(x: padding, y: padding, width: width, height: height))

        guard let padded = ctx.makeImage() else {
            return (image, 0)
        }
        return (padded, padding)
    }

    private static func baseLanguageCode(for identifier: String) -> String {
        if let separator = identifier.firstIndex(where: { $0 == "-" || $0 == "_" }) {
            return String(identifier[..<separator])
        }
        return identifier
    }

    private static func enhanceWithCoreImage(
        _ image: CGImage,
        scale: CGFloat,
        highContrastFallback: Bool,
        suppressGridBorders: Bool,
        colorSpace: CGColorSpace
    ) -> CGImage? {
        let targetWidth = max(1, Int((CGFloat(image.width) * scale).rounded()))
        let targetHeight = max(1, Int((CGFloat(image.height) * scale).rounded()))
        let targetExtent = CGRect(x: 0, y: 0, width: targetWidth, height: targetHeight)

        var ciImage = CIImage(cgImage: image)

        if scale > 1.0 {
            let lanczos = CIFilter.lanczosScaleTransform()
            lanczos.inputImage = ciImage
            lanczos.scale = Float(scale)
            lanczos.aspectRatio = 1.0
            if let output = lanczos.outputImage {
                ciImage = output
            }
        }

        if suppressGridBorders {
            let morphMax = CIFilter.morphologyMaximum()
            morphMax.inputImage = ciImage.clampedToExtent()
            morphMax.radius = 2.0
            if let output = morphMax.outputImage {
                ciImage = output.cropped(to: targetExtent)
            }

            let colorControls = CIFilter.colorControls()
            colorControls.inputImage = ciImage
            colorControls.contrast = 1.7
            colorControls.brightness = 0.05
            colorControls.saturation = 0.0
            if let output = colorControls.outputImage {
                ciImage = output
            }

            let unsharpMask = CIFilter.unsharpMask()
            unsharpMask.inputImage = ciImage.clampedToExtent()
            unsharpMask.radius = 1.6
            unsharpMask.intensity = 0.85
            if let output = unsharpMask.outputImage {
                ciImage = output.cropped(to: targetExtent)
            } else {
                ciImage = ciImage.cropped(to: targetExtent)
            }
        } else {
            let colorControls = CIFilter.colorControls()
            colorControls.inputImage = ciImage
            colorControls.contrast = highContrastFallback ? 1.65 : 1.25
            colorControls.brightness = highContrastFallback ? 0.04 : 0.02
            colorControls.saturation = highContrastFallback ? 0.0 : 0.2
            if let output = colorControls.outputImage {
                ciImage = output
            }

            let unsharpMask = CIFilter.unsharpMask()
            unsharpMask.inputImage = ciImage.clampedToExtent()
            unsharpMask.radius = highContrastFallback ? 2.2 : 1.8
            unsharpMask.intensity = highContrastFallback ? 1.1 : 0.75
            if let output = unsharpMask.outputImage {
                ciImage = output.cropped(to: targetExtent)
            } else {
                ciImage = ciImage.cropped(to: targetExtent)
            }
        }

        let hardwareContext = CIContext(options: [.workingColorSpace: colorSpace])
        if let rendered = hardwareContext.createCGImage(
            ciImage,
            from: targetExtent,
            format: .RGBA8,
            colorSpace: colorSpace
        ) {
            return rendered
        }

        let softwareContext = CIContext(options: [
            .workingColorSpace: colorSpace,
            .useSoftwareRenderer: true
        ])
        return softwareContext.createCGImage(
            ciImage,
            from: targetExtent,
            format: .RGBA8,
            colorSpace: colorSpace
        )
    }

    private static func upscaleWithCoreGraphics(
        _ image: CGImage,
        scale: CGFloat,
        colorSpace: CGColorSpace
    ) -> CGImage? {
        let targetWidth = max(1, Int((CGFloat(image.width) * scale).rounded()))
        let targetHeight = max(1, Int((CGFloat(image.height) * scale).rounded()))

        guard let ctx = CGContext(
            data: nil,
            width: targetWidth,
            height: targetHeight,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else {
            return nil
        }

        ctx.interpolationQuality = .high
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: targetWidth, height: targetHeight))
        return ctx.makeImage()
    }

    private static func padImage(
        _ image: CGImage,
        padding: Int,
        colorSpace: CGColorSpace
    ) -> (image: CGImage, appliedPadding: Int) {
        let width = image.width
        let height = image.height
        guard width > 0, height > 0, padding > 0 else {
            return (image, 0)
        }

        let paddedWidth = width + padding * 2
        let paddedHeight = height + padding * 2

        guard let ctx = CGContext(
            data: nil,
            width: paddedWidth,
            height: paddedHeight,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else {
            return (image, 0)
        }

        let borderColor = resolvedBorderColor(for: image, colorSpace: colorSpace)
        ctx.setFillColor(borderColor)
        ctx.fill(CGRect(x: 0, y: 0, width: paddedWidth, height: paddedHeight))
        ctx.draw(image, in: CGRect(x: padding, y: padding, width: width, height: height))

        guard let padded = ctx.makeImage() else {
            return (image, 0)
        }
        return (padded, padding)
    }

    private static func resolvedBorderColor(
        for image: CGImage,
        colorSpace: CGColorSpace
    ) -> CGColor {
        let white = CGColor(colorSpace: colorSpace, components: [1, 1, 1, 1])!
        let w = image.width
        let h = image.height
        guard w >= 1, h >= 1 else { return white }

        let samplePoints: [(Int, Int)] = [
            (0, 0),
            (w - 1, 0),
            (0, h - 1),
            (w - 1, h - 1),
            (w / 2, 0),
            (w / 2, h - 1),
            (0, h / 2),
            (w - 1, h / 2)
        ]

        var pixelBuffer = [UInt8](repeating: 255, count: samplePoints.count * 4)
        let bytesPerRow = samplePoints.count * 4

        let drew = pixelBuffer.withUnsafeMutableBytes { rawPtr -> Bool in
            guard let baseAddress = rawPtr.baseAddress,
                  let ctx = CGContext(
                      data: baseAddress,
                      width: samplePoints.count,
                      height: 1,
                      bitsPerComponent: 8,
                      bytesPerRow: bytesPerRow,
                      space: colorSpace,
                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
                  ) else {
                return false
            }

            ctx.interpolationQuality = .none
            for (index, point) in samplePoints.enumerated() {
                let pixelCrop = CGRect(x: point.0, y: point.1, width: 1, height: 1)
                if let sample = image.cropping(to: pixelCrop) {
                    ctx.draw(sample, in: CGRect(x: index, y: 0, width: 1, height: 1))
                }
            }
            return true
        }

        guard drew else { return white }

        var reds: [UInt8] = []
        var greens: [UInt8] = []
        var blues: [UInt8] = []
        reds.reserveCapacity(samplePoints.count)
        greens.reserveCapacity(samplePoints.count)
        blues.reserveCapacity(samplePoints.count)

        for i in 0..<samplePoints.count {
            let offset = i * 4
            let a = pixelBuffer[offset + 3]
            if a == 0 {
                reds.append(255)
                greens.append(255)
                blues.append(255)
            } else {
                reds.append(pixelBuffer[offset])
                greens.append(pixelBuffer[offset + 1])
                blues.append(pixelBuffer[offset + 2])
            }
        }

        reds.sort()
        greens.sort()
        blues.sort()

        let mid = samplePoints.count / 2
        let r = CGFloat(reds[mid]) / 255.0
        let g = CGFloat(greens[mid]) / 255.0
        let b = CGFloat(blues[mid]) / 255.0

        let luminance = 0.2126 * r + 0.7152 * g + 0.0722 * b
        if luminance >= 0.35 {
            return white
        }

        return CGColor(colorSpace: colorSpace, components: [r, g, b, 1.0]) ?? white
    }
}
