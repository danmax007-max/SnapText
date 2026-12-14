import CoreGraphics
import SnapTextCore
import XCTest

final class OCRTextLayoutTests: XCTestCase {
    func testTopToBottomAndLeftToRightOrderingWithBaselineJitter() {
        // Vision coordinates: origin at bottom-left, y=1 is top.
        let blocks = [
            RecognizedTextBlock(text: "Row2-Right", boundingBox: CGRect(x: 0.55, y: 0.61, width: 0.20, height: 0.05)),
            RecognizedTextBlock(text: "Row1-Left", boundingBox: CGRect(x: 0.10, y: 0.80, width: 0.20, height: 0.05)),
            RecognizedTextBlock(text: "Row2-Left", boundingBox: CGRect(x: 0.10, y: 0.60, width: 0.20, height: 0.05)),
            RecognizedTextBlock(text: "Row1-Right", boundingBox: CGRect(x: 0.55, y: 0.79, width: 0.20, height: 0.05))
        ]

        let output = OCRTextLayout.assemble(blocks: blocks, keepLineBreaks: true)
        XCTAssertEqual(output, "Row1-Left\tRow1-Right\nRow2-Left\tRow2-Right")
    }

    func testSameRowSmallGapUsesSingleSpace() {
        let blocks = [
            RecognizedTextBlock(text: "World", boundingBox: CGRect(x: 0.24, y: 0.80, width: 0.12, height: 0.05)),
            RecognizedTextBlock(text: "Hello", boundingBox: CGRect(x: 0.10, y: 0.80, width: 0.12, height: 0.05))
        ]

        let output = OCRTextLayout.assemble(blocks: blocks, keepLineBreaks: true)
        XCTAssertEqual(output, "Hello World")
    }

    func testKeepLineBreaksOffJoinsIntoSingleParagraphPreservingHyphens() {
        let blocks = [
            RecognizedTextBlock(text: "Order ID:", boundingBox: CGRect(x: 0.10, y: 0.80, width: 0.15, height: 0.05)),
            RecognizedTextBlock(text: "INV-2026-42", boundingBox: CGRect(x: 0.35, y: 0.80, width: 0.20, height: 0.05)),
            RecognizedTextBlock(text: "Approved by Finance.", boundingBox: CGRect(x: 0.10, y: 0.65, width: 0.35, height: 0.05))
        ]

        let output = OCRTextLayout.assemble(blocks: blocks, keepLineBreaks: false)
        XCTAssertEqual(output, "Order ID: INV-2026-42 Approved by Finance.")
    }

    func testEmptyAndWhitespaceBlocksAreFiltered() {
        let blocks = [
            RecognizedTextBlock(text: "   \n ", boundingBox: CGRect(x: 0.10, y: 0.80, width: 0.20, height: 0.05)),
            RecognizedTextBlock(text: "  Valid Line  ", boundingBox: CGRect(x: 0.10, y: 0.60, width: 0.20, height: 0.05))
        ]

        XCTAssertEqual(OCRTextLayout.assemble(blocks: blocks, keepLineBreaks: true), "Valid Line")
        XCTAssertEqual(OCRTextLayout.assemble(blocks: [], keepLineBreaks: true), "")
    }

    func testMultiParagraphWithBlankLineGapsPreservesAllLinesAndParagraphBreaks() {
        // Three paragraphs separated by blank-line vertical gaps (height = 0.04, normal gap = 0.015, paragraph gap = 0.075).
        let blocks = [
            RecognizedTextBlock(text: "P3 Line 2", boundingBox: CGRect(x: 0.08, y: 0.365, width: 0.60, height: 0.04)),
            RecognizedTextBlock(text: "P1 Line 1", boundingBox: CGRect(x: 0.08, y: 0.880, width: 0.72, height: 0.04)),
            RecognizedTextBlock(text: "P2 Line 1", boundingBox: CGRect(x: 0.08, y: 0.655, width: 0.68, height: 0.04)),
            RecognizedTextBlock(text: "P1 Line 2", boundingBox: CGRect(x: 0.08, y: 0.825, width: 0.65, height: 0.04)),
            RecognizedTextBlock(text: "P3 Line 1", boundingBox: CGRect(x: 0.08, y: 0.420, width: 0.70, height: 0.04)),
            RecognizedTextBlock(text: "P2 Line 2", boundingBox: CGRect(x: 0.08, y: 0.600, width: 0.75, height: 0.04)),
            RecognizedTextBlock(text: "P2 Line 3", boundingBox: CGRect(x: 0.08, y: 0.545, width: 0.50, height: 0.04)),
            RecognizedTextBlock(text: "P1 Line 3", boundingBox: CGRect(x: 0.08, y: 0.770, width: 0.55, height: 0.04))
        ]

        let multiline = OCRTextLayout.assemble(blocks: blocks, keepLineBreaks: true)
        XCTAssertEqual(
            multiline,
            "P1 Line 1\nP1 Line 2\nP1 Line 3\n\nP2 Line 1\nP2 Line 2\nP2 Line 3\n\nP3 Line 1\nP3 Line 2"
        )

        let singleLine = OCRTextLayout.assemble(blocks: blocks, keepLineBreaks: false)
        XCTAssertEqual(
            singleLine,
            "P1 Line 1 P1 Line 2 P1 Line 3 P2 Line 1 P2 Line 2 P2 Line 3 P3 Line 1 P3 Line 2"
        )
    }

    func testTightlySpacedStackedLinesDoNotCollapseIntoSingleRow() {
        // Tight line-height where vertical boxes slightly touch/overlap by ~15% while sharing X column.
        let blocks = [
            RecognizedTextBlock(text: "Third tight line", boundingBox: CGRect(x: 0.10, y: 0.670, width: 0.50, height: 0.04)),
            RecognizedTextBlock(text: "First tight line", boundingBox: CGRect(x: 0.10, y: 0.740, width: 0.50, height: 0.04)),
            RecognizedTextBlock(text: "Second tight line", boundingBox: CGRect(x: 0.10, y: 0.705, width: 0.50, height: 0.04))
        ]

        let output = OCRTextLayout.assemble(blocks: blocks, keepLineBreaks: true)
        XCTAssertEqual(output, "First tight line\nSecond tight line\nThird tight line")
    }

    func testMixedHeightBulletAndBaselineShiftClusterOnSameRow() {
        let blocks = [
            RecognizedTextBlock(text: "•", boundingBox: CGRect(x: 0.05, y: 0.812, width: 0.02, height: 0.024)),
            RecognizedTextBlock(text: "Action item summary", boundingBox: CGRect(x: 0.09, y: 0.800, width: 0.42, height: 0.048)),
            RecognizedTextBlock(text: "Second line", boundingBox: CGRect(x: 0.09, y: 0.720, width: 0.25, height: 0.048))
        ]

        let output = OCRTextLayout.assemble(blocks: blocks, keepLineBreaks: true)
        XCTAssertEqual(output, "• Action item summary\nSecond line")
    }

    func testVerticalTilingAndOverlapDeduplicationPreservesAllParagraphsWithoutDuplicates() {
        let imageWidth = 1200
        let imageHeight = 1800
        let tiles = OCRTextLayout.makeVerticalTiles(imageWidth: imageWidth, imageHeight: imageHeight)

        XCTAssertGreaterThanOrEqual(tiles.count, 3)
        XCTAssertFalse(tiles[0].hasTopSeam)
        XCTAssertTrue(tiles[0].hasBottomSeam)
        XCTAssertTrue(tiles[1].hasTopSeam)
        XCTAssertTrue(tiles[1].hasBottomSeam)
        XCTAssertTrue(tiles.last!.hasTopSeam)
        XCTAssertFalse(tiles.last!.hasBottomSeam)
        XCTAssertEqual(Int(tiles.last!.cropRect.maxY), imageHeight)

        let padding: CGFloat = 24
        let fullW = CGFloat(imageWidth)
        let fullH = CGFloat(imageHeight)

        // Simulate a line located right near tile 0's bottom seam (y_top_left = 760..792 in full image,
        // which spans tile 0's bottom seam at 768 and lies cleanly inside tile 1's interior at 576..1344).
        let tile0 = tiles[0]
        let tile1 = tiles[1]

        // In tile 0 (0..768): clipped at bottom seam (tileLocalMinY = 0..8), near interior seam.
        let tile0PaddedW = tile0.cropRect.width + padding * 2
        let tile0PaddedH = tile0.cropRect.height + padding * 2
        let clippedBoxInTile0 = CGRect(
            x: (100 + padding) / tile0PaddedW,
            y: (2 + padding) / tile0PaddedH,
            width: 300 / tile0PaddedW,
            height: 20 / tile0PaddedH
        )
        let mapped0 = OCRTextLayout.mapTileBoundingBox(
            clippedBoxInTile0,
            tile: tile0,
            padding: padding,
            fullImageWidth: fullW,
            fullImageHeight: fullH
        )
        XCTAssertTrue(mapped0.isNearInteriorSeam)

        // In tile 1 (576..1344, height=768): same line sits well away from seams (y_top_left = 746..776 -> tileLocalMinY = 568..598).
        let tile1PaddedW = tile1.cropRect.width + padding * 2
        let tile1PaddedH = tile1.cropRect.height + padding * 2
        let fullBoxInTile1 = CGRect(
            x: (100 + padding) / tile1PaddedW,
            y: (570 + padding) / tile1PaddedH,
            width: 480 / tile1PaddedW,
            height: 30 / tile1PaddedH
        )
        let mapped1 = OCRTextLayout.mapTileBoundingBox(
            fullBoxInTile1,
            tile: tile1,
            padding: padding,
            fullImageWidth: fullW,
            fullImageHeight: fullH
        )
        XCTAssertFalse(mapped1.isNearInteriorSeam)

        let observations: [TiledTextObservation] = [
            // Paragraph 1 in tile 0
            TiledTextObservation(
                text: "Paragraph 1 Opening",
                boundingBox: CGRect(x: 0.08, y: 0.90, width: 0.45, height: 0.025),
                tileIndex: 0,
                confidence: 0.99,
                isNearInteriorSeam: false
            ),
            // Seam-clipped partial observation in tile 0
            TiledTextObservation(
                text: "Seam Line",
                boundingBox: mapped0.boundingBox,
                tileIndex: 0,
                confidence: 0.95,
                isNearInteriorSeam: mapped0.isNearInteriorSeam
            ),
            // Unclipped full observation in tile 1 overlapping the same region
            TiledTextObservation(
                text: "Seam Line Complete Text",
                boundingBox: mapped1.boundingBox,
                tileIndex: 1,
                confidence: 0.94,
                isNearInteriorSeam: mapped1.isNearInteriorSeam
            ),
            // Tight line inside same tile 1 must never be deduplicated with another tile 1 line
            TiledTextObservation(
                text: "Paragraph 2 Second Line",
                boundingBox: CGRect(x: 0.08, y: 0.52, width: 0.45, height: 0.025),
                tileIndex: 1,
                confidence: 0.98,
                isNearInteriorSeam: false
            ),
            // Paragraph 3 in last tile
            TiledTextObservation(
                text: "Paragraph 3 Closing",
                boundingBox: CGRect(x: 0.08, y: 0.14, width: 0.45, height: 0.025),
                tileIndex: tiles.last!.index,
                confidence: 0.99,
                isNearInteriorSeam: false
            )
        ]

        let deduped = OCRTextLayout.deduplicateTiledObservations(observations)
        XCTAssertEqual(deduped.count, 4)

        let assembled = OCRTextLayout.assemble(blocks: deduped, keepLineBreaks: true)
        XCTAssertTrue(assembled.contains("Paragraph 1 Opening"))
        XCTAssertTrue(assembled.contains("Seam Line Complete Text"))
        XCTAssertFalse(assembled.components(separatedBy: .newlines).contains("Seam Line"))
        XCTAssertTrue(assembled.contains("Paragraph 2 Second Line"))
        XCTAssertTrue(assembled.contains("Paragraph 3 Closing"))
        XCTAssertTrue(assembled.contains("\n\n"))
    }

    func testMultiParagraphWithShortIsolatedLineAndFragmentMerge() {
        // Two seam-clipped fragments in tile 0 covered by a single unclipped line in tile 1,
        // plus a short standalone sentence isolated between blank line gaps.
        let observations: [TiledTextObservation] = [
            TiledTextObservation(
                text: "First paragraph line one.",
                boundingBox: CGRect(x: 0.08, y: 0.88, width: 0.55, height: 0.03),
                tileIndex: 0,
                confidence: 0.99,
                isNearInteriorSeam: false
            ),
            TiledTextObservation(
                text: "OK.",
                boundingBox: CGRect(x: 0.08, y: 0.74, width: 0.06, height: 0.03),
                tileIndex: 0,
                confidence: 0.98,
                isNearInteriorSeam: false
            ),
            TiledTextObservation(
                text: "Left part",
                boundingBox: CGRect(x: 0.08, y: 0.58, width: 0.22, height: 0.03),
                tileIndex: 0,
                confidence: 0.91,
                isNearInteriorSeam: true
            ),
            TiledTextObservation(
                text: "right part.",
                boundingBox: CGRect(x: 0.32, y: 0.58, width: 0.24, height: 0.03),
                tileIndex: 0,
                confidence: 0.92,
                isNearInteriorSeam: true
            ),
            TiledTextObservation(
                text: "Left part right part.",
                boundingBox: CGRect(x: 0.08, y: 0.58, width: 0.48, height: 0.03),
                tileIndex: 1,
                confidence: 0.97,
                isNearInteriorSeam: false
            ),
            TiledTextObservation(
                text: "Closing line.",
                boundingBox: CGRect(x: 0.08, y: 0.535, width: 0.30, height: 0.03),
                tileIndex: 1,
                confidence: 0.99,
                isNearInteriorSeam: false
            )
        ]

        let deduped = OCRTextLayout.deduplicateTiledObservations(observations)
        XCTAssertEqual(deduped.count, 4)

        let assembled = OCRTextLayout.assemble(blocks: deduped, keepLineBreaks: true)
        XCTAssertEqual(
            assembled,
            "First paragraph line one.\n\nOK.\n\nLeft part right part.\nClosing line."
        )
    }

    func testBoxedFormGridSingleCharactersMergeWithoutArtificialSpaces() {
        let glyphs: [(String, CGFloat, CGFloat, CGFloat)] = [
            ("0", 0.050, 0.036, 0.30),
            ("1", 0.135, 0.022, 0.31),
            ("6", 0.210, 0.036, 0.29),
            ("-", 0.295, 0.022, 0.44),
            ("2", 0.370, 0.036, 0.30),
            ("1", 0.455, 0.022, 0.30),
            ("7", 0.530, 0.036, 0.31),
            ("7", 0.610, 0.036, 0.30),
            ("8", 0.690, 0.036, 0.29),
            ("0", 0.770, 0.036, 0.30),
            ("5", 0.850, 0.036, 0.30)
        ]

        // Shuffle input order to verify X-sorting + Y-clustering + merging together.
        let blocks = glyphs.reversed().map { char, x, width, y in
            RecognizedTextBlock(
                text: char,
                boundingBox: CGRect(x: x, y: y, width: width, height: char == "-" ? 0.12 : 0.40)
            )
        }

        XCTAssertEqual(OCRTextLayout.assemble(blocks: blocks, keepLineBreaks: true), "016-2177805")
        XCTAssertEqual(OCRTextLayout.assemble(blocks: blocks, keepLineBreaks: false), "016-2177805")
    }

    func testBoxedFormGridWithMergedDigitPairAndTwoSeparateColumns() {
        let leftField: [(String, CGFloat, CGFloat)] = [
            ("01", 0.040, 0.045),
            ("6", 0.105, 0.020),
            ("-", 0.145, 0.015),
            ("2", 0.180, 0.020),
            ("1", 0.220, 0.014),
            ("77", 0.255, 0.045),
            ("8", 0.320, 0.020),
            ("0", 0.360, 0.020),
            ("5", 0.400, 0.020)
        ]
        let rightField: [(String, CGFloat, CGFloat)] = [
            ("5", 0.680, 0.020),
            ("0", 0.720, 0.020),
            ("4", 0.760, 0.020),
            ("5", 0.800, 0.020),
            ("0", 0.840, 0.020)
        ]

        let blocks = (leftField + rightField).map { text, x, width in
            RecognizedTextBlock(
                text: text,
                boundingBox: CGRect(x: x, y: 0.45, width: width, height: 0.10)
            )
        }

        XCTAssertEqual(OCRTextLayout.assemble(blocks: blocks, keepLineBreaks: true), "016-2177805\t50450")
        XCTAssertEqual(OCRTextLayout.assemble(blocks: blocks, keepLineBreaks: false), "016-2177805 50450")
    }
}
