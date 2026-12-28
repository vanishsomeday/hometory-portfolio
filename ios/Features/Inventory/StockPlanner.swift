import Foundation

struct StockReviewRequest: Identifiable {
  var id = UUID()
  var title: String
  var suggestions: [StockSuggestion] = []
  var recipe: Card.Recipe? = nil
}

struct StockRow: Encodable, Identifiable {
  var id = UUID()
  var kind, name, unit, location: String
  var quantity: Double?
  var lot, revision: UUID?
  var expected: Double?
  var expiry_date: String?
  var estimated = false
  enum CodingKeys: String, CodingKey {
    case kind, name, unit, location, quantity, lot, revision, expected, expiry_date, estimated
  }
  var valid: Bool {
    guard let q = quantity, FoodInput.validQuantity(q),
      !name.trimmingCharacters(in: .whitespaces).isEmpty,
      !unit.trimmingCharacters(in: .whitespaces).isEmpty
    else { return false }
    return kind == "add"
      || (revision != nil && q <= (expected ?? 0) && (unit != "보유분" || expected == q))
  }
  mutating func select(_ item: FoodHome.Stock) {
    quantity = quantity.flatMap { Portion.convert($0, from: unit, to: item.unit) }
    lot = item.id
    revision = item.revision
    expected = item.quantity
    unit = item.unit
    name = item.name
    location = item.location ?? ""
  }
}

enum StockPlanner {
  static func make(_ request: StockReviewRequest, stock: [FoodHome.Stock]) -> [StockRow] {
    if let recipe = request.recipe {
      return recipe.available.map { line in
        let match = stock.filter { line.hasPrefix($0.name + " ") }.max {
          $0.name.count < $1.name.count
        }
        let portion = match.flatMap { Portion.parse(String(line.dropFirst($0.name.count))) }
        var row = StockRow(
          kind: "use", name: match?.name ?? line, unit: portion?.1 ?? "", location: "",
          quantity: portion?.0)
        if let match { row.select(match) }
        return row
      }
    }
    return request.suggestions.map { input in
      var row = StockRow(
        kind: input.kind, name: input.name, unit: input.unit, location: input.location,
        quantity: input.quantity, expiry_date: input.expiry_date)
      if input.kind == "add" { row.unit = IngredientUnit.review(input.name, input.unit) ?? "" }
      if input.kind == "use",
        let match = stock.first(where: { $0.name == input.name && $0.unit == input.unit })
          ?? stock.first(where: { $0.name == input.name })
      {
        row.select(match)
      }
      return row
    }
  }
}
