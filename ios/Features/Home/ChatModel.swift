import SwiftUI

@MainActor
final class ChatModel: ObservableObject {
  struct Turn: Identifiable, Codable {
    var date = Date()
    let id: UUID
    let question: String
    let reply: Card
    var selected: Int?
    var result: String?
    var walkSummary: String?
    var walkMinutes: Int?
    var topic: String?
    var category: String { topic ?? ChatModel.topic(question, reply.type) }
    func context(reference: String?) -> ConversationEntry {
      ConversationEntry(
        question: question, reply: reply, index: selected, walk: walkSummary, minutes: walkMinutes,
        reference: reference)
    }
  }
  nonisolated static func topic(_ question: String, _ kind: String, previous: String? = nil)
    -> String
  {
    switch kind {
    case "recipe", "meal_selection", "delivery": return "식사"
    case "inventory", "confirmation": return "냉장고"
    case "budget", "receipt": return "지출"
    case "checklist": return "생활"
    case "walk": return "생활"
    default: break
    }
    let q = question.filter { !$0.isWhitespace }
    let groups = [
      (
        "지출",
        ["식비", "잔액", "예산", "지출", "가계부", "결제", "가격", "얼마", "원썼", "원샀", "영수증", "카드값", "살림지갑", "월세"]
      ),
      (
        "식사",
        [
          "냉장고털기", "레시피", "메뉴", "뭐먹", "뭐해먹", "배달", "식사", "요리", "조리법", "아침", "점심", "저녁", "만들까", "맛집",
          "배고",
        ]
      ),
      ("생활", ["산책", "청소", "세탁", "환기", "누수", "일정", "입주", "분리배출", "정리", "곰팡이"]),
      (
        "냉장고",
        ["냉장", "냉동", "재고", "재료", "소비기한", "유통기한", "보관", "남았", "샀어", "추가해", "계란", "달걀", "우유", "두부"]
      ),
    ]
    for (label, words) in groups where words.contains(where: q.contains) { return label }
    if let previous,
      ["그럼", "다른", "그거", "그건", "그걸", "더알려", "또추천", "다시", "계속"].contains(where: q.hasPrefix)
    {
      return previous
    }
    return "생활"
  }

  struct Outgoing: Identifiable {
    let id = UUID()
    let question: String
    let action: String?
  }
  // Only completed turns enter history and the on-device journal.
  @Published private(set) var outgoing: Outgoing?
  @Published private var firstTurn = 0
  var conversation: ArraySlice<Turn> { turns.dropFirst(firstTurn) }
  @Published var conversationID = UUID()
  func startConversation() {
    guard !busy, pending == nil else { return }
    outgoing = nil
    firstTurn = turns.count
    lastOrigin = ""
    conversationID = UUID()
    issue = nil
    persistJournal()
  }
  func select(_ index: Int?, for id: UUID) {
    guard !busy, let last = turns.last, last.id == id else { return }
    turns[turns.count - 1].selected = index
    persistJournal(changed: turns.count - 1)
  }
  func recordWalk(_ summary: String, minutes: Int, origin: String, id: UUID) {
    guard let index = turns.firstIndex(where: { $0.id == id }) else { return }
    if turns.last?.id == id { lastOrigin = origin }
    turns[index].walkSummary = summary
    turns[index].walkMinutes = minutes
    persistJournal(changed: index)
  }
  @Published private(set) var signedIn = false
  @Published private(set) var busy = false
  @Published private(set) var turns: [Turn] = []
  @Published private(set) var partial = ""
  @Published var issue: String?
  @Published var pending: UUID?
  struct Reminder: Identifiable, Codable {
    var id = UUID()
    var title: String
    var category: String
    var date: Date
    var done = false
    var recurrence: Recurrence?
    var anchorDay: Int?
    var completedAt: Date?
    var moveTemplate: String?
  }
  @Published var reminders: [Reminder] = []
  @Published private(set) var introComplete = false
  func setIntroComplete(_ value: Bool) {
    introComplete = value
    if let nameKey { UserDefaults.standard.set(value, forKey: nameKey + ".intro") }
  }
  private var nameKey: String?
  @Published private(set) var displayName = ""
  func setDisplayName(_ value: String) {
    guard let nameKey else { return }
    displayName = String(value.prefix(16))
    UserDefaults.standard.set(displayName, forKey: nameKey)
  }
  private var journal: JournalStore?
  private func restoreJournal(_ token: String) {
    // Use sub only to partition local files after the server has issued the session.
    let parts = token.split(separator: ".")
    guard parts.count == 3 else { return }
    var raw = String(parts[1]).replacingOccurrences(of: "-", with: "+").replacingOccurrences(
      of: "_", with: "/")
    while raw.count % 4 != 0 { raw += "=" }
    guard let data = Data(base64Encoded: raw),
      let payload = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
      let sub = payload["sub"] as? String, let uid = UUID(uuidString: sub)
    else { return }
    let path = URL.applicationSupportDirectory.appending(
      path: "\(store.host)-\(uid.uuidString).json")
    guard path != journal?.legacy else { return }
    let key = "home.name." + store.host + "." + uid.uuidString
    nameKey = key
    introComplete =
      UserDefaults.standard.object(forKey: key + ".intro") as? Bool
      ?? UserDefaults.standard.bool(forKey: "chagok.intro.v1")
    displayName = UserDefaults.standard.string(forKey: key) ?? ""
    do {
      let store = JournalStore(legacy: path)
      let restored = try store.restore()
      turns = restored.turns
      reminders = restored.reminders
      firstTurn = min(turns.count, max(0, restored.firstTurn ?? 0))
      journal = store
    } catch { issue = "토리로그를 읽지 못해 원본을 보존했습니다. 기기를 잠금 해제한 뒤 다시 로그인해 주세요." }
  }
  var canDeleteHistory: Bool { journal != nil && !busy && pending == nil && outgoing == nil }

  func deleteHistory(_ ids: Set<UUID>) throws {
    guard canDeleteHistory, let journal else { throw APIError.invalid }
    let updated = try journal.deleting(ids, from: turns, reminders: reminders, firstTurn: firstTurn)
    if let last = turns.last, ids.contains(last.id) { lastOrigin = "" }
    firstTurn = updated.firstTurn ?? 0
    #if os(iOS)
      for id in ids { reviewDrafts.removeValue(forKey: id)?.estimate?.cancel() }
    #endif
    turns = updated.turns
    conversationID = UUID()
  }

  func persistJournal(changed: Int? = nil) {
    guard let journal else { return }
    do {
      try journal.save(turns, reminders: reminders, firstTurn: firstTurn, changed: changed)
    } catch { issue = "이 기기에 토리로그와 달력을 저장할 수 없어요." }
  }
  private(set) var lastOrigin = ""
  static weak var activeHousehold: ChatModel?
  private var active: UserSession?
  private var expires = Date.distantPast
  private let api: TeamAPI
  private let store: SessionStore
  private var pendingKey: String { "lastRequest." + api.base.absoluteString }

  init(base: URL) {
    api = TeamAPI(base: base)
    store = SessionStore(host: base.absoluteString)
  }

  private func accept(_ session: UserSession) throws {
    try store.save(session)
    active = session
    restoreJournal(session.access_token)
    expires = Date().addingTimeInterval(Double(session.expires_in) - 60)
    signedIn = true
    Self.activeHousehold = self
  }

  #if os(iOS)
    var reviewDrafts: [UUID: StockReviewDraft] = [:]
  #endif
  private(set) var stockWriters: [UUID: StockAutosave] = [:]
  @Published private(set) var stockChange = 0

  func stockWriter(lot: UUID, revision: UUID, initial: StockAutosave.Values) -> StockAutosave {
    if let existing = stockWriters[lot] { return existing }
    let writer = StockAutosave(lot: lot, revision: revision, initial: initial) { [weak self] edit in
      guard let self else { throw CancellationError() }
      let _: [String: Double] = try await self.food("food/stock", JSONEncoder().encode(edit))
    }
    writer.notify = { [weak self, weak writer] in
      guard let self, let writer, self.stockWriters[lot] === writer else { return }
      self.stockChange += 1
    }
    stockWriters[lot] = writer
    return writer
  }

  func releaseStock(_ lot: UUID) {
    stockWriters.removeValue(forKey: lot)?.invalidate()
  }
  func reconcileStock(_ revisions: [UUID: UUID]) {
    for (id, writer) in stockWriters where !writer.editing && writer.status == nil {
      if revisions[id] == writer.revision || revisions[id] == nil { releaseStock(id) }
    }
  }

  private func forget() {
    stockWriters.values.forEach { $0.invalidate() }
    stockWriters.removeAll()
    #if os(iOS)
      reviewDrafts.values.forEach { $0.estimate?.cancel() }
      reviewDrafts.removeAll()
    #endif
    #if os(iOS)
      LocalAlerts.shared.clear()
    #endif
    store.clear()
    active = nil
    signedIn = false
    Self.activeHousehold = nil
    outgoing = nil
    partial = ""
    lastOrigin = ""
    nameKey = nil
    introComplete = false
    displayName = ""
    journal = nil
    reminders = []
    firstTurn = 0
    turns = []
    pending = nil
    UserDefaults.standard.removeObject(forKey: pendingKey)
  }

  private var refreshTask: Task<String, Error>?
  private func token() async throws -> String {
    guard let session = active else { throw APIError.http(401) }
    if expires > Date() { return session.access_token }
    if let refreshTask { return try await refreshTask.value }
    let task = Task { @MainActor in
      defer { self.refreshTask = nil }
      do {
        let next = try await self.api.session(
          "auth/refresh", body: ["refresh_token": session.refresh_token])
        try self.accept(next)
        return next.access_token
      } catch APIError.http(401) {
        self.forget()
        throw APIError.http(401)
      }
    }
    refreshTask = task
    return try await task.value
  }

  func restore() async {
    guard !busy, !signedIn else { return }
    guard let session = store.load() else {
      #if DEBUG && os(iOS) && !targetEnvironment(simulator)
        // A paired development Mac can supply a session for this launch only.
        let key = "TEAM5_INITIAL_REFRESH"
        guard api.base == TeamAPI.production, let raw = getenv(key) else { return }
        let refresh = String(cString: raw)
        unsetenv(key)
        guard !refresh.isEmpty else { return }
        busy = true
        defer { busy = false }
        do {
          let next = try await api.session("auth/refresh", body: ["refresh_token": refresh])
          forget()
          try accept(next)
          issue = nil
        } catch { issue = error.localizedDescription }
      #endif
      return
    }
    busy = true
    defer { busy = false }
    active = session
    expires = .distantPast
    do {
      _ = try await token()
      pending = UserDefaults.standard.string(forKey: pendingKey).flatMap(UUID.init(uuidString:))
      if let id = pending { await recoverResult(id) }
    } catch { issue = error.localizedDescription }
  }

  func login(_ email: String, password: String) async {
    guard !busy, !signedIn else { return }
    let email = email.trimmingCharacters(in: .whitespacesAndNewlines)
    busy = true
    issue = nil
    defer { busy = false }
    do {
      let session = try await api.session(
        "auth/login", body: ["email": email, "password": password])
      forget()
      try accept(session)
    } catch APIError.http(401) {
      issue = "팀 계정 이메일과 비밀번호가 일치하지 않아요. 입력 내용을 확인해 주세요."
    } catch { issue = error.localizedDescription }
  }

  func logout() async {
    guard !busy else { return }
    busy = true
    issue = nil
    let old = try? await token()
    forget()
    if let old {
      do { _ = try await api.data("auth/logout", token: old, body: [:]) } catch {
        issue = "이 기기에서 로그아웃했어요. 서버 세션 해제는 확인하지 못했어요."
      }
    }
    busy = false
  }

  func dismissPending() {
    pending = nil
    UserDefaults.standard.removeObject(forKey: pendingKey)
  }

  func food<T: Decodable & Sendable>(_ path: String, _ payload: Data? = nil) async throws -> T {
    try await api.json(path, token: token(), payload: payload)
  }

  func recover() async {
    guard !busy, let id = pending else { return }
    busy = true
    defer { busy = false }
    await recoverResult(id)
  }

  private func recoverResult(_ id: UUID) async {
    if turns.contains(where: { $0.id == id }) {
      outgoing = nil
      dismissPending()
      return
    }
    do {
      if let card = try await api.result(id, token: try await token()) {
        complete(id, question: outgoing?.question ?? "이전 요청", card: card)
        issue = nil
        dismissPending()
      } else {
        issue = "아직 처리 중이에요. 잠시 뒤 결과를 확인해 주세요."
      }
    } catch APIError.http(404) {
      dismissPending()
      issue = "서버에 남은 결과가 없어요. 질문을 다시 보내 주세요."
    } catch APIError.provider {
      dismissPending()
      issue = APIError.provider.localizedDescription
    } catch { issue = error.localizedDescription }
  }

  @discardableResult
  func send(_ text: String, action: String? = nil) -> Bool {
    guard !busy, pending == nil, text.count <= 400,
      !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    else { return false }
    let command =
      action
      ?? (text.trimmingCharacters(in: .whitespacesAndNewlines) == "냉장고 털기" ? "clear_fridge" : nil)
    let message = Outgoing(question: text, action: command)
    busy = true
    outgoing = message
    issue = nil
    partial = ""
    Task { await transmit(message) }
    return true
  }

  func takeFailedQuestion() -> String? {
    guard !busy, pending == nil, let message = outgoing else { return nil }
    outgoing = nil
    issue = nil
    return message.question
  }

  @MainActor static func reveal(_ text: String, append: (String) -> Void) async {
    let stride = max(1, (text.count + 69) / 70)
    var rest = text[...]
    while !rest.isEmpty && !Task.isCancelled {
      let chunk = rest.prefix(stride)
      append(String(chunk))
      rest = rest.dropFirst(chunk.count)
      try? await Task.sleep(for: .milliseconds(14))
    }
  }

  private func transmit(_ message: Outgoing) async {
    let (id, text, action) = (message.id, message.question, message.action)
    defer {
      busy = false
      partial = ""
    }
    var body = ["request_id": id.uuidString]
    if let action { body["action"] = action } else { body["message"] = text }
    do {
      let access = try await token()
      pending = id
      UserDefaults.standard.set(id.uuidString, forKey: pendingKey)
      let history = conversation.suffix(8).map {
        $0.context(reference: $0.id == conversation.last?.id ? text : nil)
      }
      let card = try await api.stream(body, token: access, history: history) { chunk in
        await Self.reveal(chunk) { piece in
          if self.outgoing?.id == id { self.partial += piece }
        }
      }
      guard outgoing?.id == id else { return }
      complete(id, question: text, card: card)
      dismissPending()
    } catch APIError.http(let code) {
      if code == 401 { forget() }
      if code != 409 { dismissPending() }
      issue = APIError.http(code).localizedDescription
    } catch APIError.provider {
      dismissPending()
      issue = APIError.provider.localizedDescription
    } catch { issue = "연결이 끊겼어요. 다시 보내기 전에 처리 결과를 확인해 주세요." }
  }

  private func withSchedule(_ card: Card) -> Card {
    guard card.type == "checklist", let info = card.data else { return card }
    let day = ReceiptLine.day
    var message = card.message
    if info.lookup == "week", let start = info.start, let end = info.end {
      let items = reminders.filter { !$0.done && (start...end).contains(day.string(from: $0.date)) }
        .sorted { $0.date < $1.date }
      let lines = items.prefix(12).map { "\(day.string(from: $0.date).suffix(5)) · \($0.title)" }
      message += lines.isEmpty ? "\n이번 주 미완료 일정은 없어요." : "\n아직 남은 일정\n" + lines.joined(separator: "\n")
      if items.count > 12 { message += "\n외 \(items.count - 12)건" }
    } else if info.lookup == "bedding" {
      if let last = reminders.filter({ ($0.title.contains("이불") || $0.title.contains("침구")) && ($0.title.contains("빨") || $0.title.contains("세탁")) }).compactMap(\.completedAt).max() {
        message = "마지막으로 이불 세탁을 완료한 날은 \(day.string(from: last))이에요."
      }
      if let next = reminders.filter({ !$0.done && ($0.title.contains("이불") || $0.title.contains("침구")) && ($0.title.contains("빨") || $0.title.contains("세탁")) }).map(\.date).min() {
        message += "\n다음 일정은 \(day.string(from: next))이에요."
      }
    }
    return Card(version: card.version, type: card.type, state: card.state, message: message,
      sources: card.sources, actions: card.actions, data: info)
  }

  private func complete(_ id: UUID, question text: String, card: Card) {
    if outgoing?.id == id { outgoing = nil }
    guard !turns.contains(where: { $0.id == id }) else { return }
    if card.type == "walk" {
      if let origin = card.data?.origin, !origin.isEmpty {
        lastOrigin = origin
      } else if text.contains("현재") || text.contains("근처") || text.contains("여기") {
        lastOrigin = ""
      }
      let clean = Card(
        version: card.version, type: card.type, state: card.state, message: card.message,
        sources: card.sources, actions: card.actions,
        data: .init(minutes: card.data?.minutes, origin: nil, recipe: nil, options: nil))
      turns.append(Turn(id: id, question: "산책 경로 추천", reply: clean))
    } else {
      lastOrigin = ""
      let card = withSchedule(card)
      let category = Self.topic(text, card.type, previous: conversation.last?.category)
      turns.append(Turn(id: id, question: text, reply: card, topic: category))
    }
    persistJournal()
  }
}

extension ChatModel {
  func seasonalRecipes(_ name: String) async throws -> [Card.Recipe] {
    let access = try await token()
    try Task.checkCancellation()
    let id = UUID().uuidString
    let card: Card
    do {
      card = try await api.stream(
        ["request_id": id, "action": "cook", "seasonal_ingredient": name],
        token: access
      ) { _ in }
    } catch APIError.http(422) {
      // Older servers reject the new field before creating a job.
      try Task.checkCancellation()
      card = try await api.stream(
        ["request_id": id, "message": "제철 재료 \(name)을 주재료로 쓰는 요리를 추천해 줘. 모든 메뉴에 \(name)을 넣어 줘."],
        token: access
      ) { _ in }
    }
    return card.recipes(using: name)
  }
}

extension ChatModel {
  func recordChange(_ id: UUID, title: String, summary: String) {
    stockChange += 1
    if let i = turns.firstIndex(where: { $0.id == id }) {
      turns[i].result = summary
      persistJournal(changed: i)
    } else {
      let card = Card(
        version: 1, type: "inventory", state: "saved", message: "냉장노트에 반영했어요.", sources: nil,
        actions: [], data: nil)
      var turn = Turn(id: id, question: title, reply: card)
      turn.result = summary
      turns.append(turn)
      persistJournal()
    }
  }
  func refreshHousehold() { stockChange += 1 }
}

extension ChatModel {
  func cookingAnswer(
    _ recipe: Card.Recipe, step: Int, question: String, append: @MainActor (String) -> Void
  ) async throws -> String {
    let context = recipe.title + " 조리 중. 현재 단계: " + recipe.instructions[step] + ". 이 단계 질문에만 답해줘. "
    let card = try await api.stream(
      ["request_id": UUID().uuidString, "message": String((context + question).prefix(400))],
      token: token()
    ) { chunk in await Self.reveal(chunk, append: append) }
    return card.message
  }
}
