import Foundation

enum StudioLabels {
    static func title(_ key: String) -> String {
        switch key {
        case "atmosphere": return L("Атмосфера")
        case "minimal": return L("Мінімалізм")
        case "cinema": return L("Кінематографічний")
        case "vivid": return L("Яскравий")
        case "peach": return L("Персиковий")
        case "mint": return L("Мʼятний")
        case "violet": return L("Фіолетовий")
        case "blue": return L("Синій")
        case "rose": return L("Рожевий")
        case "following": return L("Після підписки")
        case "everyone": return L("Усі")
        case "nobody": return L("Ніхто")
        case "fit": return L("Повне зображення")
        case "square": return L("Квадрат")
        case "portrait": return L("Портрет")
        case "date": return L("За датою")
        case "author": return L("За автором")
        case "media": return L("За типом медіа")
        default: return key
        }
    }
    static func key(_ title: String, among keys: [String]) -> String { keys.first { self.title($0) == title } ?? keys[0] }
}
