import SwiftUI

@MainActor
final class ChatModel: ObservableObject {
  struct Turn: Identifiable {
    let id: UUID
    let question: String
    let reply: Card
  }
  @Published private(set) var signedIn = false
  @Published private(set) var busy = false
  @Published private(set) var turns: [Turn] = []
  @Published private(set) var partial = ""
  @Published var issue: String?
  @Published var pending: UUID?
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
    expires = Date().addingTimeInterval(Double(session.expires_in) - 60)
    signedIn = true
  }

  private func forget() {
    store.clear()
    active = nil
    signedIn = false
    partial = ""
    turns = []
    pending = nil
    UserDefaults.standard.removeObject(forKey: pendingKey)
  }

  private func token() async throws -> String {
    guard let session = active else { throw APIError.http(401) }
    if expires > Date() { return session.access_token }
    do {
      let next = try await api.session(
        "auth/refresh", body: ["refresh_token": session.refresh_token])
      try accept(next)
      return next.access_token
    } catch APIError.http(401) {
      forget()
      throw APIError.http(401)
    }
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
      if pending != nil { await recover() }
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
    guard let id = pending else { return }
    busy = true
    defer { busy = false }
    do {
      if let card = try await api.result(id, token: try await token()) {
        turns.append(Turn(id: id, question: "이전 요청", reply: card))
        issue = nil
        dismissPending()
      } else {
        issue = "아직 처리 중이에요. 잠시 뒤 결과를 확인해 주세요."
      }
    } catch APIError.provider {
      dismissPending()
      issue = APIError.provider.localizedDescription
    } catch { issue = error.localizedDescription }
  }

  func send(_ text: String, action: String? = nil) async -> Bool {
    guard !busy, pending == nil, !text.isEmpty else { return false }
    busy = true
    issue = nil
    partial = ""
    defer {
      busy = false
      partial = ""
    }
    let id = UUID()
    var body = ["request_id": id.uuidString]
    if let action { body["action"] = action } else { body["message"] = text }
    do {
      let access = try await token()
      pending = id
      UserDefaults.standard.set(id.uuidString, forKey: pendingKey)
      let card = try await api.stream(body, token: access) { self.partial += $0 }
      turns.append(Turn(id: id, question: text, reply: card))
      dismissPending()
      return true
    } catch APIError.http(let code) {
      if code == 401 { forget() }
      if code != 409 { dismissPending() }
      issue = APIError.http(code).localizedDescription
    } catch APIError.provider {
      dismissPending()
      issue = APIError.provider.localizedDescription
    } catch { issue = "연결이 끊겼어요. 다시 보내기 전에 처리 결과를 확인해 주세요." }
    return false
  }
}
