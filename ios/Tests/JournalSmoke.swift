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
    let reminder = ChatModel.Reminder(title: "달력", category: "생활", date: Date())
    let other = root.appendingPathComponent("other.json")
    try original.write(to: other)
    let removed: Set<UUID> = [turns[1].id, turns[32].id, turns[65].id]
    let kept = turns.filter { !removed.contains($0.id) }
    let partial = try store.deleting(removed, from: turns, reminders: [reminder], firstTurn: 65)
    precondition(partial.firstTurn == 63 && partial.turns.count == 63)
    let restored = try JournalStore(legacy: file).restore()
    precondition(restored.turns.map(\.id) == kept.map(\.id) && restored.firstTurn == 63)
    precondition(!FileManager.default.fileExists(atPath: file.path))
    let pages = try FileManager.default.contentsOfDirectory(
      atPath: firstPage.deletingLastPathComponent().path)
    precondition(Set(pages) == ["0.json", "1.json", "index.json"])
    let empty = try store.deleting(
      Set(kept.map(\.id)), from: kept, reminders: [reminder], firstTurn: 63)
    let cleared = try JournalStore(legacy: file).restore()
    precondition(empty.turns.isEmpty && cleared.turns.isEmpty && cleared.firstTurn == 0)
    precondition(cleared.reminders.first?.id == reminder.id)
    try store.save([turns[0]], reminders: [reminder], firstTurn: 0, changed: nil)
    let next = try JournalStore(legacy: file).restore()
    precondition(next.turns.map(\.id) == [turns[0].id])
    let otherStore = JournalStore(legacy: other)
    let untouched = try otherStore.restore()
    precondition(untouched.turns.count == 66)
    _ = try otherStore.deleting([turns[2].id], from: untouched.turns, reminders: [], firstTurn: 12)
    let migrated = try JournalStore(legacy: other).restore()
    precondition(migrated.firstTurn == 11 && migrated.turns.count == 65)
    print("Journal migration, deletion, account isolation, restoration and privacy passed")
  }
}
