import CoreGraphics
import Foundation
import SnapTextCore
import XCTest

final class OCRImageConditionerTests: XCTestCase {
    func testSmallPassportLikeCropUpscales3xAndAdds40pxPadding() throws {
        let input = try makeTestImage(width: 180, height: 36)
        let conditioned = OCRImageConditioner.condition(input)

        XCTAssertEqual(conditioned.scaleFactor, 3.0)
        XCTAssertEqual(conditioned.appliedPadding, 40)
        XCTAssertEqual(conditioned.equivalentTilePadding, 40.0 / 3.0, accuracy: 0.0001)
        XCTAssertEqual(conditioned.image.width, 180 * 3 + 80)
        XCTAssertEqual(conditioned.image.height, 36 * 3 + 80)
    }

    func testMediumSmallCropUpscales2xAndAdds40pxPadding() throws {
        let input = try makeTestImage(width: 240, height: 140)
        let conditioned = OCRImageConditioner.condition(input)

        XCTAssertEqual(conditioned.scaleFactor, 2.0)
        XCTAssertEqual(conditioned.appliedPadding, 40)
        XCTAssertEqual(conditioned.image.width, 240 * 2 + 80)
        XCTAssertEqual(conditioned.image.height, 140 * 2 + 80)
    }

    func testLargeCaptureSkipsUpscalingAndAdds40pxPadding() throws {
        let input = try makeTestImage(width: 640, height: 480)
        let conditioned = OCRImageConditioner.condition(input)

        XCTAssertEqual(conditioned.scaleFactor, 1.0)
        XCTAssertEqual(conditioned.appliedPadding, 40)
        XCTAssertEqual(conditioned.image.width, 640 + 80)
        XCTAssertEqual(conditioned.image.height, 480 + 80)
    }

    func testWideThinStripClampsUpscaleFactorSafely() throws {
        let input = try makeTestImage(width: 2400, height: 60)
        let conditioned = OCRImageConditioner.condition(input)

        XCTAssertGreaterThan(conditioned.scaleFactor, 1.0)
        XCTAssertLessThanOrEqual(conditioned.image.width, Int(OCRImageConditioner.maxUpscaledDimension) + 80)
        XCTAssertEqual(conditioned.appliedPadding, 40)
    }

    func testConditionedTileBoundingBoxUnmapsBackToOriginalCoordinates() throws {
        let origW = 180
        let origH = 36
        let input = try makeTestImage(width: origW, height: origH)
        let conditioned = OCRImageConditioner.condition(input)

        // Original box spanning x=[18, 162], y=[6, 30] in Vision bottom-left coords:
        // In 3x upscaled + 40px padded image (620 x 188):
        // x=[40 + 54, 40 + 486] = [94, 526], y=[40 + 18, 40 + 90] = [58, 130].
        let paddedW = CGFloat(conditioned.image.width)
        let paddedH = CGFloat(conditioned.image.height)
        let paddedBox = CGRect(
            x: 94.0 / paddedW,
            y: 58.0 / paddedH,
            width: (526.0 - 94.0) / paddedW,
            height: (130.0 - 58.0) / paddedH
        )

        let tile = OCRImageTile(
            index: 0,
            cropRect: CGRect(x: 0, y: 0, width: origW, height: origH),
            hasTopSeam: false,
            hasBottomSeam: false
        )

        let mapped = OCRTextLayout.mapTileBoundingBox(
            paddedBox,
            tile: tile,
            padding: conditioned.equivalentTilePadding,
            fullImageWidth: CGFloat(origW),
            fullImageHeight: CGFloat(origH)
        )

        XCTAssertFalse(mapped.isNearInteriorSeam)
        XCTAssertEqual(mapped.boundingBox.minX, 18.0 / 180.0, accuracy: 0.002)
        XCTAssertEqual(mapped.boundingBox.maxX, 162.0 / 180.0, accuracy: 0.002)
        XCTAssertEqual(mapped.boundingBox.minY, 6.0 / 36.0, accuracy: 0.002)
        XCTAssertEqual(mapped.boundingBox.maxY, 30.0 / 36.0, accuracy: 0.002)
    }

    func testResolveRecognitionLanguagesIncludesMultilingualDefaultsAndRespectsSupportedList() {
        let defaultList = OCRImageConditioner.resolveRecognitionLanguages(
            preferredLanguages: ["en-US", "de-DE"],
            supportedLanguages: nil
        )
        XCTAssertEqual(defaultList, ["en-US", "fr-FR", "ms-MY", "zh-Hans", "de-DE"])

        let filtered = OCRImageConditioner.resolveRecognitionLanguages(
            preferredLanguages: ["en-GB", "ja-JP"],
            supportedLanguages: ["en-US", "fr-FR", "zh-Hans"]
        )
        XCTAssertEqual(filtered, ["en-US", "fr-FR", "zh-Hans"])
    }

    func testWideShortFormStripDetectionAnd4xBorderSuppressionConditioning() throws {
        XCTAssertTrue(OCRImageConditioner.isWideShortFormStrip(width: 420, height: 60))
        XCTAssertFalse(OCRImageConditioner.isWideShortFormStrip(width: 240, height: 140))

        let strip = try makeTestImage(width: 420, height: 60)
        let conditioned = OCRImageConditioner.condition(strip, suppressGridBorders: true)

        XCTAssertEqual(conditioned.scaleFactor, 4.0)
        XCTAssertEqual(conditioned.appliedPadding, 40)
        XCTAssertEqual(conditioned.image.width, 420 * 4 + 80)
        XCTAssertEqual(conditioned.image.height, 60 * 4 + 80)
        XCTAssertEqual(conditioned.equivalentTilePadding, 10.0, accuracy: 0.0001)

        let wideStrip = try makeTestImage(width: 1600, height: 60)
        let clamped = OCRImageConditioner.condition(wideStrip, suppressGridBorders: true)
        XCTAssertLessThanOrEqual(clamped.image.width, Int(OCRImageConditioner.maxUpscaledDimension) + 80)
        XCTAssertGreaterThan(clamped.scaleFactor, 2.0)
    }

    func testExtractCompactedGridImageDetectsBoxedGridErasesBordersAndCompactsCells() throws {
        let gridImage = try makeBoxedGridTestImage()
        let result = try XCTUnwrap(OCRImageConditioner.extractCompactedGridImage(gridImage))

        XCTAssertEqual(result.dividerCount, 13)
        XCTAssertEqual(result.nonEmptyCellCount, 11)
        XCTAssertEqual(result.conditioned.appliedPadding, 40)
        XCTAssertGreaterThanOrEqual(result.conditioned.scaleFactor, 4.0)
        XCTAssertGreaterThanOrEqual(result.conditioned.image.height, 140)
    }

    func testExtractCompactedGridImageReturnsNilForNonGridImage() throws {
        let nonGrid = try makeTestImage(width: 180, height: 36)
        XCTAssertNil(OCRImageConditioner.extractCompactedGridImage(nonGrid))
    }

    func testExtractCompactedGridImageHandlesLooseMarginsAroundBoxedGrid() throws {
        let tightGrid = try makeBoxedGridTestImage()
        let canvasW = 360
        let canvasH = 220
        let sRGB = CGColorSpace(name: CGColorSpace.sRGB)!
        guard let ctx = CGContext(
            data: nil,
            width: canvasW,
            height: canvasH,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: sRGB,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else {
            throw NSError(domain: "OCRImageConditionerTests", code: 5)
        }

        ctx.setFillColor(CGColor(colorSpace: sRGB, components: [1, 1, 1, 1])!)
        ctx.fill(CGRect(x: 0, y: 0, width: canvasW, height: canvasH))
        // Place tight 194x29 grid with 80px left/right and ~90px/100px vertical margins.
        ctx.draw(tightGrid, in: CGRect(x: 80, y: 100, width: tightGrid.width, height: tightGrid.height))

        guard let looseImage = ctx.makeImage() else {
            throw NSError(domain: "OCRImageConditionerTests", code: 6)
        }

        let result = try XCTUnwrap(OCRImageConditioner.extractCompactedGridImage(looseImage))
        XCTAssertEqual(result.dividerCount, 13)
        XCTAssertEqual(result.nonEmptyCellCount, 11)
        XCTAssertEqual(result.conditioned.appliedPadding, 40)
        XCTAssertGreaterThanOrEqual(result.conditioned.scaleFactor, 4.0)
    }

    func testExtractCompactedGridImageHandles2xRetinaLooseDrag() throws {
        let canvasW = 540
        let canvasH = 300
        let sRGB = CGColorSpace(name: CGColorSpace.sRGB)!
        guard let ctx = CGContext(
            data: nil,
            width: canvasW,
            height: canvasH,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: sRGB,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else {
            throw NSError(domain: "OCRImageConditionerTests", code: 7)
        }

        ctx.setFillColor(CGColor(colorSpace: sRGB, components: [1, 1, 1, 1])!)
        ctx.fill(CGRect(x: 0, y: 0, width: canvasW, height: canvasH))

        let dark = CGColor(colorSpace: sRGB, components: [0.1, 0.1, 0.1, 1])!
        ctx.setFillColor(dark)

        // 2x Retina boxed grid (388x58) centered inside 540x300 loose canvas with 2px borders.
        let originX = 76
        let bottomY = 120
        ctx.fill(CGRect(x: originX + 18, y: bottomY + 46, width: 368, height: 2))
        ctx.fill(CGRect(x: originX + 18, y: bottomY + 16, width: 368, height: 2))

        let dividerXs = [18, 48, 78, 108, 140, 170, 200, 232, 262, 292, 324, 354, 384].map { originX + $0 }
        for x in dividerXs {
            ctx.fill(CGRect(x: x, y: bottomY + 16, width: 2, height: 32))
        }

        for i in 0..<11 {
            let cellLeft = dividerXs[i] + 2
            let cellRight = dividerXs[i + 1]
            let glyphX = cellLeft + (cellRight - cellLeft) / 2 - 4
            ctx.fill(CGRect(x: glyphX, y: bottomY + 26, width: 8, height: 12))
        }

        guard let retinaImage = ctx.makeImage() else {
            throw NSError(domain: "OCRImageConditionerTests", code: 8)
        }

        let result = try XCTUnwrap(OCRImageConditioner.extractCompactedGridImage(retinaImage))
        XCTAssertEqual(result.dividerCount, 13)
        XCTAssertEqual(result.nonEmptyCellCount, 11)
        XCTAssertGreaterThanOrEqual(result.conditioned.scaleFactor, 4.0)
    }

    private func makeBoxedGridTestImage() throws -> CGImage {
        let width = 194
        let height = 29
        let sRGB = CGColorSpace(name: CGColorSpace.sRGB)!
        guard let ctx = CGContext(
            data: nil,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: sRGB,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else {
            throw NSError(domain: "OCRImageConditionerTests", code: 3)
        }

        ctx.setFillColor(CGColor(colorSpace: sRGB, components: [1, 1, 1, 1])!)
        ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))

        let dark = CGColor(colorSpace: sRGB, components: [0.1, 0.1, 0.1, 1])!
        ctx.setFillColor(dark)

        // Top & bottom borders (height = 29; CGContext y=8 and y=23 match rows 20 and 5).
        ctx.fill(CGRect(x: 9, y: 23, width: 184, height: 1))
        ctx.fill(CGRect(x: 9, y: 8, width: 184, height: 1))

        // 13 vertical cell dividers spaced 15px apart (12 cells).
        let dividerXs = [9, 24, 39, 54, 70, 85, 100, 116, 131, 146, 162, 177, 192]
        for x in dividerXs {
            ctx.fill(CGRect(x: x, y: 8, width: 1, height: 16))
        }

        // Dark glyph blocks inside the first 11 cells (leaving cell 11 empty).
        for i in 0..<11 {
            let cellLeft = dividerXs[i] + 1
            let cellRight = dividerXs[i + 1]
            let glyphX = cellLeft + (cellRight - cellLeft) / 2 - 2
            ctx.fill(CGRect(x: glyphX, y: 13, width: 4, height: 6))
        }

        guard let image = ctx.makeImage() else {
            throw NSError(domain: "OCRImageConditionerTests", code: 4)
        }
        return image
    }

    private func makeTestImage(width: Int, height: Int) throws -> CGImage {
        let sRGB = CGColorSpace(name: CGColorSpace.sRGB)!
        guard let ctx = CGContext(
            data: nil,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: sRGB,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else {
            throw NSError(domain: "OCRImageConditionerTests", code: 1)
        }
        ctx.setFillColor(CGColor(colorSpace: sRGB, components: [0.85, 0.78, 0.70, 1.0])!)
        ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))
        guard let image = ctx.makeImage() else {
            throw NSError(domain: "OCRImageConditionerTests", code: 2)
        }
        return image
    }
}
