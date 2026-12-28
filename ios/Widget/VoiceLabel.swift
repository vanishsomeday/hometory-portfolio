import SwiftUI

struct VoiceLabel: View {
  let compact: Bool
  let fullColor: Bool
  @Environment(\.colorScheme) private var scheme

  static func background(_ scheme: ColorScheme) -> Color {
    scheme == .dark ? .chagokBlack : .paper
  }
  private var ink: Color {
    guard fullColor else { return .primary }
    return scheme == .dark ? .chagokWhite : .chagokBlack
  }

  private var microphone: some View {
    Image(systemName: "mic.fill")
      .font(.system(size: compact ? 25 : 32, weight: .semibold))
      .foregroundStyle(fullColor ? Color.chagokBlack : Color.primary)
      .frame(width: compact ? 46 : 60, height: compact ? 46 : 60)
      .background {
        if fullColor {
          Circle().fill(Color.apricot)
        } else {
          Circle().strokeBorder(.primary, lineWidth: 2)
        }
      }
      .accessibilityHidden(true)
  }

  var body: some View {
    Group {
      if compact {
        VStack(spacing: 7) {
          microphone
          Text("토리에게\n말하기")
            .font(.title3.bold()).multilineTextAlignment(.center)
            .lineLimit(2).minimumScaleFactor(0.75)
        }
      } else {
        HStack(spacing: 15) {
          microphone
          VStack(alignment: .leading, spacing: 7) {
            Text("토리에게 말하기").font(.title3.bold()).lineLimit(1).minimumScaleFactor(0.75)
            ViewThatFits(in: .horizontal) {
              Text("“우유 한 팩 추가해 줘”").fixedSize()
              Text("음성 입력").fixedSize()
            }.font(.body.weight(.medium))
              .foregroundStyle(
                fullColor ? (scheme == .dark ? Color.softApricot : Color.clickButton) : .primary)
          }
        }
      }
    }
    .foregroundStyle(ink)
    .dynamicTypeSize(...DynamicTypeSize.xxLarge)
    .frame(maxWidth: .infinity, maxHeight: .infinity)
    .contentShape(Rectangle())
  }
}
