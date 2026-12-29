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
      ["message": "식사 선택", "request_id": UUID().uuidString], token: token
    ) { _ in }
    precondition(reply.type == "meal_selection" && reply.actions.map(\.id) == ["cook", "clear_fridge"])
    _ = try await api.data("food", token: token)
    for (question, kind) in [
      ("재고", "inventory"), ("식비", "budget"), ("계란 보관법", "guide"), ("창가에 이슬이 맺혀", "guide"),
      ("도마 세척법", "guide"),
    ] {
      let card = try await api.stream(
        ["message": question, "request_id": UUID().uuidString], token: token
      ) { _ in }
      guard card.type == kind else { throw APIError.invalid }
      if kind == "guide" {
        guard let source = card.sources?.first, source.link != nil,
          card.message.contains(source.excerpt)
        else { throw APIError.invalid }
        print("Verified source", source.publisher)
      } else {
        print("Verified", kind)
      }
    }
    _ = try await api.data("auth/logout", token: token, body: [:])
    print("Swift session + meal selection + food snapshot + logout passed")
  }
}
