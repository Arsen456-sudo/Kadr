import Foundation

/// All bundled UI strings use this catalog. Device/app language selection is owned
/// by Foundation; no network translation, user-text translation or language override.
func L(_ key: String, _ arguments: Any...) -> String {
    let text = L10n.string(key)
    guard !arguments.isEmpty else { return text }
    let values: [CVarArg] = arguments.map { argument in
        if let value = argument as? Int { return value.formatted() }
        if let value = argument as? Double { return value.formatted(.number.precision(.fractionLength(0...3))) }
        return String(describing: argument)
    }
    return String(format: text, locale: Locale.autoupdatingCurrent, arguments: values)
}

enum L10n {
    private static let english = Bundle.main.url(forResource: "en", withExtension: "lproj").flatMap(Bundle.init(url:))
    static func string(_ key: String, bundle: Bundle = .main) -> String {
        let missing = "__KADR_MISSING_LOCALIZATION__"
        let localized = bundle.localizedString(forKey: key, value: missing, table: "Localizable")
        guard localized == missing else { return localized }
        let fallback = bundle == .main ? english : bundle.url(forResource: "en", withExtension: "lproj").flatMap(Bundle.init(url:))
        return fallback?.localizedString(forKey: key, value: key, table: "Localizable") ?? key
    }
    static func decimal(_ text: String) -> Double? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let formatter = NumberFormatter(); formatter.locale = .autoupdatingCurrent; formatter.numberStyle = .decimal
        return Double(trimmed) ?? formatter.number(from: trimmed)?.doubleValue
    }
}
