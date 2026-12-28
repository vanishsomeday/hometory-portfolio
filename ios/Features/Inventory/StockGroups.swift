import Foundation

struct StockKey: Hashable {
  let name, unit: String
  init(_ name: String, _ unit: String) {
    let clean = name.trimmingCharacters(in: .whitespacesAndNewlines)
    self.name = clean == "달걀" ? "계란" : clean
    self.unit = unit.trimmingCharacters(in: .whitespacesAndNewlines)
  }
}

struct StockGroup: Identifiable {
  let id: StockKey
  let first: FoodHome.Stock
  var lots: [FoodHome.Stock]
  var total: Double { lots.reduce(0) { $0 + $1.quantity } }

  static func list(_ stock: [FoodHome.Stock]) -> [StockGroup] {
    var groups = [StockGroup]()
    var indices = [StockKey: Int]()
    for item in stock.filter({ $0.quantity > 0 }).sorted(by: {
      ($0.days_left ?? Int.max) < ($1.days_left ?? Int.max)
    }) {
      let key = StockKey(item.name, item.unit)
      if let index = indices[key] {
        groups[index].lots.append(item)
      } else {
        indices[key] = groups.count
        groups.append(StockGroup(id: key, first: item, lots: [item]))
      }
    }
    return groups
  }
}
