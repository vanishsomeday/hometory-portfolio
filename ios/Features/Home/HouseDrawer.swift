import SwiftUI

struct MenuButton: View {
  let action: () -> Void
  var body: some View {
    Button(action: action) {
      Image("MenuBars").resizable().frame(width: 33, height: 33)
        .frame(width: 44, height: 44).contentShape(Rectangle())
    }.accessibilityLabel("메뉴 열기")
  }
}

enum DrawerAction {
  case page(HousePage)
  case help, settings, logout
}

struct HouseDrawer: View {
  let name: String
  let busy: Bool
  let close: () -> Void
  let select: (DrawerAction) -> Void
  @Environment(\.dynamicTypeSize) private var type
  private func row(
    _ title: String, _ icon: String, _ size: CGFloat, _ action: DrawerAction,
    bottom: Bool = false, destructive: Bool = false
  ) -> some View {
    Button {
      select(action)
    } label: {
      HStack(spacing: 9) {
        Image(icon).resizable().scaledToFit().frame(width: size, height: size)
          .foregroundStyle(destructive ? Color.apricot : .black)
          .frame(width: 24)
        Text(title).foregroundStyle(destructive ? Color.apricot : Color.clickButton)
      }.frame(maxWidth: .infinity, minHeight: bottom ? 50 : 54, alignment: .leading)
        .contentShape(Rectangle())
    }.disabled(destructive && busy)
  }

  var body: some View {
    GeometryReader { area in
      ScrollView {
        VStack(alignment: .leading, spacing: 0) {
          Button(action: close) {
            Text("×").font(.system(size: 25)).foregroundStyle(Color.clickButton)
              .frame(width: 44, height: 44).contentShape(Rectangle())
          }.accessibilityLabel("메뉴 닫기").frame(maxWidth: .infinity, alignment: .trailing)
            .padding(.trailing, 5).padding(.top, 12)
          HStack(spacing: 9) {
            Image("HouseMark").resizable().scaledToFill().scaleEffect(1.57).offset(x: 0, y: 4)
              .frame(width: 48, height: 48).clipped().frame(width: 58, height: 58)
              .background {
                Image("MenuBadge").resizable().frame(width: 88, height: 88).offset(y: 2)
              }
            Text(name.isEmpty ? "초보 홈토리" : name).bold().lineLimit(2)
          }.padding(.leading, 25).padding(.trailing, 12)
          Divider().padding(.leading, 25).padding(.trailing, 19).padding(.top, 13).padding(
            .bottom, 10)
          Group {
            row("홈화면", "MenuHome", 16, .page(.home))
            row("토리로그", "DiaryChat", 19, .page(.log))
            row("냉장노트", "DiaryFridge", 19, .page(.stock))
            row("살림지갑", "DiaryAcorn", 24.5, .page(.wallet))
            row("식재료 캘린더", "MenuCalendar", 17, .page(.calendar))
            Spacer(minLength: 24)
            row("고객센터", "MenuInfo", 18, .help, bottom: true)
            row("설정", "MenuSettings", 20, .settings, bottom: true)
            row("로그아웃", "MenuLogout", 18, .logout, bottom: true, destructive: true)
          }.padding(.horizontal, 21)
        }.padding(.bottom, 17).frame(minHeight: area.size.height)
      }.scrollBounceBehavior(.basedOnSize)
    }.font(.subheadline.weight(.semibold)).buttonStyle(.plain)
      .frame(width: type.isAccessibilitySize ? 300 : 226)
      .background(.white, in: UnevenRoundedRectangle(topLeadingRadius: 9, bottomLeadingRadius: 9))
      .compositingGroup().shadow(color: Color(white: 87 / 255).opacity(0.25), radius: 5)
      .accessibilityAction(.escape, close)
  }
}

struct HouseHelp: View {
  @Environment(\.dismiss) private var dismiss
  var body: some View {
    NavigationStack {
      List {
        Section("자주 묻는 질문") {
          DisclosureGroup("음성으로 재료를 추가하려면요?") {
            Text(
              "냉장노트에서 ‘음성으로 추가’를 누르고 ‘우유 한 팩 추가해 줘’처럼 말하세요. 녹음을 멈추고 품목과 수량을 확인한 뒤 ‘기록 추가’를 누르세요.")
          }
          DisclosureGroup("마이크가 작동하지 않아요") {
            Text("iPhone 설정에서 홈토리의 마이크와 음성 인식 권한을 확인해 주세요.")
            if let url = URL(string: UIApplication.openSettingsURLString) {
              Link("홈토리 권한 설정 열기", destination: url)
            }
          }
          DisclosureGroup("토리로그를 지우면 재고도 사라지나요?") {
            Text("대화 기록만 삭제돼요. 재료는 냉장노트에서 수량을 변경할 수 있어요.")
          }
          DisclosureGroup("로그인이나 연결이 안 돼요") {
            Text("설정에서 서버 연결 상태를 확인해 주세요. 계정 문제가 계속되면 계정을 발급한 팀 관리자에게 문의해 주세요.")
          }
        }
      }.navigationTitle("고객센터").navigationBarTitleDisplayMode(.inline)
        .toolbar { Button("닫기") { dismiss() } }
    }
  }
}
