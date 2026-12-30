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

struct SettingsButton: View {
  let action: () -> Void
  var body: some View {
    Button(action: action) {
      Image(systemName: "gearshape").font(.title2).frame(width: 44, height: 44)
    }.accessibilityLabel("설정")
  }
}

enum DrawerAction {
  case page(HousePage)
  case resume(UUID), shared(UUID)
  case newChat, help, settings, logout
}

struct HouseDrawer: View {
  @ObservedObject var model: ChatModel
  let name: String
  @GestureState private var drag: Drag?
  private struct Drag {
    let page: HousePage
    let dy: CGFloat
  }
  private func target(_ page: HousePage, _ dy: CGFloat) -> Int {
    let index = model.menuOrder.firstIndex(of: page) ?? 0
    return min(model.menuOrder.count - 1, max(0, index + Int((dy / 54).rounded())))
  }
  private func offset(_ page: HousePage) -> CGFloat {
    guard let drag, let from = model.menuOrder.firstIndex(of: drag.page),
      let index = model.menuOrder.firstIndex(of: page)
    else { return 0 }
    let to = target(drag.page, drag.dy)
    if page == drag.page {
      return min(CGFloat(model.menuOrder.count - 1 - from) * 54, max(-CGFloat(from) * 54, drag.dy))
    }
    if index > from && index <= to { return -54 }
    if index < from && index >= to { return 54 }
    return 0
  }
  private func reorder(_ page: HousePage) -> some Gesture {
    LongPressGesture(minimumDuration: 0.32).sequenced(
      before: DragGesture(minimumDistance: 0, coordinateSpace: .global)
    )
    .updating($drag) { value, state, _ in
      if case .second(true, let move) = value {
        state = Drag(page: page, dy: move?.translation.height ?? 0)
      }
    }.onEnded { value in
      guard case .second(true, let move?) = value,
        let from = model.menuOrder.firstIndex(of: page)
      else { return }
      let to = target(page, move.translation.height)
      var order = model.menuOrder
      order.remove(at: from)
      order.insert(page, at: to)
      model.saveMenu(order)
    }
  }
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
          .foregroundStyle(destructive ? Color.red : .black)
          .frame(width: 24)
        Text(title).foregroundStyle(destructive ? Color.red : Color.clickButton)
      }.frame(maxWidth: .infinity, minHeight: bottom ? 50 : 54, alignment: .leading)
        .contentShape(Rectangle())
    }.disabled(destructive && busy)
  }

  private func roomButton(_ room: ChatModel.Room) -> some View {
    Button { select(.shared(room.thread)) } label: {
      Text(room.title).font(.subheadline).lineLimit(1)
        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
        .contentShape(Rectangle())
    }.disabled(busy || model.pending != nil)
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
            Button {
              select(.newChat)
            } label: {
              Label("새 채팅", systemImage: "square.and.pencil").font(.headline)
                .frame(maxWidth: .infinity, minHeight: 48)
                .background(Color.softApricot, in: RoundedRectangle(cornerRadius: 12))
            }.disabled(busy || model.pending != nil).padding(.bottom, 6)
            ForEach(model.menuOrder) { tab in
              HStack(spacing: 0) {
                row(tab.menuTitle, tab.menuIcon, tab == .wallet ? 24.5 : 18, .page(tab))
                Image(systemName: "line.3.horizontal").font(.caption).foregroundStyle(.secondary)
                  .frame(width: 44, height: 54).contentShape(Rectangle())
                  .gesture(reorder(tab))
                  .accessibilityLabel(tab.menuTitle + " 순서 변경")
              }
                .frame(height: 54)
                .background(
                  drag?.page == tab ? Color.softApricot : .clear,
                  in: RoundedRectangle(cornerRadius: 9)
                )
                .offset(y: offset(tab)).zIndex(drag?.page == tab ? 1 : 0)
                .animation(.easeOut(duration: 0.15), value: drag?.page == tab ? 0 : offset(tab))
            }
            if let error = model.historyError {
              Text(error).font(.caption)
              Button("다시 불러오기") { Task { await model.refreshRooms() } }
            }
            if !model.rooms.isEmpty {
              Text("최근 대화").font(.caption).foregroundStyle(.secondary).padding(.top, 18)
              ForEach(model.rooms.prefix(5)) { room in
                roomButton(room)
              }
              if model.rooms.count > 5 {
                DisclosureGroup("이전 대화") {
                  ForEach(model.rooms.dropFirst(5)) { room in roomButton(room) }
                }
              }
            }
            let local = model.recentChats.filter { turn in
              !model.rooms.contains { $0.thread == turn.threadID }
            }
            if !local.isEmpty {
              DisclosureGroup("이 기기 기록") {
                ForEach(local) { first in
                  if let thread = first.threadID {
                    Button { select(.resume(thread)) } label: {
                      Text(first.question).font(.subheadline).lineLimit(1)
                        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                        .contentShape(Rectangle())
                    }.disabled(busy || model.pending != nil)
                  }
                }
              }
            }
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
      .task { await model.refreshRooms() }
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

extension HousePage {
  static let defaultMenu: [HousePage] = [.home, .stock, .wallet, .calendar, .log]
  var menuTitle: String { self == .home ? "홈화면" : rawValue }
  var menuIcon: String { self == .home ? "MenuHome" : self == .calendar ? "MenuCalendar" : icon }
}

struct MenuEditor: View {
  @ObservedObject var model: ChatModel
  @State private var order: [HousePage] = []
  @Environment(\.dismiss) private var dismiss
  var body: some View {
    List {
      ForEach(order) { page in
        Label {
          Text(page.menuTitle)
        } icon: {
          Image(page.menuIcon).resizable().scaledToFit().frame(width: 22, height: 22)
        }
      }.onMove { source, target in order.move(fromOffsets: source, toOffset: target) }
      Button("기본 순서로 되돌리기") { order = HousePage.defaultMenu }
      Button("순서 저장") {
        model.saveMenu(order)
        dismiss()
      }.bold()
    }.environment(\.editMode, .constant(.active))
      .navigationTitle("메뉴 순서 변경").onAppear { order = model.menuOrder }
  }
}
