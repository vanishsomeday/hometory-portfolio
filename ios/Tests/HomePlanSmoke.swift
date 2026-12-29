import Foundation

@main struct HomePlanSmoke {
  static func main() {
    let id = UUID()
    func food(_ days: Int?, check: Bool = false) -> HomePlan.Food {
      .init(id: id, name: "두부", days: days, estimated: true, checkOnly: check)
    }
    func plan(_ foods: [HomePlan.Food]) -> HomePlan {
      HomePlan(foods: foods, remaining: 0)
    }
    let soon = plan([food(1)])
    precondition(soon.tasks.map(\.id) == [id])
    precondition(soon.detail.contains("추정 소비기한") && soon.suggestion == "두부로 뭐 해 먹을까?")
    precondition(plan([food(3)]).tasks.map(\.id) == [id])
    precondition(plan([food(4)]).tasks.isEmpty && plan([food(nil)]).tasks.isEmpty)
    precondition(plan([food(0)]).tasks.first?.due == "오늘")
    precondition(plan([food(-1)]).headline.contains("확인"))
    precondition(plan([food(1, check: true)]).tasks.first?.title.contains("확인") == true)
    precondition(plan([]).tasks.map(\.id) == [])
    precondition(HomePlan.withParticle("계란") == "계란으로" && HomePlan.withParticle("쌀") == "쌀로")
    print("Home plan checks passed")
  }
}
