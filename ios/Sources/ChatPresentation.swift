import Foundation

struct ChatRowContext: Equatable {
    var startsRun: Bool
    var dayTitle: String?
}

enum ChatReactions {
    static let primary = ["❤️", "👍", "😂", "😮", "😢", "🔥"]
    static let additional = ["🥰", "👏", "🎉", "🤔", "🙏", "💯"]
    static func normalized(_ values: [String: String]?) -> [String: String] {
        var result: [String: String] = [:]
        for (key, emoji) in values ?? [:] {
            guard let id = UUID(uuidString: key), !emoji.isEmpty else { continue }
            let canonical = id.uuidString
            // Existing local mutations use uppercase UUIDs. Prefer them over an
            // older lowercase copy rather than counting one account twice.
            if result[canonical] == nil || key == canonical { result[canonical] = emoji }
        }
        return result
    }
    static func groups(_ values: [String: String]?) -> [(emoji: String, count: Int)] {
        let counts = Dictionary(grouping: normalized(values).values, by: { $0 }).mapValues(\.count)
        let order = primary + additional
        return counts.map { (emoji: $0.key, count: $0.value) }.sorted {
            let a = order.firstIndex(of: $0.emoji) ?? Int.max, b = order.firstIndex(of: $1.emoji) ?? Int.max
            return a == b ? $0.emoji < $1.emoji : a < b
        }
    }
}

struct ChatRGB: Sendable {
    let r: Double, g: Double, b: Double
    var luminance: Double {
        func linear(_ value: Double) -> Double { value <= 0.04045 ? value / 12.92 : pow((value + 0.055) / 1.055, 2.4) }
        return 0.2126 * linear(r) + 0.7152 * linear(g) + 0.0722 * linear(b)
    }
    func contrast(with other: ChatRGB) -> Double { (max(luminance, other.luminance) + 0.05) / (min(luminance, other.luminance) + 0.05) }
}
