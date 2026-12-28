import Foundation

enum Recurrence: String, Codable, CaseIterable {
  case once = "한 번"
  case weekly = "매주"
  case monthly = "매월"
  case afterWeek = "완료 7일 후"
  case afterMonth = "완료 한 달 후"
  func next(due: Date, completed: Date, anchor: Int?, calendar: Calendar = .current) -> Date? {
    switch self {
    case .once: return nil
    case .afterWeek: return calendar.date(byAdding: .day, value: 7, to: completed)
    case .afterMonth: return calendar.date(byAdding: .month, value: 1, to: completed)
    case .weekly:
      let days =
        calendar.dateComponents(
          [.day], from: calendar.startOfDay(for: due), to: calendar.startOfDay(for: completed)
        ).day ?? 0
      return calendar.date(byAdding: .day, value: max(1, days / 7 + 1) * 7, to: due)
    case .monthly:
      let day = anchor ?? calendar.component(.day, from: due)
      guard let start = calendar.dateInterval(of: .month, for: max(due, completed))?.start else {
        return nil
      }
      for delta in 0...1 {
        guard let month = calendar.date(byAdding: .month, value: delta, to: start),
          let range = calendar.range(of: .day, in: .month, for: month),
          let candidate = calendar.date(byAdding: .day, value: min(day, range.count) - 1, to: month)
        else { continue }
        if candidate > max(due, completed) { return candidate }
      }
      return nil
    }
  }
}
