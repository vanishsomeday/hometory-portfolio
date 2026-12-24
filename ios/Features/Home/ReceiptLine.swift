import Foundation

struct ReceiptLine: Codable, Identifiable {
  var id = UUID()
  var original: String?
  var name: String?
  var quantity: Double?
  var unit: String?
  var amount: Int?
  var food = true
  var stock = true
  var location = "냉장고"
  var storage_days: Int?
  var expiry_date: String?
  var expiry_type: String?
  var expiryTitle: String {
    switch expiry_type {
    case "estimate": return "추정 소비기한"
    case "label": return "소비기한"
    default: return "확인 권장일"
    }
  }
  enum CodingKeys: String, CodingKey {
    case original, name, quantity, unit, amount, food, stock, location, storage_days, expiry_date,
      expiry_type
  }
}
extension ReceiptLine {
  static let day: DateFormatter = {
    let f = DateFormatter()
    f.locale = Locale(identifier: "en_US_POSIX")
    f.timeZone = TimeZone(identifier: "Asia/Seoul")
    f.dateFormat = "yyyy-MM-dd"
    return f
  }()

  mutating func overrideDate(_ date: Date) {
    expiry_date = Self.day.string(from: date)
    expiry_type = "label"
  }
  mutating func resetEstimate() {
    expiry_type = nil
    updateEstimate()
  }
  mutating func updateEstimate(modelDays: Int? = nil, now: Date = Date()) {
    storage_days = nil
    guard expiry_type != "label" else { return }
    let foodName = (name ?? "").filter { !$0.isWhitespace }
    guard stock, !foodName.isEmpty else {
      expiry_date = nil
      expiry_type = nil
      return
    }
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = Self.day.timeZone
    let days = Self.interval(foodName, location: location, modelDays: modelDays)
    expiry_type = days > 0 ? "estimate" : "check"
    expiry_date = calendar.date(byAdding: .day, value: days, to: now).map(Self.day.string(from:))
  }

  // Conservative reminders only. A package date always takes precedence.
  static func interval(_ name: String, location: String, modelDays: Int?) -> Int {
    let suggested = max(0, min(365, modelDays ?? 0))
    if ["냉장", "냉장고", "냉장실"].contains(location.trimmingCharacters(in: .whitespacesAndNewlines)) {
      let cold = [
        "계란": 21, "생계란": 21, "달걀": 21, "생달걀": 21, "두부": 3, "생닭": 1, "생닭고기": 1, "다진소고기": 1,
        "다진쇠고기": 1, "다진돼지고기": 1, "닭가슴살": 1, "소고기": 3, "돼지고기": 3, "삶은계란": 7, "삶은달걀": 7,
      ]
      if let days = cold[name] { return modelDays == nil ? days : min(days, suggested) }
    }
    return suggested
  }
}
