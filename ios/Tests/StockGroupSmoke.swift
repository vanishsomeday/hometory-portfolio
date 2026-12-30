import Foundation

@main struct StockGroupSmoke {
  static func main() {
    func lot(_ name: String, _ count: Double, _ days: Int?, _ unit: String = "개", _ date: String? = nil) -> FoodHome.Stock
    {
      .init(
        id: UUID(), name: name, unit: unit, location: nil, quantity: count, revision: UUID(),
        purchased_at: date, opened_at: nil, expiry_date: nil, check_date: nil, estimated: nil,
        days_left: days)
    }
    let older = lot("우유 900ml", 1, 5, "팩", "2026-01-01")
    let newer = lot("우유", 2, 1, "병", "2026-01-02")
    let sameDay = lot("우유", 1, 2, "병", "2026-01-02")
    let display = StockGroup.display([newer, sameDay, older])
    precondition(display.count == 1 && display[0].id.name == "우유")
    precondition(display[0].lots.map(\.id) == [older.id, sameDay.id, newer.id])
    precondition(display[0].amounts.contains("900ml") && display[0].amounts.contains("3병"))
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
