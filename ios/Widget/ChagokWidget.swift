import SwiftUI
import WidgetKit

private struct ToriEntry: TimelineEntry { let date = Date() }
private struct ToriProvider: TimelineProvider {
  func placeholder(in context: Context) -> ToriEntry { ToriEntry() }
  func getSnapshot(in context: Context, completion: @escaping (ToriEntry) -> Void) {
    completion(ToriEntry())
  }
  func getTimeline(in context: Context, completion: @escaping (Timeline<ToriEntry>) -> Void) {
    completion(Timeline(entries: [ToriEntry()], policy: .never))
  }
}
@main struct ChagokWidget: Widget {
  var body: some WidgetConfiguration {
    StaticConfiguration(kind: "ChagokVoice", provider: ToriProvider()) { _ in
      Button(intent: ToriIntent()) {
        VStack(spacing: 10) {
          Image(systemName: "mic.circle.fill").font(.largeTitle).foregroundStyle(.orange)
          Text("토리에게 말하기").font(.headline)
          Text("차곡에서 음성 입력").font(.caption)
        }.frame(maxWidth: .infinity, maxHeight: .infinity)
      }.buttonStyle(.plain).containerBackground(for: .widget) {
        Color(red: 1, green: 0.97, blue: 0.94)
      }
    }.configurationDisplayName("차곡").description("토리와 음성 대화를 시작해요.").supportedFamilies([
      .systemSmall, .systemMedium,
    ])
  }
}
