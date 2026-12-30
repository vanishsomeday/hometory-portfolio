import SwiftUI

extension View {
  func raised(_ radius: CGFloat = 12) -> some View {
    background(.white, in: RoundedRectangle(cornerRadius: radius)).shadow(
      color: Color.apricot.opacity(0.26), radius: 7, y: 2)
  }
  func houseAction(primary: Bool = true) -> some View {
    font(.subheadline.bold()).frame(maxWidth: .infinity, minHeight: 51)
      .foregroundStyle(primary ? Color.primary : Color.noteInk)
      .background(
        primary ? Color.apricot : Color(white: 0.95), in: RoundedRectangle(cornerRadius: 9))
  }
}

enum HousePage: String, CaseIterable, Identifiable {
  case home = "홈토리"
  case log = "토리로그"
  case stock = "냉장노트"
  case wallet = "살림지갑"
  case calendar = "캘린더"
  var id: Self { self }
  var icon: String {
    switch self {
    case .home: "HouseMark"
    case .log: "DiaryChat"
    case .stock: "DiaryFridge"
    case .wallet: "DiaryAcorn"
    case .calendar: "DiaryCalendar"
    }
  }
}

struct HouseTabs: View {
  @Binding var page: HousePage
  let newChat: () -> Void
  var body: some View {
    HStack(spacing: 0) {
      ForEach([HousePage.log, .stock, .home, .wallet, .calendar]) { tab in
        Button {
          if tab == .log { newChat() } else { page = tab }
        } label: {
          VStack(spacing: 6) {
            if tab == .home {
              Image(systemName: tab == page ? "house.fill" : "house").font(.system(size: 20)).frame(
                width: 21, height: 21)
            } else {
              Image(
                tab == page && tab == .log
                  ? "ActiveChat" : tab == page && tab == .stock ? "ActiveFridge" : tab.icon
              )
              .resizable().scaledToFit().frame(width: 21, height: 21)
            }
            Text(tab == .home ? "홈" : tab == .log ? "새 채팅" : tab.rawValue).font(
              .system(size: 13, weight: .medium)
            )
            .lineLimit(1)
            .minimumScaleFactor(0.8)
          }.frame(maxWidth: .infinity, minHeight: 60).contentShape(Rectangle())
        }.foregroundStyle(tab == page ? Color.apricot : Color.primary).accessibilityAddTraits(
          tab == page ? .isSelected : [])
      }
    }.padding(.horizontal, 6).padding(.top, 9)
      .background {
        UnevenRoundedRectangle(topLeadingRadius: 30, topTrailingRadius: 30).fill(.white)
          .ignoresSafeArea(edges: .bottom).shadow(color: .apricot.opacity(0.17), radius: 10, y: -4)
      }
  }
}

struct ToriPortrait: View {
  var done = false
  var body: some View {
    let size: CGFloat = done ? 134 : 172
    Circle().fill(Color.apricot).frame(width: size, height: size).overlay {
      Image(done ? "ToriDone" : "Tori").resizable().scaledToFit().frame(
        width: done ? 160 : 200, height: done ? 160 : 200
      ).offset(x: done ? -3 : -2, y: done ? 7 : 13)
    }.clipShape(Circle()).shadow(color: .apricot.opacity(0.46), radius: 5).accessibilityHidden(true)
  }
}

struct Tutorial: View {
  let ask: (String, Bool) -> Void
  let settings: () -> Void
  let done: () -> Void
  var body: some View {
    VStack(alignment: .leading, spacing: 14) {
      HStack(alignment: .top) {
        Text("홈토리와 함께\n첫 살림 시작해볼까요?").font(.system(size: 26, weight: .bold))
        Spacer()
        SettingsButton(action: settings).foregroundStyle(Color.apricot)
      }
      Button("홈으로 이동", action: done).font(.subheadline.bold()).frame(minHeight: 44)
      Spacer(minLength: 10)
      VStack(spacing: 12) {
        ToriPortrait()
        Text("안녕하세요! 저는 토리예요.").font(.system(size: 22, weight: .bold))
        Text("무엇이든 편하게 물어보세요. 제가 도와드릴게요!").font(.system(size: 16, weight: .medium))
          .minimumScaleFactor(0.8).multilineTextAlignment(.center)
      }.frame(maxWidth: .infinity)
      Spacer(minLength: 16)
      Text("음식 취향과 집에 있는 가전을 알려주면 계정에 기억해요. 다음 대화에서 AI가 참고하며, ‘기억 보여줘’로 확인할 수 있어요.")
        .font(.footnote).foregroundStyle(Color.noteInk)
        .fixedSize(horizontal: false, vertical: true)
      HStack {
        Button {
          ask("", false)
        } label: {
          Text("토리에게 이야기해 보세요").font(.body).foregroundStyle(Color.noteInk).frame(
            maxWidth: .infinity, minHeight: 50, alignment: .leading
          ).contentShape(Rectangle())
        }
        Button {
          ask("", true)
        } label: {
          Image("DiaryMic").renderingMode(.template).resizable().scaledToFit().frame(height: 24)
            .foregroundStyle(
              Color.apricot
            ).frame(width: 48, height: 48)
        }.accessibilityLabel("음성 입력")
      }.padding(.leading, 16).padding(.trailing, 6).raised(25)
    }.padding(.horizontal, 20).padding(.vertical, 12)
  }
}

extension Color {
  static let inkOrange = Color(red: 0.66, green: 0.26, blue: 0.06)
  static let noteInk = Color(white: 0.34)
}

struct IngredientArt: View {
  let name: String
  var size: CGFloat = 44
  private static let assets = [
    "밤": "FoodChestnut", "석류": "FoodPomegranate", "동치미": "FoodDongchimi", "모과": "FoodQuince",
    "도토리": "FoodAcorn", "브로콜리": "FoodBroccoli", "생강": "FoodGinger", "귤": "FoodMandarin",
    "팥": "FoodRedBean", "참다래": "FoodKiwi", "시금치": "FoodSpinach", "동부": "FoodCowpea",
    "쇠고기": "FoodBeef", "고구마": "FoodSweetPotato", "즉석밥": "FoodRice", "간장": "FoodSoy",
    "계란": "FoodEgg", "두부": "FoodTofu", "달걀": "FoodEgg", "소고기": "FoodBeef", "키위": "FoodKiwi",
  ]
  var body: some View {
    Group {
      if let asset = Self.assets[name] {
        Image(asset).resizable().scaledToFit()
      } else {
        Image(systemName: "leaf.fill").resizable().scaledToFit().padding(7).foregroundStyle(
          Color.pineInk)
      }
    }.frame(width: size, height: size).accessibilityHidden(true)
  }
}
