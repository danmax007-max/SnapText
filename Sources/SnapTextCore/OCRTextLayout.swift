import CoreGraphics
import Foundation

/// A recognized text block in Apple Vision normalized coordinates
/// (origin at bottom-left, x and y in [0, 1]).
public struct RecognizedTextBlock: Sendable, Equatable {
    public let text: String
    public let boundingBox: CGRect

    public init(text: String, boundingBox: CGRect) {
        self.text = text
        self.boundingBox = boundingBox
    }
}

/// A vertical tile slice of a source image in top-left pixel coordinates.
public struct OCRImageTile: Sendable, Equatable {
    public let index: Int
    public let cropRect: CGRect
    public let hasTopSeam: Bool
    public let hasBottomSeam: Bool

    public init(index: Int, cropRect: CGRect, hasTopSeam: Bool, hasBottomSeam: Bool) {
        self.index = index
        self.cropRect = cropRect
        self.hasTopSeam = hasTopSeam
        self.hasBottomSeam = hasBottomSeam
    }
}

/// A Vision observation mapped into full-image normalized bottom-left coordinates
/// with tile provenance for overlap deduplication.
public struct TiledTextObservation: Sendable, Equatable {
    public let text: String
    public let boundingBox: CGRect
    public let tileIndex: Int
    public let confidence: Float
    public let isNearInteriorSeam: Bool

    public init(
        text: String,
        boundingBox: CGRect,
        tileIndex: Int,
        confidence: Float,
        isNearInteriorSeam: Bool
    ) {
        self.text = text
        self.boundingBox = boundingBox
        self.tileIndex = tileIndex
        self.confidence = confidence
        self.isNearInteriorSeam = isNearInteriorSeam
    }
}

/// Assembles Vision text observations into logical top-to-bottom,
/// left-to-right reading order and merges overlapping OCR tiles.
public enum OCRTextLayout {
    private struct Row {
        var blocks: [RecognizedTextBlock]
        var sumMinY: CGFloat
        var sumMidY: CGFloat
        var sumHeight: CGFloat

        var averageMinY: CGFloat {
            sumMinY / CGFloat(blocks.count)
        }

        var averageMidY: CGFloat {
            sumMidY / CGFloat(blocks.count)
        }

        var averageHeight: CGFloat {
            sumHeight / CGFloat(blocks.count)
        }

        var bandMinY: CGFloat {
            averageMidY - averageHeight * 0.5
        }

        var bandMaxY: CGFloat {
            averageMidY + averageHeight * 0.5
        }

        init(firstBlock: RecognizedTextBlock) {
            self.blocks = [firstBlock]
            self.sumMinY = firstBlock.boundingBox.minY
            self.sumMidY = firstBlock.boundingBox.midY
            self.sumHeight = firstBlock.boundingBox.height
        }

        mutating func append(_ block: RecognizedTextBlock) {
            blocks.append(block)
            sumMinY += block.boundingBox.minY
            sumMidY += block.boundingBox.midY
            sumHeight += block.boundingBox.height
        }

        func verticalDistance(to block: RecognizedTextBlock) -> CGFloat {
            abs(block.boundingBox.midY - averageMidY)
        }

        func belongs(_ block: RecognizedTextBlock) -> Bool {
            // Do not merge lines that are vertically stacked in the same column.
            for existing in blocks {
                let hOverlap = max(
                    0,
                    min(existing.boundingBox.maxX, block.boundingBox.maxX) - max(existing.boundingBox.minX, block.boundingBox.minX)
                )
                let minWidth = max(0.0001, min(existing.boundingBox.width, block.boundingBox.width))
                if hOverlap >= 0.45 * minWidth {
                    return false
                }
            }

            let rowAvgMidY = averageMidY
            let rowAvgMinY = averageMinY
            let rowAvgHeight = averageHeight
            let minHeight = max(0.0001, min(rowAvgHeight, block.boundingBox.height))
            let avgHeight = max(0.0001, (rowAvgHeight + block.boundingBox.height) * 0.5)
            let maxHeight = max(0.0001, max(rowAvgHeight, block.boundingBox.height))

            let vOverlap = max(
                0,
                min(bandMaxY, block.boundingBox.maxY) - max(bandMinY, block.boundingBox.minY)
            )

            if vOverlap >= 0.40 * minHeight {
                return true
            }

            if abs(block.boundingBox.midY - rowAvgMidY) <= 0.50 * avgHeight {
                return true
            }

            if vOverlap > 0 && abs(block.boundingBox.minY - rowAvgMinY) <= 0.30 * maxHeight {
                return true
            }

            return false
        }
    }

    // MARK: - Vertical Tiling & Overlap Merging

    /// Splits tall images into overlapping vertical slices so Vision's detector
    /// retains high recall across long multi-paragraph captures.
    public static func makeVerticalTiles(
        imageWidth: Int,
        imageHeight: Int,
        maxTileHeight: Int = 768,
        overlap: Int = 192
    ) -> [OCRImageTile] {
        guard imageWidth > 0, imageHeight > 0 else {
            return []
        }

        if imageHeight <= 900 || maxTileHeight <= overlap || maxTileHeight <= 0 {
            return [
                OCRImageTile(
                    index: 0,
                    cropRect: CGRect(x: 0, y: 0, width: imageWidth, height: imageHeight),
                    hasTopSeam: false,
                    hasBottomSeam: false
                )
            ]
        }

        let step = maxTileHeight - overlap
        var tiles: [OCRImageTile] = []
        var tileTop = 0
        var index = 0

        while true {
            let rawBottom = tileTop + maxTileHeight
            if rawBottom >= imageHeight {
                let clampedHeight = min(maxTileHeight, imageHeight)
                let clampedTop = imageHeight - clampedHeight
                tiles.append(
                    OCRImageTile(
                        index: index,
                        cropRect: CGRect(
                            x: 0,
                            y: clampedTop,
                            width: imageWidth,
                            height: clampedHeight
                        ),
                        hasTopSeam: clampedTop > 0,
                        hasBottomSeam: false
                    )
                )
                break
            } else {
                tiles.append(
                    OCRImageTile(
                        index: index,
                        cropRect: CGRect(
                            x: 0,
                            y: tileTop,
                            width: imageWidth,
                            height: maxTileHeight
                        ),
                        hasTopSeam: tileTop > 0,
                        hasBottomSeam: true
                    )
                )
                tileTop += step
                index += 1
            }
        }

        return tiles
    }

    /// Maps a padded tile's normalized Vision bounding box (bottom-left origin)
    /// into full-image Vision normalized coordinates and flags interior seam proximity.
    public static func mapTileBoundingBox(
        _ paddedBox: CGRect,
        tile: OCRImageTile,
        padding: CGFloat,
        fullImageWidth: CGFloat,
        fullImageHeight: CGFloat
    ) -> (boundingBox: CGRect, isNearInteriorSeam: Bool) {
        guard fullImageWidth > 0, fullImageHeight > 0,
              tile.cropRect.width > 0, tile.cropRect.height > 0 else {
            return (.zero, false)
        }

        let tileWidth = tile.cropRect.width
        let tileHeight = tile.cropRect.height
        let paddedWidth = tileWidth + 2 * padding
        let paddedHeight = tileHeight + 2 * padding

        let tileLocalMinX = paddedBox.minX * paddedWidth - padding
        let tileLocalMaxX = paddedBox.maxX * paddedWidth - padding
        let tileLocalMinY = paddedBox.minY * paddedHeight - padding
        let tileLocalMaxY = paddedBox.maxY * paddedHeight - padding

        let seamMargin: CGFloat = 12
        let nearBottomSeam = tile.hasBottomSeam && tileLocalMinY <= seamMargin
        let nearTopSeam = tile.hasTopSeam && (tileHeight - tileLocalMaxY) <= seamMargin
        let isNearInteriorSeam = nearBottomSeam || nearTopSeam

        let clampedMinX = min(max(0, tileLocalMinX), tileWidth)
        let clampedMaxX = min(max(clampedMinX, tileLocalMaxX), tileWidth)
        let clampedMinY = min(max(0, tileLocalMinY), tileHeight)
        let clampedMaxY = min(max(clampedMinY, tileLocalMaxY), tileHeight)

        let tileBottomFromTop = tile.cropRect.maxY
        let fullMinY = ((fullImageHeight - tileBottomFromTop) + clampedMinY) / fullImageHeight
        let fullHeight = (clampedMaxY - clampedMinY) / fullImageHeight
        let fullMinX = (tile.cropRect.minX + clampedMinX) / fullImageWidth
        let fullWidth = (clampedMaxX - clampedMinX) / fullImageWidth

        let mapped = CGRect(
            x: fullMinX,
            y: fullMinY,
            width: fullWidth,
            height: fullHeight
        )
        return (mapped, isNearInteriorSeam)
    }

    /// Deduplicates observations captured across overlapping tiles while never
    /// discarding distinct detections within the same tile.
    public static func deduplicateTiledObservations(
        _ observations: [TiledTextObservation]
    ) -> [RecognizedTextBlock] {
        let cleaned: [TiledTextObservation] = observations.compactMap { item in
            let trimmed = item.text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { return nil }
            return TiledTextObservation(
                text: trimmed,
                boundingBox: item.boundingBox,
                tileIndex: item.tileIndex,
                confidence: item.confidence,
                isNearInteriorSeam: item.isNearInteriorSeam
            )
        }

        var kept: [TiledTextObservation] = []

        for candidate in cleaned {
            let matchingIndices = kept.indices.filter { index in
                kept[index].tileIndex != candidate.tileIndex &&
                areDuplicateObservations(kept[index].boundingBox, candidate.boundingBox)
            }

            if matchingIndices.isEmpty {
                kept.append(candidate)
            } else if matchingIndices.count == 1 {
                let existingIndex = matchingIndices[0]
                if shouldPrefer(candidate, over: kept[existingIndex]) {
                    kept[existingIndex] = candidate
                }
            } else {
                if matchingIndices.allSatisfy({ shouldPrefer(candidate, over: kept[$0]) }) {
                    let firstIndex = matchingIndices[0]
                    kept[firstIndex] = candidate
                    for index in matchingIndices.dropFirst().reversed() {
                        kept.remove(at: index)
                    }
                }
            }
        }

        return kept.map { RecognizedTextBlock(text: $0.text, boundingBox: $0.boundingBox) }
    }

    private static func areDuplicateObservations(_ lhs: CGRect, _ rhs: CGRect) -> Bool {
        let minHeight = min(lhs.height, rhs.height)
        let minWidth = min(lhs.width, rhs.width)
        guard minHeight > 0, minWidth > 0 else { return false }

        let vOverlap = max(0, min(lhs.maxY, rhs.maxY) - max(lhs.minY, rhs.minY))
        let hOverlap = max(0, min(lhs.maxX, rhs.maxX) - max(lhs.minX, rhs.minX))

        return vOverlap >= 0.5 * minHeight && hOverlap >= 0.5 * minWidth
    }

    private static func shouldPrefer(_ candidate: TiledTextObservation, over existing: TiledTextObservation) -> Bool {
        if candidate.isNearInteriorSeam != existing.isNearInteriorSeam {
            return !candidate.isNearInteriorSeam
        }

        let candText = candidate.text
        let existText = existing.text
        if candText.count != existText.count {
            if candText.localizedCaseInsensitiveContains(existText) {
                return true
            }
            if existText.localizedCaseInsensitiveContains(candText) {
                return false
            }
        }

        if candidate.confidence != existing.confidence {
            return candidate.confidence > existing.confidence
        }

        return candText.count > existText.count
    }

    // MARK: - Reading-Order Assembly

    /// Assembles recognized blocks into reading order.
    /// - Parameters:
    ///   - blocks: Recognized text blocks in Vision bottom-left normalized coordinates.
    ///   - keepLineBreaks: When true, preserves line breaks between visual rows,
    ///     inserts blank lines (`\n\n`) at paragraph gaps, and inserts tabs between
    ///     well-separated columns on the same row. When false, joins all content into
    ///     a single clean paragraph/string.
    public static func assemble(blocks: [RecognizedTextBlock], keepLineBreaks: Bool) -> String {
        let cleanedBlocks: [RecognizedTextBlock] = blocks.compactMap { block in
            let trimmed = block.text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { return nil }
            return RecognizedTextBlock(text: trimmed, boundingBox: block.boundingBox)
        }

        guard !cleanedBlocks.isEmpty else { return "" }

        let sortedTopToBottom = cleanedBlocks.sorted { lhs, rhs in
            if lhs.boundingBox.midY != rhs.boundingBox.midY {
                return lhs.boundingBox.midY > rhs.boundingBox.midY
            }
            return lhs.boundingBox.minX < rhs.boundingBox.minX
        }

        var rows: [Row] = []
        for block in sortedTopToBottom {
            var bestRowIndex: Int?
            var bestDistance = CGFloat.greatestFiniteMagnitude

            for index in rows.indices where rows[index].belongs(block) {
                let distance = rows[index].verticalDistance(to: block)
                if distance < bestDistance {
                    bestDistance = distance
                    bestRowIndex = index
                }
            }

            if let index = bestRowIndex {
                rows[index].append(block)
            } else {
                rows.append(Row(firstBlock: block))
            }
        }

        rows.sort { lhs, rhs in
            lhs.averageMidY > rhs.averageMidY
        }

        let orderedRows: [[RecognizedTextBlock]] = rows.map { row in
            row.blocks.sorted { lhs, rhs in
                if lhs.boundingBox.minX != rhs.boundingBox.minX {
                    return lhs.boundingBox.minX < rhs.boundingBox.minX
                }
                return lhs.boundingBox.midY > rhs.boundingBox.midY
            }
        }

        let lineStrings: [String] = orderedRows.enumerated().map { index, rowBlocks in
            assembleRow(
                rowBlocks,
                avgHeight: rows[index].averageHeight,
                keepLineBreaks: keepLineBreaks
            )
        }

        if keepLineBreaks {
            guard rows.count >= 3 else {
                return lineStrings.joined(separator: "\n")
            }

            let gaps: [CGFloat] = (1..<rows.count).map { index in
                rows[index - 1].bandMinY - rows[index].bandMaxY
            }
            let sortedClampedGaps = gaps.map { max(0, $0) }.sorted()
            let baselineGap = sortedClampedGaps[sortedClampedGaps.count / 4]

            let sortedHeights = rows.map(\.averageHeight).sorted()
            let medianRowHeight = sortedHeights[sortedHeights.count / 2]

            let paragraphGapThreshold = max(baselineGap * 1.75, medianRowHeight * 0.95)

            var assembled = lineStrings[0]
            for index in 1..<lineStrings.count {
                let gap = gaps[index - 1]
                let separator = (gap >= paragraphGapThreshold && gap > medianRowHeight * 0.85) ? "\n\n" : "\n"
                assembled += separator + lineStrings[index]
            }
            return assembled
        } else {
            return collapseWhitespace(in: lineStrings.joined(separator: " "))
        }
    }

    private static func assembleRow(
        _ rowBlocks: [RecognizedTextBlock],
        avgHeight: CGFloat,
        keepLineBreaks: Bool
    ) -> String {
        guard !rowBlocks.isEmpty else { return "" }

        let tabThreshold = max(0.05, avgHeight * 1.5)
        let singleCharWidths = rowBlocks
            .filter { isBoxedSingleChar($0.text) }
            .map(\.boundingBox.width)
            .sorted()
        let typicalCharWidth = singleCharWidths.isEmpty
            ? avgHeight * 0.5
            : singleCharWidths[singleCharWidths.count / 2]

        let boxedTokenCount = rowBlocks.filter {
            isBoxedSingleChar($0.text) || isShortFormNumericToken($0.text)
        }.count
        let isBoxedFormRow = rowBlocks.count >= 3
            && Double(boxedTokenCount) / Double(rowBlocks.count) >= 0.6

        let compactBoxGapThreshold = min(
            tabThreshold,
            max(typicalCharWidth * 2.8, avgHeight * 0.30)
        )

        var line = rowBlocks[0].text
        for i in 1..<rowBlocks.count {
            let prev = rowBlocks[i - 1]
            let next = rowBlocks[i]
            let horizontalGap = next.boundingBox.minX - prev.boundingBox.maxX

            let shouldJoinWithoutSpace = horizontalGap <= compactBoxGapThreshold && (
                (isBoxedSingleChar(prev.text) && isBoxedSingleChar(next.text)) ||
                (isBoxedFormRow &&
                 (isBoxedSingleChar(prev.text) || isShortFormNumericToken(prev.text)) &&
                 (isBoxedSingleChar(next.text) || isShortFormNumericToken(next.text)))
            )

            let separator: String
            if shouldJoinWithoutSpace {
                separator = ""
            } else if keepLineBreaks && horizontalGap > tabThreshold {
                separator = "\t"
            } else {
                separator = " "
            }
            line += separator + next.text
        }
        return line
    }

    private static func isBoxedSingleChar(_ text: String) -> Bool {
        guard text.count == 1, let ch = text.first else {
            return false
        }
        return ch.isLetter || ch.isNumber || ch == "-" || ch == "/" || ch == "."
    }

    private static func isShortFormNumericToken(_ text: String) -> Bool {
        guard !text.isEmpty, text.count <= 4 else {
            return false
        }
        return text.allSatisfy { $0.isNumber || $0 == "-" || $0 == "/" }
    }

    private static func collapseWhitespace(in string: String) -> String {
        let components = string.components(separatedBy: .whitespacesAndNewlines)
            .filter { !$0.isEmpty }
        return components.joined(separator: " ")
    }
}
