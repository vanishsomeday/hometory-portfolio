import Foundation

// Explicit opt-in for a shared demo account. Restore the original value after the round trip.
@main
struct DisplayNameSmoke {
  struct Identity: Decodable {
    let user_id: UUID
    let display_name: String?
  }
  struct Guest: Decodable {
    let access_token: String
    let presentation: Bool
  }

  static func main() async throws {
    guard ProcessInfo.processInfo.environment["TEAM5_NAME_SMOKE"] == "1",
      let password = readLine(), !password.isEmpty else { throw APIError.invalid }
    let api = TeamAPI(base: TeamAPI.production)
    try await HealthClient(baseURL: api.base).check()
    var request = URLRequest(url: api.base.appendingPathComponent("web/session/restore"))
    request.httpMethod = "POST"
    request.httpShouldHandleCookies = false
    request.setValue("1", forHTTPHeaderField: "X-Chagok-Web")
    request.setValue("start", forHTTPHeaderField: "X-Presentation")
    let (bytes, _) = try await URLSession.shared.data(for: request)
    let guest = try JSONDecoder().decode(Guest.self, from: bytes)
    guard guest.presentation else { throw APIError.invalid }
    let web = guest.access_token
    let login = try await api.session("auth/login", body: [
      "email": "demo@team5.example.invalid", "password": password,
    ])
    let app = login.access_token
    func read(_ token: String) async throws -> Identity {
      try await api.json("me", token: token, payload: nil)
    }
    func logout() async {
      for token in [web, app] { _ = try? await api.data("auth/logout", token: token, body: [:]) }
    }
    let temporary = "토리" + String(UUID().uuidString.prefix(4))
    var restore: String?
    do {
      let before = try await read(app)
      let browser = try await read(web)
      guard before.user_id == browser.user_id, before.display_name == browser.display_name else {
        throw APIError.invalid
      }
      let original = before.display_name ?? ""
      restore = original
      guard try await api.displayName(token: app, saving: temporary) == temporary,
        try await read(web).display_name == temporary else { throw APIError.invalid }
      print("iOS to web OK")
      _ = try await api.data("web/display-name", token: web, body: ["name": original])
      guard try await api.displayName(token: app) == original else { throw APIError.invalid }
      print("Web to iOS OK, original restored")
      await logout()
    } catch {
      if let restore, (try? await read(app).display_name) == temporary {
        _ = try await api.displayName(token: app, saving: restore)
      }
      await logout()
      throw error
    }
  }
}
