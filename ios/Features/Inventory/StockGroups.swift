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

extension StockGroup {
  // Only the displayed row combines package sizes. Keep lot identities for edits.
  static func display(_ stock: [FoodHome.Stock]) -> [StockGroup] {
    var index = [String: Int]()
    var rows = [StockGroup]()
    let ordered = stock.reversed().filter { $0.quantity > 0 }.sorted {
      ($0.purchased_at ?? "9999") < ($1.purchased_at ?? "9999")
    }
    for lot in ordered {
      let original = StockKey(lot.name, lot.unit).name
      let stripped = original.replacingOccurrences(
        of: #"\s*\d+(?:\.\d+)?\s*(?:kg|g|ml|l|그램|리터)$"#,
        with: "", options: [.regularExpression, .caseInsensitive])
      let name = stripped.isEmpty ? original : stripped
      let key = name.filter { !$0.isWhitespace }.lowercased()
      if let i = index[key] {
        rows[i].lots.append(lot)
      } else {
        index[key] = rows.count
        rows.append(StockGroup(id: StockKey(name, lot.unit), first: lot, lots: [lot]))
      }
    }
    return rows
  }

  var amounts: String {
    struct Package: Hashable {
      let key: StockKey
      let hint: String?
    }
    var seen = Set<Package>()
    let grouped = Dictionary(grouping: lots) { Package(key: StockKey($0.name, $0.unit), hint: $0.unit_hint) }
    return lots.compactMap { lot -> String? in
      let package = Package(key: StockKey(lot.name, lot.unit), hint: lot.unit_hint)
      guard seen.insert(package).inserted, let items = grouped[package] else { return nil }
      let total = items.reduce(0.0) { $0 + $1.quantity }
      let amount = lot.unit == "보유분" ? "보유" : total.formatted() + lot.displayUnit
      let size = package.key.name.hasPrefix(id.name) ? String(package.key.name.dropFirst(id.name.count)) : ""
      return (size + " " + amount).trimmingCharacters(in: .whitespaces)
    }.joined(separator: " · ")
  }
}
