import CoreGraphics
import Foundation
import SnapTextCore
import XCTest

final class BarcodePayloadHelperTests: XCTestCase {
    func testDeduplicateSortsReadingOrderAndRemovesDuplicateOrEmptyPayloads() {
        let barcodes = [
            ScannedBarcode(
                payload: "  https://example.com/bottom  ",
                symbology: "VNBarcodeSymbologyQR",
                boundingBox: CGRect(x: 0.10, y: 0.20, width: 0.25, height: 0.25)
            ),
            ScannedBarcode(
                payload: "   \n ",
                symbology: "VNBarcodeSymbologyQR",
                boundingBox: CGRect(x: 0.10, y: 0.90, width: 0.20, height: 0.20)
            ),
            ScannedBarcode(
                payload: "https://example.com/top-right",
                symbology: "VNBarcodeSymbologyQR",
                boundingBox: CGRect(x: 0.60, y: 0.70, width: 0.25, height: 0.25)
            ),
            ScannedBarcode(
                payload: "https://example.com/top-left",
                symbology: "VNBarcodeSymbologyQR",
                boundingBox: CGRect(x: 0.10, y: 0.70, width: 0.25, height: 0.25)
            ),
            ScannedBarcode(
                payload: "https://example.com/bottom",
                symbology: "VNBarcodeSymbologyQR",
                boundingBox: CGRect(x: 0.11, y: 0.21, width: 0.25, height: 0.25)
            )
        ]

        let deduped = BarcodePayloadHelper.deduplicate(barcodes)
        XCTAssertEqual(
            deduped.map(\.payload),
            [
                "https://example.com/top-left",
                "https://example.com/top-right",
                "https://example.com/bottom"
            ]
        )
    }

    func testExtractFirstHTTPURLAcceptsHTTPAndHTTPSAndRejectsOtherSchemes() {
        XCTAssertEqual(
            BarcodePayloadHelper.extractFirstHTTPURL(from: "  https://apple.com/macos?v=27  ")?.absoluteString,
            "https://apple.com/macos?v=27"
        )
        XCTAssertEqual(
            BarcodePayloadHelper.extractFirstHTTPURL(from: "http://localhost:8080/portal")?.absoluteString,
            "http://localhost:8080/portal"
        )

        XCTAssertNil(BarcodePayloadHelper.extractFirstHTTPURL(from: "WIFI:S:Office;T:WPA;P:secret;;"))
        XCTAssertNil(BarcodePayloadHelper.extractFirstHTTPURL(from: "mailto:support@example.com"))
        XCTAssertNil(BarcodePayloadHelper.extractFirstHTTPURL(from: "tel:+15551234567"))
        XCTAssertNil(BarcodePayloadHelper.extractFirstHTTPURL(from: "ftp://files.example.com/archive.zip"))
        XCTAssertNil(BarcodePayloadHelper.extractFirstHTTPURL(from: "javascript:alert(1)"))
        XCTAssertNil(BarcodePayloadHelper.extractFirstHTTPURL(from: "0123456789012"))
        XCTAssertNil(BarcodePayloadHelper.extractFirstHTTPURL(from: "https://"))
    }

    func testExtractFirstHTTPURLFromPlainTextAndPreferBarcodePayload() {
        let embedded = BarcodePayloadHelper.extractFirstHTTPURL(
            from: "Open portal at https://portal.example.org/login?next=/home, then sign in."
        )
        XCTAssertEqual(embedded?.absoluteString, "https://portal.example.org/login?next=/home")

        // Bare domain without explicit http/https scheme should not trigger Open Link.
        XCTAssertNil(BarcodePayloadHelper.extractFirstHTTPURL(from: "Visit example.com for details."))

        let preferred = BarcodePayloadHelper.firstHTTPURL(
            inBarcodePayloads: ["SN-88421", "https://qr.example.com/item/88421"],
            fallbackText: "https://fallback.example.com"
        )
        XCTAssertEqual(preferred?.absoluteString, "https://qr.example.com/item/88421")

        let fallbackOnly = BarcodePayloadHelper.firstHTTPURL(
            inBarcodePayloads: ["049000028911"],
            fallbackText: "Details: http://info.example.com/product"
        )
        XCTAssertEqual(fallbackOnly?.absoluteString, "http://info.example.com/product")
    }
}
