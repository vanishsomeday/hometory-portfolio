import Foundation

enum Portion {
  static func parse(_ text: String) -> (Double, String)? {
    let input = text.trimmingCharacters(in: .whitespaces)
    let whole = input.prefix { $0.isNumber && $0 != "½" }
    let rest = input.dropFirst(whole.count).trimmingCharacters(in: .whitespaces)
    if rest.hasPrefix("½") || rest.hasPrefix("반") {
      let unit = rest.dropFirst().trimmingCharacters(in: .whitespaces)
      guard !unit.isEmpty, let amount = Double(whole.isEmpty ? "0" : String(whole)), amount.isFinite
      else { return nil }
      return (amount + 0.5, unit)
    }
    let raw = input
    let prefix = raw.prefix { $0.isNumber || "./".contains($0) }
    let parts = prefix.split(separator: "/", omittingEmptySubsequences: false)
    guard let first = parts.first.flatMap({ Double($0) }), parts.count <= 2 else { return nil }
    let amount = first / (parts.count == 2 ? Double(parts[1]) ?? 0 : 1)
    let unit = String(raw.dropFirst(prefix.count)).trimmingCharacters(in: .whitespaces)
    guard amount.isFinite, amount > 0, !unit.isEmpty else { return nil }
    return (amount, unit)
  }
  static func convert(_ value: Double, from: String, to: String) -> Double? {
    let a = from.lowercased()
    let b = to.lowercased()
    if a == b { return value }
    switch (a, b) {
    case ("kg", "g"), ("l", "ml"): return value * 1000
    case ("g", "kg"), ("ml", "l"): return value / 1000
    default: return nil
    }
  }
}
