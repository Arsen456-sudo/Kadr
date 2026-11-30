import Foundation

// Ukrainian keys can legitimately equal their translation. They must never
// fall through to English merely because localizedString returns the same text.
let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
defer { try? FileManager.default.removeItem(at: root) }
let uk = root.appendingPathComponent("uk.lproj")
let en = root.appendingPathComponent("en.lproj")
for path in [uk, en] { try FileManager.default.createDirectory(at: path, withIntermediateDirectories: true) }
try "\"Профіль\" = \"Профіль\";".write(to: uk.appendingPathComponent("Localizable.strings"), atomically: true, encoding: .utf8)
try "\"Профіль\" = \"Profile\";".write(to: en.appendingPathComponent("Localizable.strings"), atomically: true, encoding: .utf8)
let ukrainian = Bundle(url: uk)!
let english = Bundle(url: en)!
precondition(L10n.string("Профіль", bundle: ukrainian) == "Профіль")
precondition(L10n.string("Профіль", bundle: english) == "Profile")
precondition(L10n.string("unknown", bundle: english) == "unknown")
precondition(L10n.decimal(" 1.25 ") == 1.25)
let localizedNumber = 1.25.formatted(.number.grouping(.never))
precondition(L10n.decimal(localizedNumber) == 1.25)
print("Localization lookup and numeric input checks passed")
