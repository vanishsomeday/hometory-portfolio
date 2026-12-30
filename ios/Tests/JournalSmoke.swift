import Foundation

@main
struct JournalSmoke {
  @MainActor static func main() throws {
    let page = #"{"turns":[{"request_id":"00000000-0000-0000-0000-000000000001","thread":"00000000-0000-0000-0000-000000000002","question":"질문","card":{"type":"comparison","message":"선택","state":"ready","version":1,"actions":[],"data":{"options":[{"label":"가","detail":"첫째"},{"label":"나","detail":"둘째"}]}},"selected":"나"}],"before":null}"#
    let restoredPage = try JSONDecoder().decode(ChatModel.HistoryPage.self, from: Data(page.utf8))
    let row = restoredPage.turns[0]
    precondition(row.turn.selected == 1 && row.turn.archived == true && row.turn.threadID == row.thread)
    precondition(row.category == "생활")
    let profile = EquipmentSettings.Profile(
      facts: ["오븐": "있음", "드럼세탁기": "있음", "전기밥솥": "있음", "취향": "담백한 맛", "냄비": "있음"],
      groups: ["주방": ["오븐", "밥솥", "전기밥솥", "쿡탑", "가스레인지", "전기레인지", "인덕션", "냄비", "찜기", "프라이팬"],
               "생활": ["세탁기", "드럼세탁기", "통돌이세탁기"]], limit: 24)
    precondition(profile.items("주방") == ["오븐", "밥솥", "쿡탑"])
    precondition(profile.items("생활") == ["세탁기"])
    precondition(profile.original("세탁기") == "있음" && profile.original("밥솥") == "있음")
    precondition(profile.next("쿡탑", draft: [:]) == "있음")
    precondition(profile.next("쿡탑", draft: ["쿡탑": "있음"]) == "")
    precondition(profile.next("오븐", draft: [:]) == "없음")
    let draft = ["세탁기": "없음", "오븐": "", "쿡탑": "있음"]
    precondition(profile.count(draft) == 5)
    let payload = try JSONSerialization.jsonObject(with: profile.batch(draft)) as! [String: Any]
    let changes = payload["changes"] as! [[String: Any]]
    precondition(changes.count == 8)
    let byName = Dictionary(uniqueKeysWithValues: changes.map { ($0["name"] as! String, $0) })
    precondition(byName["오븐"]?["state"] is NSNull)
    precondition(byName["드럼세탁기"]?["previous"] as? String == "있음")
    precondition(byName["드럼세탁기"]?["state"] is NSNull)
    precondition(byName["세탁기"]?["state"] as? String == "없음")
    precondition(byName["쿡탑"]?["previous"] is NSNull)
    precondition(byName["쿡탑"]?["state"] as? String == "있음")
    precondition(byName["전기밥솥"] == nil && byName["냄비"] == nil)
    precondition(profile.other == ["취향"])
    let model = ChatModel(base: URL(string: "https://example.invalid")!)
    model.recordChange(UUID(), title: "첫 대화", summary: "1")
    let firstThread = model.recentChats.first!.threadID!
    model.startConversation()
    model.recordChange(UUID(), title: "둘째 대화", summary: "2")
    let secondThread = model.recentChats.first!.threadID!
    model.resumeConversation(firstThread)
    model.recordChange(UUID(), title: "첫 대화 이어쓰기", summary: "3")
    precondition(model.conversation.map(\.question) == ["첫 대화", "첫 대화 이어쓰기"])
    precondition(model.recentChats.map(\.question) == ["첫 대화", "둘째 대화"])
    model.resumeConversation(secondThread)
    precondition(model.conversation.map(\.question) == ["둘째 대화"])
    model.select(0, for: model.conversation.last!.id)
    precondition(model.turns[1].selected == 0 && model.turns[2].selected == nil)
    model.startConversation()
    precondition(model.conversation.isEmpty)
    let blank = model.conversationID
    model.startConversation()
    precondition(model.conversationID != blank && model.conversation.isEmpty)
    precondition(model.currentRoom == nil && model.recentChats.count == 2)
    let root = URL(fileURLWithPath: CommandLine.arguments[1]).appendingPathComponent(
      UUID().uuidString)
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: root) }
    let file = root.appendingPathComponent("test.json")
    let card = Card(
      version: 1, type: "chat", state: "ready", message: "답변", sources: nil, actions: [], data: nil)
    let turns = (0..<66).map { ChatModel.Turn(id: UUID(), question: String($0), reply: card) }
    let original = try JSONEncoder().encode(
      JournalStore.Snapshot(turns: turns, reminders: [], firstTurn: 12))
    try original.write(to: file)
    let store = JournalStore(legacy: file)
    let before = try store.restore()
    precondition(before.firstTurn == 12 && before.turns.count == 66)
    try store.save(turns, reminders: [], firstTurn: 12, changed: nil)
    let firstPage = file.appendingPathExtension("turns").appendingPathComponent("0.json")
    let first = try Data(contentsOf: firstPage)
    try store.save(turns, reminders: [], firstTurn: 65, changed: 64)
    let after = try JournalStore(legacy: file).restore()
    let verifiedFirst = try Data(contentsOf: firstPage)
    let verifiedOriginal = try Data(contentsOf: file)
    precondition(first == verifiedFirst && original == verifiedOriginal)
    precondition(after.turns.map(\.id) == turns.map(\.id) && after.firstTurn == 65)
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
