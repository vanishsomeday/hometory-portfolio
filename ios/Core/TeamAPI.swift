import Foundation
import Security

struct UserSession: Codable {
  let access_token: String
  let refresh_token: String
  let expires_in: Int
}

struct SessionStore {
  let host: String
  private var query: [String: Any] {
    [
      kSecClass as String: kSecClassGenericPassword,
      kSecAttrService as String: "AI-Team5.session.v1",
      kSecAttrAccount as String: host,
    ]
  }

  func load() -> UserSession? {
    var q = query
    q[kSecReturnData as String] = true
    var value: CFTypeRef?
    guard SecItemCopyMatching(q as CFDictionary, &value) == errSecSuccess,
      let data = value as? Data
    else { return nil }
    return try? JSONDecoder().decode(UserSession.self, from: data)
  }

  func save(_ session: UserSession) throws {
    let attrs: [String: Any] = [
      kSecValueData as String: try JSONEncoder().encode(session),
      kSecAttrAccessible as String: kSecAttrAccessibleWhenUnlockedThisDeviceOnly,
    ]
    var result = SecItemUpdate(query as CFDictionary, attrs as CFDictionary)
    if result == errSecItemNotFound {
      result = SecItemAdd(query.merging(attrs) { _, new in new } as CFDictionary, nil)
    }
    if result != errSecSuccess { throw APIError.storage }
  }

  func clear() { SecItemDelete(query as CFDictionary) }
}

struct Card: Codable, Identifiable {
  struct Action: Codable, Identifiable { let id, label: String }
  let id = UUID()
  let version: Int
  let type, state, message: String
  struct Recipe: Codable {
    let title: String
    let minutes: Int
    let available, extra: [String]
    let prepare, cook, finish: String
    let steps: [String]?
    var stock_note: String? = nil
    var instructions: [String] {
      if let steps, !steps.isEmpty { return steps }
      return [prepare, cook, finish].filter { !$0.isEmpty }
    }
  }
  struct Option: Codable {
    let label: String
    let recipe: Recipe?
    let detail: String?
  }
  struct ExpenseDraft: Codable {
    let day, name: String
    let amount: Int
    let food: Bool
  }
  struct Details: Codable {
    var expense: ExpenseDraft? = nil
    var lookup, start, end: String?
    var priority: [String]? = nil
    var changes: [StockSuggestion]? = nil
    var constraints: [String]? = nil
    var minutes: Int? = nil
    var origin: String? = nil
    let recipe: Recipe?
    let options: [Option]?
  }
  var isReplyPrompt: Bool { type == "chat" && state == "needs_input" }
  var options: [Option] {
    if type == "recipe", let recipe = data?.recipe {
      return [Option(label: recipe.title, recipe: recipe, detail: nil)]
    }
    let minimum = type == "recipe" ? 1 : 2
    guard let list = data?.options, (minimum...4).contains(list.count),
      Set(list.map(\.label)).count == list.count,
      list.allSatisfy({ !$0.label.isEmpty && (isReplyPrompt || $0.recipe != nil || $0.detail?.isEmpty == false) })
    else { return [] }
    return list
  }
  struct Source: Codable, Identifiable {
    let chunk_id: UUID
    var id: UUID { chunk_id }
    let publisher, title, excerpt, url: String
    var link: URL? {
      guard let parsed = URL(string: url), parsed.scheme == "https", parsed.user == nil,
        parsed.password == nil,
        let host = parsed.host,
        ["www.kca.go.kr", "www.foodsafetykorea.go.kr", "www.foodsafety.gov", "www.epa.gov",
         "www.cdc.gov", "ask.fsis.usda.gov", "www.lg.com", "www.easylaw.go.kr", "www.myhome.go.kr", "aggie-horticulture.tamu.edu"]
          .contains(host)
      else { return nil }
      return parsed
    }
  }
  let sources: [Source]?
  let actions: [Action]
  let data: Details?
  var history_saved: Bool? = nil
  enum CodingKeys: CodingKey { case history_saved, version, type, state, message, actions, data, sources }
}

enum APIError: LocalizedError {
  case http(Int)
  case invalid, storage, provider
  var errorDescription: String? {
    switch self {
    case .http(401), .http(403): "계정 또는 로그인 상태를 확인해 주세요."
    case .http(422): "입력한 품목, 수량, 금액과 날짜를 확인해 주세요."
    case .http(429): "요청 한도에 도달했어요. 잠시 후 다시 확인해 주세요."
    case .http(409): "같은 요청이 이미 처리 중이에요."
    case .storage: "기기에서 세션을 저장하지 못했어요."
    case .provider: "AI 응답을 받지 못했어요. 지출과 재고는 그대로예요."
    default: "서버 응답을 확인할 수 없어요."
    }
  }
}

struct ConversationEntry: Encodable, Sendable {
  private static func describe(_ option: Card.Option) -> String {
    guard let r = option.recipe else { return option.label + " · " + (option.detail ?? "") }
    return [
      option.label, "\(r.minutes)분", "보유 " + r.available.joined(separator: ", "),
      "추가 " + r.extra.joined(separator: ", "), r.instructions.joined(separator: " · "),
    ].joined(separator: " · ")
  }
  let question, answer, kind: String
  let constraints: [String]?
  let choices: [String]
  let selected: String?
  init(
    question: String, reply: Card, index: Int?,
    reference: String? = nil
  ) {
    func clipped(_ text: String, limit: Int) -> String { String(text.unicodeScalars.prefix(limit)) }
    kind = reply.type
    self.question = clipped(question, limit: 400)
    let names = ["첫번째", "두번째", "세번째", "네번째"]
    let compact = reference?.filter { !$0.isWhitespace } ?? ""
    let referenced = reply.options.indices.filter { i in
      compact.contains(names[i]) || compact.contains("\(i+1)번")
        || compact.contains(reply.options[i].label.filter { !$0.isWhitespace })
    }
    if referenced.count == 1, let i = referenced.first {
      let option = reply.options[i]
      answer =
        clipped(reply.message, limit: 150) + "\n언급한 후보 정보: "
        + clipped(Self.describe(option), limit: 500)
    } else {
      answer = clipped(reply.message, limit: 350)
    }
    constraints = reply.data?.constraints
    choices = reply.options.map { clipped($0.label, limit: 60) }
    if let index, reply.options.indices.contains(index) {
      let option = reply.options[index]
      selected = clipped(Self.describe(option), limit: 450)
    } else {
      selected = nil
    }
  }
}

enum FoodInput {
  static func validQuantity(_ value: Double) -> Bool {
    (0.001...999999).contains(value) && (value * 1000).rounded() / 1000 == value
  }
  static func validDay(_ raw: String) -> Bool {
    guard raw.count == 10 else { return false }
    let formatter = DateFormatter()
    formatter.locale = Locale(identifier: "en_US_POSIX")
    formatter.calendar = Calendar(identifier: .gregorian)
    formatter.dateFormat = "yyyy-MM-dd"
    formatter.isLenient = false
    guard let date = formatter.date(from: raw) else { return false }
    return formatter.string(from: date) == raw
  }
}
struct TeamAPI {
  static let production = URL(string: "https://hometory-oci-demo.example.invalid")!
  let base: URL

  private func request(_ path: String, token: String?, body: [String: String]?) throws -> URLRequest
  {
    var req = URLRequest(
      url: base.appendingPathComponent(path), cachePolicy: .reloadIgnoringLocalCacheData,
      timeoutInterval: 100)
    if let token { req.setValue("Bearer " + token, forHTTPHeaderField: "Authorization") }
    if let body {
      req.httpMethod = "POST"
      req.setValue("application/json", forHTTPHeaderField: "Content-Type")
      req.httpBody = try JSONEncoder().encode(body)
    }
    return req
  }

  private func validate(_ response: URLResponse) throws {
    guard let http = response as? HTTPURLResponse else { throw APIError.invalid }
    guard (200...299).contains(http.statusCode) else { throw APIError.http(http.statusCode) }
  }

  func data(_ path: String, token: String? = nil, body: [String: String]? = nil) async throws
    -> Data
  {
    let (bytes, res) = try await URLSession.shared.data(
      for: request(path, token: token, body: body))
    try validate(res)
    return bytes
  }

  func json<T: Decodable>(_ path: String, token: String, payload: Data?, query: [URLQueryItem] = []) async throws -> T {
    var req = try request(path, token: token, body: nil)
    if !query.isEmpty { req.url = req.url?.appending(queryItems: query) }
    if let payload {
      req.httpMethod = "POST"
      req.setValue("application/json", forHTTPHeaderField: "Content-Type")
      req.httpBody = payload
    }
    let (data, res) = try await URLSession.shared.data(for: req)
    try validate(res)
    return try JSONDecoder().decode(T.self, from: data)
  }

  func session(_ path: String, body: [String: String]) async throws -> UserSession {
    let raw = try await data(path, body: body)
    return try JSONDecoder().decode(UserSession.self, from: raw)
  }

  struct DisplayName: Decodable, Sendable {
    let display_name: String?
  }

  func displayName(token: String, saving name: String? = nil) async throws -> String? {
    let payload = try name.map { try JSONEncoder().encode(["name": $0]) }
    let result: DisplayName = try await json(
      name == nil ? "me" : "web/display-name", token: token, payload: payload)
    return result.display_name
  }

  func result(_ key: UUID, token: String) async throws -> Card? {
    struct Job: Decodable {
      let status: String
      let result: Card?
    }
    let raw = try await data("jobs/" + key.uuidString, token: token)
    let job = try JSONDecoder().decode(Job.self, from: raw)
    if job.status == "failed" { throw APIError.provider }
    if let card = job.result, card.version != 1 { throw APIError.invalid }
    return job.result
  }

  func stream(
    _ body: [String: String], token: String, history: [ConversationEntry] = [], thread: UUID? = nil,
    delta: @MainActor (String) async -> Void
  )
    async throws -> Card
  {
    var req = try request("chat", token: token, body: body)
    if let thread { req.setValue(thread.uuidString, forHTTPHeaderField: "X-Conversation-Id") }
    if !history.isEmpty {
      struct Prompt: Encodable {
        let request_id: String
        let message, action: String?
        let history: [ConversationEntry]
      }
      guard let id = body["request_id"] else { throw APIError.invalid }
      req.httpBody = try JSONEncoder().encode(
        Prompt(
          request_id: id, message: body["message"], action: body["action"],
          history: Array(history.suffix(8))))
    }
    req.setValue("text/event-stream", forHTTPHeaderField: "Accept")
    let (bytes, res) = try await URLSession.shared.bytes(for: req)
    try validate(res)
    var received = ""
    var event = ""
    for try await line in bytes.lines {
      try Task.checkCancellation()
      if line.hasPrefix("event: ") { event = String(line.dropFirst(7)) }
      guard line.hasPrefix("data: ") else { continue }
      let raw = Data(line.dropFirst(6).utf8)
      switch event {
      case "text_delta":
        let text = try JSONDecoder().decode([String: String].self, from: raw)
        let chunk = text["text"] ?? ""
        received += chunk
        await delta(chunk)
      case "component":
        let card = try JSONDecoder().decode(Card.self, from: raw)
        guard card.version == 1 else { throw APIError.invalid }
        if card.type == "chat", let question = body["message"] {
          let ignored = CharacterSet.whitespacesAndNewlines.union(
            CharacterSet(charactersIn: "?!。！？."))
          let reply = card.message.trimmingCharacters(in: ignored)
          if reply.isEmpty || reply == question.trimmingCharacters(in: ignored) {
            throw APIError.provider
          }
        }
        if received.isEmpty && card.type != "confirmation" {
          // Tool results are displayed only once the server has validated them.
          await delta(card.message)
        }
        return card
      case "error": throw APIError.provider
      default: continue
      }
    }
    throw APIError.invalid
  }
}

extension Card {
  func recipes(using ingredient: String) -> [Recipe] {
    let key = ingredient.replacingOccurrences(of: " ", with: "")
    guard !key.isEmpty else { return [] }
    let candidates = options.compactMap(\.recipe).filter { recipe in
      (recipe.available + recipe.extra).contains { item in
        var prefix = ""
        for word in item.split(separator: " ") {
          prefix += word
          if prefix == key { return true }
          if !key.hasPrefix(prefix) { break }
        }
        return false
      }
    }
    guard candidates.count >= 2 else { return [] }
    return candidates.count == 4 ? candidates : Array(candidates.prefix(2))
  }
}

struct StockSuggestion: Codable, Sendable {
  var kind, name: String
  var quantity: Double?
  var unit, location: String
  var expiry_date: String? = nil
}
