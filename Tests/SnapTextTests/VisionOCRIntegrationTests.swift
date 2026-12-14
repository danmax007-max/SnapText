import CoreGraphics
import CoreText
import Foundation
import SnapTextCore
import Vision
import XCTest

final class VisionOCRIntegrationTests: XCTestCase {
    func testVisionRecognizesSynthesizedTwoLineEnglishImage() throws {
        let image = try makeTestTextImage(
            lines: [
                "Invoice INV-2026",
                "Amount Due: $149.00"
            ]
        )

        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.usesLanguageCorrection = true
        request.recognitionLanguages = ["en-US"]

        let handler = VNImageRequestHandler(cgImage: image, options: [:])
        do {
            try handler.perform([request])
        } catch {
            if let device = try? request.supportedComputeStageDevices[.main]?.first {
                request.setComputeDevice(device, for: .main)
            }
            do {
                try handler.perform([request])
            } catch {
                throw XCTSkip(
                    "Apple Vision OCR inference is unavailable in this sandboxed test environment; run outside sandbox to verify live VNRecognizeTextRequest."
                )
            }
        }

        let observations = request.results ?? []
        let blocks = observations.compactMap { observation -> RecognizedTextBlock? in
            guard let candidate = observation.topCandidates(1).first else { return nil }
            return RecognizedTextBlock(text: candidate.string, boundingBox: observation.boundingBox)
        }

        let multiline = OCRTextLayout.assemble(blocks: blocks, keepLineBreaks: true)
        XCTAssertTrue(multiline.contains("Invoice"))
        XCTAssertTrue(multiline.contains("INV-2026"))
        XCTAssertTrue(multiline.contains("Amount Due"))
        XCTAssertTrue(multiline.contains("149.00"))
        XCTAssertTrue(multiline.contains("\n"))

        let singleLine = OCRTextLayout.assemble(blocks: blocks, keepLineBreaks: false)
        XCTAssertFalse(singleLine.contains("\n"))
        XCTAssertTrue(singleLine.contains("INV-2026"))
    }

    private func makeTestTextImage(lines: [String]) throws -> CGImage {
        let width = 1000
        let height = 320
        let colorSpace = CGColorSpaceCreateDeviceRGB()

        guard let ctx = CGContext(
            data: nil,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else {
            throw NSError(domain: "VisionOCRIntegrationTests", code: 1)
        }

        ctx.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
        ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))

        let font = CTFontCreateWithName("HelveticaNeue-Medium" as CFString, 48, nil)
        let attributes: [CFString: Any] = [
            kCTFontAttributeName: font,
            kCTForegroundColorAttributeName: CGColor(red: 0.08, green: 0.08, blue: 0.08, alpha: 1)
        ]

        // CoreGraphics origin is bottom-left: line 0 at top (y=200), line 1 below (y=95).
        let yPositions: [CGFloat] = [200, 95]
        for (index, lineText) in lines.enumerated() where index < yPositions.count {
            let attributed = NSAttributedString(
                string: lineText,
                attributes: attributes as [NSAttributedString.Key: Any]
            )
            let ctLine = CTLineCreateWithAttributedString(attributed)
            ctx.textPosition = CGPoint(x: 60, y: yPositions[index])
            CTLineDraw(ctLine, ctx)
        }

        guard let image = ctx.makeImage() else {
            throw NSError(domain: "VisionOCRIntegrationTests", code: 2)
        }
        return image
    }
}
