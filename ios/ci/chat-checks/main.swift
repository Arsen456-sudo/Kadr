import Foundation

let id = UUID(uuidString: "f2daaf20-8045-4de9-bda5-4c1ac4e496aa")!
let duplicate = [id.uuidString.lowercased(): "❤️", id.uuidString: "🔥"]
let normalized = ChatReactions.normalized(duplicate)
precondition(normalized.count == 1 && normalized[id.uuidString] == "🔥", "One actor must not count twice")
let groups = ChatReactions.groups(duplicate)
precondition(groups.count == 1 && groups[0].count == 1 && groups[0].emoji == "🔥")
precondition(ChatReactions.normalized(["invalid": "❤️"]).isEmpty)
precondition(ChatReactions.normalized([id.uuidString: ""]).isEmpty)
let black = ChatRGB(r: 0, g: 0, b: 0), white = ChatRGB(r: 1, g: 1, b: 1)
precondition(abs(white.contrast(with: black) - 21) < 0.0001)
for r in 0...10 { for g in 0...10 { for b in 0...10 {
    let surface = ChatRGB(r: Double(r) / 10, g: Double(g) / 10, b: Double(b) / 10)
    precondition(max(surface.contrast(with: black), surface.contrast(with: white)) >= 4.5)
} } }
print("Chat reaction identity and contrast checks passed")
