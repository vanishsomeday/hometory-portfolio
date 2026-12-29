import Foundation

struct ShoppingReport: Decodable, Sendable {
  struct Suggestion: Decodable, Sendable, Identifiable {
    let name, reason: String
    var id: String { name }
  }
  let shopping, hidden: [String]
  let suggestions: [Suggestion]
}

struct WalletReport: Decodable, Sendable {
  struct Category: Decodable, Sendable, Identifiable {
    let name: String
    let amount: Int
    var id: String { name }
    init(from decoder: Decoder) throws {
      var pair = try decoder.unkeyedContainer()
      name = try pair.decode(String.self)
      amount = try pair.decode(Int.self)
    }
  }
  let end: String
  let total, week_total: Int
  let budgets: [String: Int]
  let categories: [Category]

  static func balance(_ limit: Int?, _ spent: Int) -> String {
    guard let limit else { return "예산 미설정" }
    return abs(limit - spent).formatted() + (limit < spent ? "원 초과" : "원 남음")
  }
  func payload(month: String, week: String) throws -> Data {
    // An explicitly cleared limit is JSON null. Omitting the key is invalid.
    let values: [String: Any] = [
      "as_of": end, "monthly": Int(month) as Any? ?? NSNull(),
      "weekly": Int(week) as Any? ?? NSNull(),
    ]
    return try JSONSerialization.data(withJSONObject: values)
  }
}

struct LotTiming {
  enum Level: Int { case urgent, middle, early, check }
  let level: Level
  let label: String
  init(days: Int, span: Int?, check: Bool, estimated: Bool) {
    let duration = (span ?? 0) >= days ? (span ?? 10) : 10
    if check {
      level = .check
    } else if days <= 1 || days * 3 <= duration {
      level = .urgent
    } else if days * 3 <= duration * 2 {
      level = .middle
    } else {
      level = .early
    }
    let kind = check ? "확인일" : estimated ? "추정 소비기한" : "소비기한"
    if days < 0 {
      label = "\(kind) \(-days)일 경과 · 상태 확인"
    } else if check {
      label = days == 0 ? "오늘 확인" : days == 1 ? "내일 확인" : "\(days)일 후 확인"
    } else {
      label = kind + " " + (days == 0 ? "오늘까지" : days == 1 ? "내일까지" : "\(days)일 남음")
    }
  }
}
