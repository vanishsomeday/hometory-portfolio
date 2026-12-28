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

// Also handles pending scans and journal suggestions created by older servers.
enum IngredientUnit {
  static func review(_ name: String?, _ unit: String?) -> String? {
    let clean = (name ?? "").filter { !$0.isWhitespace }
    let current = unit?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    guard current.isEmpty || current == "모" else { return current }
    if clean != "순두부" && (clean.hasSuffix("두부") || ["도토리묵", "청포묵", "메밀묵", "묵"].contains(clean)) {
      return "모"
    }
    switch clean {
    case "우유", "흰우유", "저지방우유", "멸균우유", "두유", "순두부", "생크림", "주스", "딸기", "블루베리": return "팩"
    case "계란", "달걀", "생계란", "생달걀", "유정란", "양파", "감자", "고구마", "당근", "오이", "애호박", "단호박", "호박", "무",
      "토마토", "파프리카", "피망", "가지", "사과", "배", "귤", "오렌지", "키위", "레몬", "복숭아", "아보카도", "즉석밥", "햇반":
      return "개"
    case "대파", "쪽파", "부추", "시금치", "미나리", "열무": return "단"
    case "깻잎": return "묶음"
    case "배추", "알배추": return "포기"
    case "양배추", "양상추", "수박", "멜론", "마늘": return "통"
    case "라면", "소면", "국수", "콩나물", "숙주", "팽이버섯", "새송이버섯", "식빵", "만두", "냉동만두", "설탕", "밀가루": return "봉"
    case "간장", "진간장", "국간장", "식초", "참기름", "들기름", "올리브유", "식용유", "생수": return "병"
    case "참치캔", "옥수수캔": return "캔"
    case "고등어", "생닭", "닭", "새우": return "마리"
    case "바나나", "포도": return "송이"
    default: return nil
    }
  }

  static func display(_ name: String, _ unit: String, hint: String? = nil) -> String {
    guard unit == "모" else { return unit }
    let suggested = hint ?? review(name, unit) ?? ""
    if suggested == unit { return unit }
    return suggested.isEmpty ? " (단위 미확인)" : suggested + " (추정)"
  }
}
