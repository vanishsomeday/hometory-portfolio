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
    enum Kind { case fridge, wallet, calendar }
    let id: UUID
    let kind: Kind
    let title, subtitle, due: String
    let days: Int
    var isFood: Bool { kind == .fridge }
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
  init(foods: [Food], reminders: [Task], remaining: Int?) {
    let sorted = foods.sorted { ($0.days ?? Int.max) < ($1.days ?? Int.max) }
    var seen = Set<String>()
    names = sorted.map(\.name).filter { seen.insert($0).inserted }
    let deadlines = sorted.compactMap { food -> Task? in
      guard let days = food.days, days <= 3 else { return nil }
      let inspect = days < 0 || food.checkOnly
      let source = food.checkOnly ? "확인일" : food.estimated ? "추정 소비기한" : "소비기한"
      return Task(
        id: food.id, kind: .fridge, title: food.name + (inspect ? " 상태 확인" : " 먼저 쓰기"),
        subtitle: "냉장노트 · " + source, due: Self.dayLabel(days), days: days)
    }
    tasks = (deadlines + reminders).sorted { $0.days < $1.days }
    if let first = tasks.first, first.days <= 3 {
      if let food = sorted.first(where: { first.isFood && $0.id == first.id }) {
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
      } else {
        headline = first.title + " 챙겨요"
        detail =
          first.days < 0 ? "아직 완료하지 않은 일정이에요" : first.days == 0 ? "오늘 할 일이에요" : first.due + " 예정이에요"
        suggestion = first.title + " 준비를 도와줘"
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
