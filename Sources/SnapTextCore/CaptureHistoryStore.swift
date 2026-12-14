import Combine
import Foundation

/// A single recognized text capture entry stored in history.
public struct CaptureHistoryItem: Codable, Identifiable, Equatable, Sendable {
    public let id: UUID
    public let text: String
    public let capturedAt: Date
    public let lineCount: Int
    public let characterCount: Int

    public init(id: UUID = UUID(), text: String, capturedAt: Date = Date()) {
        self.id = id
        self.text = text
        self.capturedAt = capturedAt
        self.lineCount = text.isEmpty ? 0 : text.components(separatedBy: .newlines).count
        self.characterCount = text.count
    }
}

/// Manages recent captured OCR strings with persistence and deduplication.
@MainActor
public final class CaptureHistoryStore: ObservableObject {
    @Published public private(set) var items: [CaptureHistoryItem] = []

    public let maxStoredItems: Int
    private let userDefaults: UserDefaults?
    private let storageKey: String

    public init(
        userDefaults: UserDefaults? = .standard,
        storageKey: String = "SnapText.captureHistory",
        maxStoredItems: Int = 50
    ) {
        self.userDefaults = userDefaults
        self.storageKey = storageKey
        self.maxStoredItems = max(1, maxStoredItems)
        load()
    }

    /// Returns the most recent 10 items for the menu bar Recent Captures submenu.
    public var menuBarItems: [CaptureHistoryItem] {
        Array(items.prefix(10))
    }

    public func add(_ text: String, date: Date = Date()) {
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return
        }

        items.removeAll { $0.text == text }
        let entry = CaptureHistoryItem(text: text, capturedAt: date)
        items.insert(entry, at: 0)

        if items.count > maxStoredItems {
            items = Array(items.prefix(maxStoredItems))
        }

        save()
    }

    public func delete(id: UUID) {
        items.removeAll { $0.id == id }
        save()
    }

    public func clear() {
        items.removeAll()
        save()
    }

    public func filtered(by query: String) -> [CaptureHistoryItem] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            return items
        }
        return items.filter { $0.text.localizedCaseInsensitiveContains(trimmed) }
    }

    public static func menuPreview(for text: String, maxLength: Int = 55) -> String {
        let singleLine = text
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\n", with: " ⏎ ")
            .trimmingCharacters(in: .whitespacesAndNewlines)

        guard maxLength > 1, singleLine.count > maxLength else {
            return singleLine
        }

        let cutoff = singleLine.index(singleLine.startIndex, offsetBy: maxLength - 1)
        return String(singleLine[..<cutoff]) + "…"
    }

    private func load() {
        guard let userDefaults,
              let data = userDefaults.data(forKey: storageKey),
              let decoded = try? JSONDecoder().decode([CaptureHistoryItem].self, from: data) else {
            return
        }
        items = Array(decoded.prefix(maxStoredItems))
    }

    private func save() {
        guard let userDefaults,
              let data = try? JSONEncoder().encode(items) else {
            return
        }
        userDefaults.set(data, forKey: storageKey)
    }
}
