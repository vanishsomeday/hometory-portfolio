import Foundation

/// Food tasks follow the lot's lifetime. They are never copied into the user's journal.
struct HomePlan {
  struct Food {
    let id: UUID
    let name: String
    let days: Int?
    let estimated: Bool
    let checkOnly: Bool
  }
  struct Task: Identifiable {
    let id: UUID
    let title, subtitle, due: String
    let days: Int
  }
  let tasks: [Task]
  let headline, detail, suggestion: String
  let names: [String]

  static func dayLabel(_ n: Int) -> String {
    if n < 0 { return "기한 경과" }
    return n == 0 ? "오늘" : "D-\(n)"
  }
  static func withParticle(_ name: String) -> String {
    guard let code = name.unicodeScalars.last?.value, (0xAC00...0xD7A3).contains(code) else {
      return name + "로"
    }
    let last = (code - 0xAC00) % 28
    return name + (last == 0 || last == 8 ? "로" : "으로")
  }
  init(foods: [Food], remaining: Int?) {
    let sorted = foods.sorted { ($0.days ?? Int.max) < ($1.days ?? Int.max) }
    var seen = Set<String>()
    names = sorted.map(\.name).filter { seen.insert($0).inserted }
    let deadlines = sorted.compactMap { food -> Task? in
      guard let days = food.days, days <= 3 else { return nil }
      let inspect = days < 0 || food.checkOnly
      let source = food.checkOnly ? "확인일" : food.estimated ? "추정 소비기한" : "소비기한"
      return Task(
        id: food.id, title: food.name + (inspect ? " 상태 확인" : " 먼저 쓰기"),
        subtitle: "냉장노트 · " + source, due: Self.dayLabel(days), days: days)
    }
    tasks = deadlines
    if let first = tasks.first, let food = sorted.first {
      if first.days < 0 || food.checkOnly {
        headline = food.name + " 확인해요"
        detail = first.days < 0 ? "표시 기한이 지났어요" : "보관 상태와 표시 날짜를 확인해요"
        suggestion = food.name + " 보관 상태는 어떻게 확인해?"
      } else {
        headline = food.name + "부터 써요"
        let label = food.estimated ? "추정 소비기한" : "소비기한"
        detail =
          label
          + (first.days == 0
            ? "이 오늘이에요" : "이 " + (first.days == 1 ? "하루" : "\(first.days)일") + " 남았어요")
        suggestion = Self.withParticle(food.name) + " 뭐 해 먹을까?"
      }
    } else if let food = sorted.first {
      headline = food.name + " 어때요?"
      detail = "보관 중인 재료로 한 끼를 준비해요"
      suggestion = Self.withParticle(food.name) + " 뭐 해 먹을까?"
    } else if let remaining, remaining > 0 {
      headline = "식비를 살펴봐요"
      detail = "이번 주 \(remaining.formatted())원 남았어요"
      suggestion = "남은 식비로 식단 짜 줄래?"
    } else {
      headline = "뭘 도와드릴까요?"
      detail = "궁금한 걸 토리에게 물어보세요"
      suggestion = "오늘 뭐 먹을까?"
    }
  }
}

/// Use the same date-only keys as the server, independent of device locale.
struct FoodMonth {
  private static var calendar: Calendar {
    var cal = Calendar(identifier: .gregorian)
    cal.timeZone = TimeZone(identifier: "Asia/Seoul")!
    return cal
  }
  static var today: String {
    let parts = calendar.dateComponents([.year, .month, .day], from: Date())
    return String(format: "%04d-%02d-%02d", parts.year!, parts.month!, parts.day!)
  }
  let month, day: Int
  let title: String
  let cells: [String?]
  private let first: Date

  init(_ selected: String) {
    let parts = selected.split(separator: "-").compactMap { Int($0) }
    let cal = Self.calendar
    month = parts[1]
    day = parts[2]
    title = "\(parts[0])년 \(parts[1])월"
    let start = cal.date(from: DateComponents(year: parts[0], month: parts[1], day: 1))!
    first = start
    let blanks = cal.component(.weekday, from: start) - 1
    let days = cal.range(of: .day, in: .month, for: start)!
    cells = Array(repeating: nil, count: blanks) + days.map {
      String(selected.prefix(8)) + String(format: "%02d", $0)
    }
  }
  func shift(_ offset: Int) -> String {
    let cal = Self.calendar
    let date = cal.date(byAdding: .month, value: offset, to: first)!
    return String(format: "%04d-%02d-01", cal.component(.year, from: date), cal.component(.month, from: date))
  }
  static func question(_ names: [String]) -> String {
    var distinct = [String]()
    for name in names where !distinct.contains(name) {
      if (distinct + [name]).joined(separator: ", ").unicodeScalars.count > 360 { break }
      distinct.append(name)
    }
    return distinct.joined(separator: ", ") + " 활용해서 만들 수 있는 요리를 추천해 줘"
  }
}
