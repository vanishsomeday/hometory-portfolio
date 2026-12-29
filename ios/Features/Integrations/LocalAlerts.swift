import SwiftUI
import UserNotifications

@MainActor final class LocalAlerts {
  static let shared = LocalAlerts()
  private let center = UNUserNotificationCenter.current()
  private var generation = UUID()
  private var defaults: UserDefaults { .standard }
  private func key(_ id: UUID) -> String { "stockAlert." + id.uuidString }
  func enabled(_ id: UUID) -> Bool { defaults.bool(forKey: key(id)) }
  func low(_ id: UUID) -> Bool { defaults.bool(forKey: "low." + id.uuidString) }
  func updateLow(_ item: FoodHome.Stock, enabled: Bool) async throws {
    if enabled {
      guard try await center.requestAuthorization(options: [.alert, .sound]) else {
        throw AlertError.denied
      }
    }
    defaults.set(enabled, forKey: "low." + item.id.uuidString)
    try await shortage(item)
  }
  private func shortage(_ item: FoodHome.Stock) async throws {
    let id = "low." + item.id.uuidString
    guard low(item.id), item.quantity <= 1 else {
      center.removePendingNotificationRequests(withIdentifiers: [id])
      defaults.removeObject(forKey: id + ".sent")
      return
    }
    guard !defaults.bool(forKey: id + ".sent") else { return }
    let content = UNMutableNotificationContent()
    content.title = "홈토리 · 재고 부족"
    content.body = item.name + " " + item.quantity.formatted() + item.displayUnit + " 남았어요."
    content.sound = .default
    try await center.add(UNNotificationRequest(identifier: id, content: content, trigger: nil))
    defaults.set(true, forKey: id + ".sent")
  }
  func clear() {
    generation = UUID()
    center.removeAllPendingNotificationRequests()
    center.removeAllDeliveredNotifications()
  }
  func update(_ item: FoodHome.Stock, enabled: Bool) async throws {
    if enabled {
      guard try await center.requestAuthorization(options: [.alert, .sound]) else {
        throw AlertError.denied
      }
    }
    defaults.set(enabled, forKey: key(item.id))
    try await schedule(item)
  }
  enum AlertError: LocalizedError {
    case denied
    var errorDescription: String? { "설정에서 홈토리 알림을 허용해 주세요." }
  }
  func reconcile(_ stock: [FoodHome.Stock]) async {
    generation = UUID()
    let ticket = generation
    let pending = await center.pendingNotificationRequests()
    guard ticket == generation else { return }
    let ids = Set(stock.map { key($0.id) })
    center.removePendingNotificationRequests(
      withIdentifiers: pending.map(\.identifier).filter {
        $0.hasPrefix("stockAlert.") && !ids.contains($0)
      })
    for item in stock {
      guard ticket == generation else { return }
      if low(item.id) { try? await shortage(item) }
      if enabled(item.id) { try? await schedule(item) }
    }
  }
  private func schedule(_ item: FoodHome.Stock) async throws {
    let id = key(item.id)
    guard enabled(item.id) else {
      center.removePendingNotificationRequests(withIdentifiers: [id])
      defaults.removeObject(forKey: id + ".last")
      return
    }
    let content = UNMutableNotificationContent()
    content.sound = .default
    content.title = "홈토리 · 냉장노트"
    let trigger: UNNotificationTrigger
    let ticket = generation
    var cal = Calendar(identifier: .gregorian)
    cal.timeZone = ReceiptLine.day.timeZone
    if let date = item.check_date.flatMap(ReceiptLine.day.date(from:)),
      let when = cal.date(byAdding: .hour, value: -15, to: date), when > Date()
    {
      var parts = cal.dateComponents([.year, .month, .day, .hour], from: when)
      parts.timeZone = cal.timeZone
      trigger = UNCalendarNotificationTrigger(dateMatching: parts, repeats: false)
      content.body = item.name + " · 내일 " + (item.dateHint ?? "보관 상태 확인")
    } else if (item.days_left ?? 3) <= 1 {
      trigger = UNTimeIntervalNotificationTrigger(timeInterval: 5, repeats: false)
      content.body = item.name + " · " + (item.dateHint ?? "기한 확인")
    } else {
      center.removePendingNotificationRequests(withIdentifiers: [id])
      return
    }
    let signature = content.body
    if (item.days_left ?? 3) > 1 || defaults.string(forKey: id + ".last") != signature {
      try await center.add(
        UNNotificationRequest(identifier: id, content: content, trigger: trigger))
      if ticket != generation {
        center.removePendingNotificationRequests(withIdentifiers: [id])
        return
      }
      if (item.days_left ?? 3) <= 1 { defaults.set(signature, forKey: id + ".last") }
    }
  }
}

struct StockAlerts: View {
  let items: [FoodHome.Stock]
  @State private var issue = ""
  @State private var enabled = Set<UUID>()
  @State private var low = Set<UUID>()
  var body: some View {
    Form {
      Section("소비기한 · 확인일 하루 전 오전 9시") {
        ForEach(items) { item in
          Toggle(
            item.name + " · " + (item.dateHint ?? "기한 미입력"),
            isOn: Binding(
              get: { enabled.contains(item.id) },
              set: { value in
                Task {
                  do {
                    try await LocalAlerts.shared.update(item, enabled: value)
                    if value { enabled.insert(item.id) } else { enabled.remove(item.id) }
                    issue = ""
                  } catch { issue = error.localizedDescription }
                }
              })
          ).disabled(item.check_date == nil)
        }
      }
      Section("재고가 1단위 이하일 때 · 앱에서 재고 갱신 시") {
        ForEach(items.filter { $0.unit != "보유분" }) { item in
          Toggle(
            item.name + " · " + item.quantity.formatted() + item.displayUnit,
            isOn: Binding(
              get: { low.contains(item.id) },
              set: { value in
                Task {
                  do {
                    try await LocalAlerts.shared.updateLow(item, enabled: value)
                    if value { low.insert(item.id) } else { low.remove(item.id) }
                    issue = ""
                  } catch { issue = error.localizedDescription }
                }
              }))
        }
      }
      if !issue.isEmpty { Text(issue) }
    }.navigationTitle("재료 알림").onAppear {
      low = Set(items.filter { LocalAlerts.shared.low($0.id) }.map(\.id))
      enabled = Set(items.filter { LocalAlerts.shared.enabled($0.id) }.map(\.id))
    }
  }
}
