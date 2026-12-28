import SwiftUI

extension Color {
  static let paper = Color(red: 1, green: 249 / 255, blue: 246 / 255)
  static let apricot = Color(red: 251 / 255, green: 148 / 255, blue: 80 / 255)
  static let sky = Color(red: 115 / 255, green: 184 / 255, blue: 1)
}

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
  case home = "차곡"
  case log = "토리로그"
  case stock = "냉장노트"
  case wallet = "살림지갑"
  case calendar = "생활달력"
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
  var body: some View {
    HStack(spacing: 0) {
      ForEach([HousePage.log, .stock, .home, .wallet, .calendar]) { tab in
        Button {
          page = tab
        } label: {
          VStack(spacing: 6) {
            Image(
              tab == page && tab == .log
                ? "ActiveChat" : tab == page && tab == .stock ? "ActiveFridge" : tab.icon
            )
            .resizable().scaledToFit().frame(width: 21, height: 21)
            Text(tab == .home ? "홈" : tab.rawValue).font(.system(size: 13, weight: .medium))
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

struct AskBanner: View {
  let ingredient: String?
  var body: some View {
    HStack {
      VStack(alignment: .leading, spacing: 8) {
        Text("오늘 토리에게 물어볼까요?").font(.subheadline.bold()).foregroundStyle(Color.inkOrange)
        Text(ingredient.map { "“\($0)로 뭐 해 먹을까?”" } ?? "“오늘 뭐 먹지?”").font(
          .system(size: 20, weight: .bold)
        ).lineLimit(2).minimumScaleFactor(0.75)
        Text(ingredient == nil ? "식재료를 등록하거나 질문해 보세요." : "냉장고 재료와 취향을 반영해요.").font(
          .system(size: 13)
        ).foregroundStyle(.secondary).lineLimit(2)
      }.padding(.leading, 17).padding(.trailing, 120)
      Spacer(minLength: 0)
    }.frame(maxWidth: .infinity, minHeight: 115, alignment: .leading).raised()
      .overlay(alignment: .bottomTrailing) {
        Image("Tori").resizable().scaledToFit().frame(width: 190, height: 190).offset(x: 24, y: 24)
          .frame(width: 150, height: 145, alignment: .bottomTrailing).clipShape(
            UnevenRoundedRectangle(bottomTrailingRadius: 20)
          ).allowsHitTesting(false)
      }
  }
}

struct Tutorial: View {
  let ask: (String, Bool) -> Void
  let done: () -> Void
  var body: some View {
    VStack(alignment: .leading, spacing: 14) {
      HStack(alignment: .top) {
        Text("차곡과 함께\n첫 살림 시작해볼까요?").font(.system(size: 26, weight: .bold))
        Spacer()
        Button(action: done) {
          Image(systemName: "line.3.horizontal").font(.title2).foregroundStyle(Color.inkOrange)
            .frame(width: 44, height: 44)
        }.accessibilityLabel("메뉴 열기")
      }
      Spacer(minLength: 10)
      VStack(spacing: 12) {
        ToriPortrait()
        Text("안녕하세요! 저는 토리예요.").font(.system(size: 22, weight: .bold))
        Text("무엇이든 편하게 물어보세요. 제가 도와드릴게요!").font(.system(size: 16, weight: .medium))
          .minimumScaleFactor(0.8).multilineTextAlignment(.center)
      }.frame(maxWidth: .infinity)
      Spacer(minLength: 16)
      VStack(spacing: 10) {
        ForEach(
          [["오늘 뭐 먹지?", "월세 납부일 잊지 않게 알려줘!"], ["자취 초보가 꼭 알아야 할 게 뭐야?", "냉장고 털이"]], id: \.self
        ) { row in
          HStack(spacing: 8) {
            ForEach(row, id: \.self) { item in
              Button {
                ask(item, false)
              } label: {
                HStack(spacing: 6) {
                  Text(item).font(.footnote.weight(.medium)).multilineTextAlignment(.center)
                  Image("IntroArrow").resizable().scaledToFit().frame(width: 11, height: 11)
                }
                .padding(.horizontal, 10).frame(maxWidth: .infinity, minHeight: 40).background(
                  .white, in: Capsule())
              }.foregroundStyle(Color.noteInk).frame(maxWidth: item.count < 10 ? 120 : .infinity)
            }
          }
        }
      }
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
