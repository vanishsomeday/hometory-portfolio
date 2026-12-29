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
private struct VoiceWidget: View {
  @Environment(\.widgetFamily) private var family
  @Environment(\.widgetRenderingMode) private var mode
  @Environment(\.colorScheme) private var scheme

  var body: some View {
    Button(intent: ToriIntent()) {
      VoiceLabel(compact: family == .systemSmall, fullColor: mode == .fullColor)
    }.buttonStyle(.plain)
      .accessibilityLabel("토리에게 말하기")
      .accessibilityHint("홈토리를 열어 음성 입력을 시작합니다")
      .containerBackground(for: .widget) { VoiceLabel.background(scheme) }
  }
}

@main struct ChagokWidget: Widget {
  var body: some WidgetConfiguration {
    StaticConfiguration(kind: "ChagokVoice", provider: ToriProvider()) { _ in
      VoiceWidget()
    }.configurationDisplayName("홈토리").description("토리와 음성 대화를 시작해요.").supportedFamilies([
      .systemSmall, .systemMedium,
    ])
  }
}
