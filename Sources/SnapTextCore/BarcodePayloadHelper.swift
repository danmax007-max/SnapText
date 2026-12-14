import CoreGraphics
import Foundation

/// A barcode or QR code observation mapped into normalized full-image coordinates.
public struct ScannedBarcode: Sendable, Equatable {
    public let payload: String
    public let symbology: String
    public let boundingBox: CGRect

    public init(payload: String, symbology: String, boundingBox: CGRect) {
        self.payload = payload
        self.symbology = symbology
        self.boundingBox = boundingBox
    }
}

/// Pure helpers for deduplicating scanned barcodes and extracting HTTP/HTTPS URLs.
public enum BarcodePayloadHelper {
    /// Sorts barcodes top-to-bottom, left-to-right and removes duplicate payloads.
    public static func deduplicate(_ barcodes: [ScannedBarcode]) -> [ScannedBarcode] {
        let cleaned: [ScannedBarcode] = barcodes.compactMap { barcode in
            let trimmed = barcode.payload.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { return nil }
            return ScannedBarcode(
                payload: trimmed,
                symbology: barcode.symbology,
                boundingBox: barcode.boundingBox
            )
        }

        let sorted = cleaned.sorted { lhs, rhs in
            if lhs.boundingBox.midY != rhs.boundingBox.midY {
                return lhs.boundingBox.midY > rhs.boundingBox.midY
            }
            return lhs.boundingBox.minX < rhs.boundingBox.minX
        }

        var seenPayloads = Set<String>()
        var unique: [ScannedBarcode] = []
        unique.reserveCapacity(sorted.count)

        for barcode in sorted where seenPayloads.insert(barcode.payload).inserted {
            unique.append(barcode)
        }

        return unique
    }

    /// Extracts the first explicit `http://` or `https://` URL with a valid host.
    public static func extractFirstHTTPURL(from text: String) -> URL? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }

        let lowerTrimmed = trimmed.lowercased()
        let hasWhitespace = trimmed.rangeOfCharacter(from: .whitespacesAndNewlines) != nil
        if !hasWhitespace,
           (lowerTrimmed.hasPrefix("http://") || lowerTrimmed.hasPrefix("https://")),
           let directURL = URL(string: trimmed),
           isValidHTTPURL(directURL) {
            return directURL
        }

        guard let detector = try? NSDataDetector(
            types: NSTextCheckingResult.CheckingType.link.rawValue
        ) else {
            return nil
        }

        let fullRange = NSRange(trimmed.startIndex..<trimmed.endIndex, in: trimmed)
        for match in detector.matches(in: trimmed, options: [], range: fullRange) {
            guard let swiftRange = Range(match.range, in: trimmed),
                  let url = match.url else {
                continue
            }
            let matchedLower = String(trimmed[swiftRange]).lowercased()
            guard matchedLower.hasPrefix("http://") || matchedLower.hasPrefix("https://"),
                  isValidHTTPURL(url) else {
                continue
            }
            return url
        }

        return nil
    }

    /// Returns the first valid `http`/`https` URL across scanned barcode payloads,
    /// optionally falling back to plain OCR text.
    public static func firstHTTPURL(
        inBarcodePayloads payloads: [String],
        fallbackText: String? = nil
    ) -> URL? {
        for payload in payloads {
            if let url = extractFirstHTTPURL(from: payload) {
                return url
            }
        }
        if let fallbackText {
            return extractFirstHTTPURL(from: fallbackText)
        }
        return nil
    }

    private static func isValidHTTPURL(_ url: URL) -> Bool {
        guard let scheme = url.scheme?.lowercased(),
              scheme == "http" || scheme == "https",
              let host = url.host,
              !host.isEmpty else {
            return false
        }
        return true
    }
}
