import Foundation

// The original single-file log remains readable until the first complete index is published.
@MainActor final class JournalStore {
  struct Snapshot: Codable {
    var turns: [ChatModel.Turn] = []
    var reminders: [ChatModel.Reminder] = []
    var firstTurn: Int?
  }
  // Stage all pages before replacing the journal so a failed write cannot shift later entries.
  func deleting(
    _ ids: Set<UUID>, from turns: [ChatModel.Turn],
    reminders: [ChatModel.Reminder], firstTurn: Int
  ) throws -> Snapshot {
    let kept = turns.filter { !ids.contains($0.id) }
    guard !ids.isEmpty, kept.count + ids.count == turns.count else { throw APIError.invalid }
    let boundary = turns.prefix(firstTurn).filter { !ids.contains($0.id) }.count
    let fm = FileManager.default
    let staged = JournalStore(
      legacy: legacy.deletingLastPathComponent()
        .appendingPathComponent(UUID().uuidString))
    defer { try? fm.removeItem(at: staged.root) }
    try staged.save(kept, reminders: reminders, firstTurn: boundary, changed: nil)
    // Finish migration before removing the legacy copy, even for a first-ever deletion.
    if fm.fileExists(atPath: legacy.path) {
      if !fm.fileExists(atPath: index.path) {
        try save(turns, reminders: reminders, firstTurn: firstTurn, changed: nil)
      }
      try fm.removeItem(at: legacy)
    }
    if fm.fileExists(atPath: root.path) {
      _ = try fm.replaceItemAt(root, withItemAt: staged.root)
    } else {
      try fm.moveItem(at: staged.root, to: root)
    }
    saved = kept.count
    dirty.removeAll()
    return Snapshot(turns: kept, reminders: reminders, firstTurn: boundary)
  }

  private struct Index: Codable {
    let count: Int
    let firstTurn: Int
    let reminders: [ChatModel.Reminder]
  }
  let legacy: URL
  private var root: URL { legacy.appendingPathExtension("turns") }
  private var index: URL { root.appendingPathComponent("index.json") }
  private let size = 32
  private var saved = 0
  private var dirty = Set<Int>()
  init(legacy: URL) { self.legacy = legacy }
  private func page(_ n: Int) -> URL { root.appendingPathComponent("\(n).json") }
  func restore() throws -> Snapshot {
    let fm = FileManager.default
    guard fm.fileExists(atPath: index.path) else {
      guard fm.fileExists(atPath: legacy.path) else { return Snapshot() }
      return try JSONDecoder().decode(Snapshot.self, from: Data(contentsOf: legacy))
    }
    let meta = try JSONDecoder().decode(Index.self, from: Data(contentsOf: index))
    var turns = [ChatModel.Turn]()
    for start in stride(from: 0, to: meta.count, by: size) {
      let batch = try JSONDecoder().decode(
        [ChatModel.Turn].self, from: Data(contentsOf: page(start / size)))
      let count = min(size, meta.count - start)
      guard batch.count >= count else { throw APIError.invalid }
      turns.append(contentsOf: batch.prefix(count))
    }
    saved = turns.count
    return Snapshot(turns: turns, reminders: meta.reminders, firstTurn: meta.firstTurn)
  }
  private func publish(_ bytes: Data, to url: URL) throws {
    #if os(iOS)
      try bytes.write(to: url, options: [.atomic, .completeFileProtection])
    #else
      try bytes.write(to: url, options: .atomic)
    #endif
  }
  func save(
    _ turns: [ChatModel.Turn], reminders: [ChatModel.Reminder], firstTurn: Int, changed: Int?
  ) throws {
    if let changed { dirty.insert(changed / size) }
    if turns.count > saved { dirty.formUnion((saved / size)...((turns.count - 1) / size)) }
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    let encoder = JSONEncoder()
    for n in dirty {
      let batch = turns[n * size..<min(turns.count, (n + 1) * size)].map { turn in
        var safe = turn
        safe.walkSummary = nil
        return safe
      }
      try publish(encoder.encode(batch), to: page(n))
    }
    try publish(
      encoder.encode(Index(count: turns.count, firstTurn: firstTurn, reminders: reminders)),
      to: index)
    saved = turns.count
    dirty.removeAll()
  }
}
