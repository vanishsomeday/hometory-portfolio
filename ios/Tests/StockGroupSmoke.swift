import Foundation

@main struct StockGroupSmoke {
  static func main() {
    func lot(_ name: String, _ count: Double, _ days: Int?, _ unit: String = "개") -> FoodHome.Stock
    {
      .init(
        id: UUID(), name: name, unit: unit, location: nil, quantity: count, revision: UUID(),
        purchased_at: nil, opened_at: nil, expiry_date: nil, check_date: nil, estimated: nil,
        days_left: days)
    }
    let original = lot("계란", 30, nil)
    let added = lot("계란", 15, 14)
    let groups = StockGroup.list([original, added, lot("계란", 1, 18, "판"), lot("우유", 0, 2, "팩")])
    precondition(groups.count == 2 && groups[0].total == 45)
    precondition(groups[0].first.id == added.id && groups[0].lots[1].id == original.id)
    precondition(groups[1].id.unit == "판" && groups[1].total == 1)
    precondition(StockGroup.list([original, lot("달걀", 1, 0)])[0].total == 31)
    precondition(StockGroup.list([original, lot("삶은계란", 2, 1)]).count == 2)
    print(
      "PASS 30 + 15, lot identity, earliest expiry, incompatible units, depleted stock, aliases")
  }
}
