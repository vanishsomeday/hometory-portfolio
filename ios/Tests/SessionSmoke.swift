import Foundation

// Run only with a pre-created test account. No GPT calls.
@main
struct SessionSmoke {
  static func main() async throws {
    guard let password = readLine(), !password.isEmpty else { throw APIError.invalid }
    let api = TeamAPI(base: TeamAPI.production)
    try await HealthClient(baseURL: api.base).check()
    let first = try await api.session(
      "auth/login", body: ["email": "demo@team5.example.invalid", "password": password])
    let second = try await api.session("auth/refresh", body: ["refresh_token": first.refresh_token])
    let token = second.access_token
    _ = try await api.data("me", token: token)
    let reply = try await api.stream(
      ["message": "배고파", "request_id": UUID().uuidString], token: token
    ) { _ in }
    precondition(reply.type == "meal_selection" && reply.actions.map(\.id) == ["cook", "delivery"])
    for action in reply.actions {
      let next = try await api.stream(
        ["action": action.id, "request_id": UUID().uuidString], token: token
      ) { _ in }
      precondition(next.state == "needs_input")
    }
    _ = try await api.data("auth/logout", token: token, body: [:])
    print("Swift session + meal selection + both actions + logout passed")
  }
}
