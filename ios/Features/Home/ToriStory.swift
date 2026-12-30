import SwiftUI

struct ToriStoryTrigger: ViewModifier {
  @State private var taps = 0
  @State private var presented = false
  private let clock = ContinuousClock()
  @State private var previous: ContinuousClock.Instant?

  func body(content: Content) -> some View {
    Button {
      let now = clock.now
      taps = previous.map { now - $0 <= .seconds(1) } == true ? taps + 1 : 1
      previous = now
      if taps == 5 {
        taps = 0
        presented = true
      }
    } label: {
      content.contentShape(Rectangle())
    }
    .buttonStyle(.plain)
    .accessibilityLabel("홈토리")
    .accessibilityHint("다섯 번 누르면 토리의 이야기를 들을 수 있어요.")
    .sheet(isPresented: $presented) { ToriStory() }
  }
}

private struct ToriStory: View {
  @Environment(\.dismiss) private var dismiss
  @State private var team = false

  private func credit(_ name: String, _ role: String) -> some View {
    VStack(alignment: .leading, spacing: 4) {
      Text(name).bold()
      Text(role).foregroundStyle(.secondary)
    }.frame(maxWidth: .infinity, alignment: .leading)
  }

  var body: some View {
    ScrollView {
      VStack(spacing: 20) {
        ToriPortrait(done: team)
        if team {
          Text("나를 만든 친구들이야!").font(.title2.bold()).accessibilityAddTraits(.isHeader)
          credit("App Developer", "웹·iPhone 앱과 AI 대화 서버 개발")
          credit("Ingredient Editor", "식재료별 수량 단위 추가")
          credit("Guide Editor", "조리 전 손 씻기 안내 문구 보완")
        } else {
          Text("안녕! 나는 홈토리야.").font(.title2.bold()).accessibilityAddTraits(.isHeader)
          Text("냉장고에 달걀 두 알만 남은 날에도 같이 저녁 메뉴를 고민해 줄게.\n\n사실 난 도토리보다 영수증 모으는 걸 더 좋아해. 그래야 이번 달에 얼마 썼는지 알려 줄 수 있거든!")
            .multilineTextAlignment(.center).lineSpacing(4)
        }
      }.padding(24).frame(maxWidth: .infinity)
    }
    .safeAreaInset(edge: .bottom) {
      HStack {
        if team {
          Button { team = false } label: { Text("이전").houseAction(primary: false) }
        }
        Button {
          if team { dismiss() } else { team = true }
        } label: { Text(team ? "닫기" : "친구들 만나기").houseAction() }
      }.buttonStyle(.plain).padding().background(Color.paper)
    }
    .background(Color.paper)
    .presentationDragIndicator(.visible)
  }
}
