import AppIntents
import Foundation

struct ToriIntent: AppIntent {
  static var title: LocalizedStringResource = "토리에게 말하기"
  static var openAppWhenRun: Bool = true
  @MainActor func perform() async throws -> some IntentResult {
    UserDefaults.standard.set(true, forKey: "toriVoiceRequest")
    NotificationCenter.default.post(name: Notification.Name("toriVoiceRequest"), object: nil)
    return .result()
  }
}
