import Foundation

struct VoiceStock: Encodable, Equatable {
  var name = ""
  var quantity = "1"
  var unit = "개"
  var location = "냉장고"

  var valid: Bool {
    guard let value = Double(quantity), FoodInput.validQuantity(value) else { return false }
    return (1...60).contains(name.trimmingCharacters(in: .whitespacesAndNewlines).count)
      && (1...20).contains(unit.trimmingCharacters(in: .whitespacesAndNewlines).count)
  }

  struct Batch: Encodable {
    let request_id: UUID
    let items: [VoiceStock]
  }

  func encode(to encoder: Encoder) throws {
    guard valid, let amount = Double(quantity) else { throw APIError.invalid }
    var row = ReceiptLine()
    row.name = name.trimmingCharacters(in: .whitespacesAndNewlines)
    row.location = location
    row.updateEstimate()
    var c = encoder.container(keyedBy: Keys.self)
    try c.encode("add", forKey: .kind)
    try c.encode(row.name, forKey: .name)
    try c.encode(amount, forKey: .quantity)
    try c.encode(unit.trimmingCharacters(in: .whitespacesAndNewlines), forKey: .unit)
    try c.encode(location, forKey: .location)
    if row.expiry_type == "estimate" {
      try c.encode(row.expiry_date, forKey: .expiry_date)
      try c.encode(true, forKey: .estimated)
    }
  }
  private enum Keys: CodingKey { case kind, name, quantity, unit, location, expiry_date, estimated }

  // Only propose a write for one complete addition. Questions and usage stay in chat.
  static func parse(_ phrase: String) -> VoiceStock? {
    guard phrase.count <= 400 else { return nil }
    let numbers = [
      "반": "0.5", "한": "1", "하나": "1", "두": "2", "둘": "2", "세": "3", "셋": "3", "네": "4", "넷": "4",
      "다섯": "5", "여섯": "6", "일곱": "7", "여덟": "8", "아홉": "9", "열": "10",
    ]
    let pattern =
      #"^\s*(?:(냉장고|냉장실|냉동실|냉장노트|실온)(?:에다|에)?\s*)?(.+?)\s*([0-9]+(?:\.[0-9]+)?|한|하나|두|둘|세|셋|네|넷|다섯|여섯|일곱|여덟|아홉|열|반)\s*(팩|개|모|병|봉지|봉|통|판|알|장|캔|박스|상자|묶음|줄|마리|포기|단|키로|킬로그램|그램|밀리리터|리터|kg|g|ml|l)\s*(?:을|를)?\s*(?:(?:추가|등록|저장|기록)(?:\s*해)?|넣어|샀어|샀어요|사왔어)?\s*(?:줘|주세요|줘요)?[.!。]*\s*$"#
    guard let regex = try? NSRegularExpression(pattern: pattern, options: .caseInsensitive),
      let match = regex.firstMatch(in: phrase, range: NSRange(phrase.startIndex..., in: phrase))
    else { return nil }
    func part(_ index: Int) -> String {
      guard let range = Range(match.range(at: index), in: phrase) else { return "" }
      return String(phrase[range])
    }
    let name = part(2).trimmingCharacters(in: .whitespaces)
    guard !name.contains(where: { $0.isNumber || ",?+−-".contains($0) }),
      !["하고 ", "이랑 ", "랑 ", "추가하지", "빼줘", "말고 ", "그리고 "].contains(where: name.contains)
    else { return nil }
    let unit = part(4).lowercased()
    let units = ["키로": "kg", "킬로그램": "kg", "그램": "g", "밀리리터": "ml", "리터": "L", "l": "L"]
    guard let reviewed = IngredientUnit.review(name, units[unit] ?? unit) else { return nil }
    let result = VoiceStock(
      name: name, quantity: numbers[part(3)] ?? part(3), unit: reviewed,
      location: ["냉동실", "실온"].contains(part(1)) ? part(1) : "냉장고")
    return result.valid ? result : nil
  }
}
