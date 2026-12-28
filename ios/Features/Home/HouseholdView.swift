import SwiftUI

struct HouseholdView: View {
  @ObservedObject var model: ChatModel
  @Binding var settings: Bool
  let logout: () -> Void
  private var introduced: Bool {
    get { model.introComplete }
    nonmutating set { model.setIntroComplete(newValue) }
  }
  @State private var page = HousePage.home
  @State private var snapshot: FoodHome?
  @State private var issue = ""
  @State private var panel: FoodPanel?
  @State private var purchases: StockGroup?
  @State private var lot: FoodHome.Stock?
  @State private var reminder: ChatModel.Reminder?
  @State private var draft = ""
  @State private var voice = false
  @State private var chat = false
  @State private var menu = false
  @State private var afterChat: DrawerAction?
  @State private var help = false
  @State private var voiceEntry = false
  @State private var openAfterVoice = false
  @State private var discardInput = false
  @State private var destination = HousePage.home
  @State private var notices = false
  @Environment(\.dynamicTypeSize) private var type
  @State private var filter = "전체"
  @State private var detail: ChatModel.Turn?
  @State private var adding = false
  @State private var receiptBusy = false
  @State private var typing = false
  @State private var loading = false
  @Environment(\.scenePhase) private var phase

  @State private var photos: [String: IngredientPhoto] = [:]
  private var photoNames: [String] {
    Set((snapshot?.stock ?? []).map(\.name)).filter { IngredientPhoto.bundled[$0] == nil }.sorted()
  }
  private func loadPhotos() async {
    let names = photoNames
    photos = photos.filter { names.contains($0.key) }
    let missing = names.filter { photos[$0] == nil }
    for start in stride(from: 0, to: missing.count, by: 50) {
      guard !Task.isCancelled else { return }
      let batch = Array(missing.dropFirst(start).prefix(50))
      do {
        let body = try JSONEncoder().encode(["names": batch])
        let result: [String: IngredientPhoto] = try await model.food("food/photos", body)
        guard !Task.isCancelled else { return }
        photos.merge(result) { _, new in new }
      } catch { continue }
    }
  }

  private var remaining: Int? {
    guard let home = snapshot, let weekly = home.preferences.weekly else { return nil }
    return weekly - home.spent
  }
  private func consumeVoiceRequest() {
    guard UserDefaults.standard.bool(forKey: "toriVoiceRequest"), !receiptBusy else { return }
    UserDefaults.standard.removeObject(forKey: "toriVoiceRequest")
    if !chat {
      open("", true)
    } else {
      NotificationCenter.default.post(name: Notification.Name("resumeToriVoice"), object: nil)
    }
  }
  private func open(_ text: String = "", _ mic: Bool = false, keyboard: Bool = false) {
    typing = keyboard
    introduced = true
    draft = text
    voice = mic
    chat = true
  }
  private func reload() async {
    guard !loading else { return }
    loading = true
    defer { loading = false }
    do {
      snapshot = try await model.stockSnapshot()
      if model.signedIn { await LocalAlerts.shared.reconcile(snapshot?.stock ?? []) }
      issue = ""
    } catch { issue = error.localizedDescription }
  }
  var body: some View {
    Group {
      if !introduced {
        ViewThatFits(in: .vertical) {
          intro
          ScrollView { intro }
        }
      } else {
        NavigationStack {
          VStack(spacing: 0) {
            if page == .home {
              Color.apricot.frame(height: 1).background(Color.apricot.ignoresSafeArea(edges: .top))
            } else if adding && page == .stock {
              Button {
                adding = false
                Task { await reload() }
              } label: {
                HStack(spacing: 5) {
                  Image("EntryHeader").resizable().frame(width: 27, height: 27)
                  Text("냉장노트").font(.system(size: 26, weight: .heavy, design: .rounded))
                }.frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 20).frame(
                  height: 44)
              }.accessibilityHint("냉장노트 목록으로 돌아갑니다").disabled(receiptBusy)
            } else {
              header.disabled(receiptBusy)
            }
            if adding && page == .stock, let home = snapshot {
              ReceiptView(model: model, home: home, pending: home.pending, busyState: $receiptBusy)
              {
                adding = false
                await reload()
              }
            } else {
              ScrollView {
                VStack(alignment: .leading, spacing: page == .stock ? 13 : 20) {
                  if !issue.isEmpty && page != .home {
                    Button(issue + " · 다시 시도") { Task { await reload() } }.font(.footnote)
                      .foregroundStyle(.red)
                  }
                  switch page {
                  case .home:
                    dashboard
                    if !issue.isEmpty {
                      Button(issue + " · 다시 시도") { Task { await reload() } }.foregroundStyle(.red)
                        .padding(.horizontal, 20)
                    }
                  case .log: ToriHistory(model: model, detail: $detail, filter: $filter) { open() }
                  case .stock: inventory
                  case .wallet: wallet
                  case .calendar: calendar
                  }
                }.frame(maxWidth: .infinity, alignment: .leading).padding(
                  .horizontal, page == .home ? 0 : 20
                ).padding(
                  .top, page == .home ? 0 : 14
                ).padding(.bottom, 24)
              }.scrollDismissesKeyboard(.interactively).refreshable { await reload() }.id(page)
              if page == .log {
                Button {
                  voiceEntry = true
                } label: {
                  VStack(spacing: 6) {
                    Image("Tori").resizable().scaledToFill().frame(width: 56, height: 56)
                      .background(Color.apricot).clipShape(Circle())
                    Text("토리와 더 이야기하기").font(.footnote.bold())
                  }.padding(.bottom, 16)
                }.disabled(model.busy || model.pending != nil)
              }
            }
            if !adding { HouseTabs(page: $page) }
          }.background(Color.paper.ignoresSafeArea()).toolbar(.hidden, for: .navigationBar)
        }
      }
    }.buttonStyle(.plain)
      .accessibilityHidden(menu && !chat)
      .overlay(alignment: .trailing) { if menu && !chat { drawer } }
      .sheet(isPresented: $help) { HouseHelp() }
      .sheet(
        isPresented: $voiceEntry,
        onDismiss: {
          if openAfterVoice {
            openAfterVoice = false
            open()
          }
        }
      ) {
        VoiceEntry(model: model, inventoryOnly: page == .stock) { words in
          openAfterVoice = model.send(words)
        } saved: {
          filter = "전체"
        }
      }
      .alert("재료 입력을 닫고 이동할까요?", isPresented: $discardInput) {
        Button("취소", role: .cancel) {}
        Button("이동", role: .destructive) {
          adding = false
          page = destination
        }
      } message: {
        Text("저장하지 않은 입력은 사라져요.")
      }
      .onAppear { consumeVoiceRequest() }
      .onReceive(NotificationCenter.default.publisher(for: Notification.Name("toriVoiceRequest"))) {
        _ in consumeVoiceRequest()
      }
      .task { await reload() }
      .task(id: photoNames) { await loadPhotos() }
      .onReceive(NotificationCenter.default.publisher(for: .NSCalendarDayChanged)) { _ in
        Task { await reload() }
      }
      .onChange(of: model.stockChange) { if lot == nil && !adding { Task { await reload() } } }
      .onChange(of: phase) {
        if phase == .active && !adding && !chat && panel == nil { Task { await reload() } }
      }
      .sheet(item: $panel, onDismiss: { Task { await reload() } }) { p in
        FoodView(model: model, initial: p)
      }
      .sheet(item: $purchases, onDismiss: { Task { await reload() } }) { group in
        PurchaseList(model: model, group: group)
      }
      .sheet(item: $lot, onDismiss: { Task { await reload() } }) { x in
        UseStock(model: model, item: x) {
          lot = nil
        }.presentationDetents([.large])
      }
      .sheet(item: $detail) { turn in
        LogDetail(model: model, turn: turn) {
          detail = nil
          page = .stock
        }
      }
      .sheet(item: $reminder) { r in ReminderEditor(item: r, model: model) }
      .sheet(isPresented: $notices) {
        HouseNotices(stock: snapshot?.stock ?? [], reminders: model.reminders, remaining: remaining)
        { tab in
          notices = false
          page = tab
        }
      }
      .fullScreenCover(
        isPresented: $chat,
        onDismiss: {
          menu = false
          if let action = afterChat {
            afterChat = nil
            navigate(action)
          }
          Task { await reload() }
        }
      ) {
        VStack(spacing: 0) {
          HStack {
            Button {
              chat = false
            } label: {
              Image(systemName: "chevron.left").frame(width: 44, height: 44)
            }.accessibilityLabel("돌아가기")
            Text("토리와 이야기하기").font(.headline).lineLimit(1).minimumScaleFactor(0.8)
            Spacer()
            Button {
              model.startConversation()
              draft = ""
              voice = false
              typing = false
            } label: {
              Image(systemName: "square.and.pencil").frame(width: 40, height: 44)
            }.disabled(model.busy || model.pending != nil).accessibilityLabel("새 대화")
            MenuButton(action: openMenu).foregroundStyle(Color.apricot)
          }.padding(.trailing, 20)
          ChatView(
            model: model, settingsOpen: menu, initial: draft, listen: voice, keyboard: typing
          ).id(model.conversationID)
        }.accessibilityHidden(menu)
          .overlay(alignment: .trailing) { if menu { drawer } }.background(
            Color.paper.ignoresSafeArea()
          ).preferredColorScheme(.light).tint(.black)
      }
  }
  private func openMenu() {
    withAnimation(.easeOut(duration: 0.2)) { menu = true }
  }
  private func navigate(_ action: DrawerAction) {
    switch action {
    case .page(let tab):
      if adding {
        destination = tab
        discardInput = true
      } else {
        introduced = true
        page = tab
      }
    case .settings: settings = true
    case .help: help = true
    case .logout: logout()
    }
  }
  private var drawer: some View {
    ZStack(alignment: .trailing) {
      Color.chagokBlack.opacity(0.26).ignoresSafeArea()
        .contentShape(Rectangle()).onTapGesture { withAnimation { menu = false } }
        .accessibilityHidden(true).transition(.opacity)
      HouseDrawer(
        name: model.displayName, busy: model.busy, close: { withAnimation { menu = false } }
      ) { action in
        menu = false
        if chat {
          afterChat = action
          chat = false
        } else {
          navigate(action)
        }
      }.transition(.move(edge: .trailing))
    }.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .trailing)
  }

  private var intro: some View {
    Tutorial(
      ask: { text, mic in
        if text.hasPrefix("월세") {
          introduced = true
          page = .calendar
          reminder = .init(title: "월세 납부", category: "고정지출", date: Date())
        } else if text == "냉장고 털기" {
          if model.send(text, action: "clear_fridge") { open() }
        } else {
          open(text, mic, keyboard: !mic)
        }
      }, done: { withAnimation(.easeOut(duration: 0.2)) { menu = true } })
  }
  private var header: some View {
    HStack(spacing: 6) {
      Button {
        if adding {
          adding = false
          Task { await reload() }
        } else {
          page = .home
        }
      } label: {
        HStack(spacing: 6) {
          if adding { Image(systemName: "chevron.left").font(.subheadline) }
          Image(page == .log ? "LogIcon" : page == .stock ? "StockIcon" : page.icon).resizable()
            .scaledToFit().frame(width: 24, height: 26)
          Text(page.rawValue).font(.system(size: 24, weight: .heavy, design: .rounded))
        }
      }.accessibilityHint("홈으로 돌아갑니다")
      Spacer()
      if loading { ProgressView() }
      Button {
        open()
      } label: {
        Image(systemName: "bubble.left").frame(width: 44, height: 44)
      }.accessibilityLabel("채팅 열기")
      MenuButton(action: openMenu)
    }.font(.title3).padding(.horizontal, 20).frame(height: 48)
  }
  private var plan: HomePlan {
    let calendar = Calendar.current
    let today = calendar.startOfDay(for: Date())
    let reminders = model.reminders.filter { !$0.done }.map { item in
      let days =
        calendar.dateComponents([.day], from: today, to: calendar.startOfDay(for: item.date)).day
        ?? 0
      let fixed = item.category == "고정지출"
      return HomePlan.Task(
        id: item.id, kind: fixed ? .wallet : .calendar, title: item.title,
        subtitle: fixed ? "살림지갑" : "생활정보",
        due:
          "\(calendar.component(.month,from:item.date))/\(calendar.component(.day,from:item.date))",
        days: days)
    }
    let foods = (snapshot?.stock ?? []).filter { $0.quantity > 0 }.map {
      HomePlan.Food(
        id: $0.id, name: $0.name, days: $0.days_left, estimated: $0.estimated == true,
        checkOnly: $0.expiry_type == "check")
    }
    return HomePlan(foods: foods, reminders: reminders, remaining: remaining)
  }
  private func selectTask(_ task: HomePlan.Task) {
    if task.isFood {
      lot = snapshot?.stock.first { $0.id == task.id }
    } else {
      reminder = model.reminders.first { $0.id == task.id }
    }
  }
  private var dashboard: some View {
    HomeDashboard(
      plan: plan, name: model.displayName.trimmingCharacters(in: .whitespacesAndNewlines),
      budget: snapshot?.preferences.weekly, spent: snapshot?.spent ?? 0,
      menu: openMenu, notices: { notices = true }, select: selectTask,
      navigate: { page = $0 },
      send: { question in
        if model.outgoing == nil && model.send(question) {
          open()
        } else {
          open(question, keyboard: true)
        }
      }, voice: { open("", true) }, photos: photos)
  }
  @ViewBuilder private var cards: some View {
    if let home = snapshot, !home.stock.isEmpty {
      let sorted = StockGroup.list(home.stock)
      LazyVGrid(
        columns: Array(
          repeating: GridItem(.flexible(), spacing: 10), count: type.isAccessibilitySize ? 1 : 2),
        spacing: 10
      ) {
        ForEach(sorted) { group in
          let x = group.first
          Button {
            if group.lots.count > 1 { purchases = group } else { lot = x }
          } label: {
            StockCard(group: group) {
              PantryArt(name: x.name, photo: photos[x.name], size: 52)
            } quantity: {
              if group.lots.count > 1 {
                Text(group.id.unit == "보유분" ? "보유" : group.total.formatted() + x.displayUnit)
              } else {
                StockQuantity(model: model, item: x)
              }
            }
          }
        }
      }
      if !photos.isEmpty {
        DisclosureGroup("사진 출처") {
          ForEach(photos.keys.sorted(), id: \.self) { name in
            if let photo = photos[name] {
              Link("\(name) · \(photo.credit)", destination: photo.source)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
          }
        }.font(.caption)
      }
    }
  }
  @ViewBuilder private var inventory: some View {
    if let home = snapshot {
      NavigationLink {
        MonthlyView(model: model, home: home)
      } label: {
        SeasonalBanner()
      }
      NavigationLink {
        MarketView(
          model: model, line: ReceiptLine(), day: ReceiptLine.day.string(from: Date()), home: home)
      } label: {
        Label("재료 구매 시세 알아보기", systemImage: "chart.line.uptrend.xyaxis")
          .font(.subheadline.bold()).frame(maxWidth: .infinity, minHeight: 50)
          .background(.white, in: RoundedRectangle(cornerRadius: 9))
      }
      Button {
        adding = true
      } label: {
        Label(home.pending == nil ? "재료 추가하기" : "영수증 이어서 확인", systemImage: "plus")
          .font(.subheadline.bold()).frame(maxWidth: .infinity, minHeight: 50).foregroundStyle(
            .white
          ).background(Color.apricot, in: RoundedRectangle(cornerRadius: 9))
      }
      HStack {
        Text("보관 중 \(StockGroup.list(home.stock).count)건").font(.headline)
        Spacer()
        Button {
          voiceEntry = true
        } label: {
          Label("음성으로 추가", systemImage: "mic.fill").font(.footnote.bold()).frame(minHeight: 44)
        }.disabled(model.busy || model.pending != nil)
      }
      Text(home.stock.isEmpty ? "영수증이나 사진으로 첫 재료를 추가해 보세요." : "기한이 가까운 순서예요. 재료를 눌러 수량과 날짜를 바꿔요.")
        .font(.caption).foregroundStyle(.secondary)
      cards
      Button {
        if model.send("냉장고 털기", action: "clear_fridge") { open() }
      } label: {
        Label("냉장고 털기 · 기한이 가까운 재료부터", systemImage: "frying.pan").houseAction(primary: false)
      }
      .disabled(model.busy || model.pending != nil || home.stock.isEmpty)
      HStack {
        NavigationLink {
          StockAlerts(items: home.stock)
        } label: {
          Label("재료 알림", systemImage: "bell").houseAction(primary: false)
        }
        Button("취향 · 조리도구") { panel = .taste }.houseAction(primary: false)
      }
    }
  }
  @ViewBuilder private var wallet: some View {
    if let home = snapshot {
      VStack(alignment: .leading, spacing: 12) {
        Text("이번 주 남은 식비").font(.subheadline)
        Text(remaining.map { "\($0.formatted())원" } ?? "미설정").font(.largeTitle.bold())
        Text("식비 지출 \(home.spent.formatted())원").font(.footnote)
        Button("주간 예산 설정") { panel = .taste }.foregroundStyle(Color.apricot)
      }.frame(maxWidth: .infinity, alignment: .leading).padding().raised()
      Button {
        page = .stock
        adding = true
      } label: {
        Text("영수증 등록").houseAction()
      }
      ExpenseBook(model: model)
    }
  }
  @ViewBuilder private var calendar: some View {
    let deadlines = plan.tasks.filter(\.isFood)
    if !deadlines.isEmpty {
      TodayView(items: deadlines, title: "냉장노트 자동 일정", select: selectTask)
    }
    Button {
      addReminder()
    } label: {
      Text("일정 추가").houseAction()
    }
    Text("일정은 이 기기에 저장됩니다. 별도 알림은 발송되지 않아요.").font(.footnote).foregroundStyle(.secondary)
    NavigationLink {
      WalkingView(model: model)
    } label: {
      Label("시간별 산책 코스", systemImage: "figure.walk").houseAction(primary: false)
    }
    NavigationLink {
      NearbyView()
    } label: {
      Label("우리 동네 상권", systemImage: "map").houseAction(primary: false)
    }
    MoveChecklist(model: model, reminder: $reminder)
    NavigationLink {
      IssueDesk(model: model)
    } label: {
      Label("생활 문제 상담 · 사진과 모델명", systemImage: "wrench.and.screwdriver").houseAction(primary: false)
    }
    Text("내 일정").font(.headline)
    ReminderList(model: model, reminder: $reminder, limit: nil)
  }
  private func addReminder() { reminder = .init(title: "", category: "루틴", date: Date()) }
}

private struct PurchaseList: View {
  let model: ChatModel
  let group: StockGroup
  @State private var selected: FoodHome.Stock?
  @Environment(\.dismiss) private var dismiss
  var body: some View {
    NavigationStack {
      List {
        Section("구매별 수량과 기한") {
          ForEach(group.lots) { item in
            Button {
              selected = item
            } label: {
              HStack {
                VStack(alignment: .leading, spacing: 6) {
                  Text(item.dateHint ?? "기한 미입력").font(.headline)
                  if let date = item.purchased_at { Text(date + " 구매").font(.subheadline) }
                  if let place = item.location, !place.isEmpty { Text(place).font(.subheadline) }
                }
                Spacer()
                StockQuantity(model: model, item: item)
                Image(systemName: "chevron.right").foregroundStyle(.secondary)
              }.foregroundStyle(.primary)
            }
          }
        }
      }.houseSurface().navigationTitle(group.first.name)
        .toolbar { Button("닫기") { dismiss() } }
        .sheet(item: $selected, onDismiss: { dismiss() }) { item in
          UseStock(model: model, item: item) { selected = nil }
        }
    }
  }
}
