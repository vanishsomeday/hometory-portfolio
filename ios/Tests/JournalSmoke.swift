import Foundation

@main
struct JournalSmoke {
  @MainActor static func main() throws {
    let root = URL(fileURLWithPath: CommandLine.arguments[1]).appendingPathComponent(
      UUID().uuidString)
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: root) }
    let file = root.appendingPathComponent("test.json")
    let card = Card(
      version: 1, type: "chat", state: "ready", message: "답변", sources: nil, actions: [], data: nil)
    var turns = (0..<66).map { ChatModel.Turn(id: UUID(), question: String($0), reply: card) }
    let original = try JSONEncoder().encode(
      JournalStore.Snapshot(turns: turns, reminders: [], firstTurn: 12))
    try original.write(to: file)
    let store = JournalStore(legacy: file)
    let before = try store.restore()
    precondition(before.firstTurn == 12 && before.turns.count == 66)
    try store.save(turns, reminders: [], firstTurn: 12, changed: nil)
    let firstPage = file.appendingPathExtension("turns").appendingPathComponent("0.json")
    let first = try Data(contentsOf: firstPage)
    turns[64].walkSummary = "비공개"
    turns[64].walkMinutes = 45
    try store.save(turns, reminders: [], firstTurn: 65, changed: 64)
    let after = try JournalStore(legacy: file).restore()
    let verifiedFirst = try Data(contentsOf: firstPage)
    let verifiedOriginal = try Data(contentsOf: file)
    precondition(first == verifiedFirst && original == verifiedOriginal)
    precondition(after.turns.map(\.id) == turns.map(\.id) && after.firstTurn == 65)
    precondition(after.turns[64].walkSummary == nil && after.turns[64].walkMinutes == 45)
    print("Journal migration, page isolation, restoration and privacy passed")
  }
}
