import SwiftUI

struct HouseholdView: View {
  @ObservedObject var model: ChatModel
  @Binding var settings: Bool
  @AppStorage("chagok.intro.v1") private var introduced = false
  @State private var page = HousePage.home
  @State private var snapshot: FoodHome?
  @State private var issue = ""
  @State private var panel: FoodPanel?
  @State private var lot: FoodHome.Stock?
  @State private var reminder: ChatModel.Reminder?
  @State private var draft = ""
  @State private var voice = false
  @State private var chat = false
  @State private var menu = false
  @State private var showSettingsAfterChat = false
  @State private var notices = false
  @Environment(\.dynamicTypeSize) private var type
  @State private var filter = "전체"
  @State private var detail: ChatModel.Turn?
  @State private var adding = false
  @State private var receiptBusy = false
  @State private var typing = false
  @State private var loading = false
  @Environment(\.scenePhase) private var phase
  private var today: Int { model.turns.filter { Calendar.current.isDateInToday($0.date) }.count }
  private var remaining: Int? {
    guard let home = snapshot, let weekly = home.preferences.weekly else { return nil }
    return weekly - home.spent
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
      issue = ""
    } catch { issue = error.localizedDescription }
  }
  var body: some View {
    Group {
      if !introduced {
        ViewThatFits(in: .vertical) {
          intro
          ScrollView { intro }
        }.accessibilityHidden(menu)
          .overlay(alignment: .trailing) {
            if menu {
              Color.black.opacity(0.22).ignoresSafeArea().onTapGesture { menu = false }
              ChatDrawer(
                close: { menu = false },
                select: { tab in
                  menu = false
                  if let tab {
                    page = tab
                    introduced = true
                  } else {
                    settings = true
                  }
                }
              ).transition(.move(edge: .trailing))
            }
          }
      } else {
        NavigationStack {
          VStack(spacing: 0) {
            header.disabled(receiptBusy)
            if adding && page == .stock, let home = snapshot {
              ReceiptView(model: model, home: home, pending: home.pending, busyState: $receiptBusy)
              {
                adding = false
                await reload()
              }
            } else {
              ScrollView {
                VStack(alignment: .leading, spacing: page == .stock ? 13 : 20) {
                  if !issue.isEmpty {
                    Button(issue + " · 다시 시도") { Task { await reload() } }.font(.footnote)
                      .foregroundStyle(.red)
                  }
                  switch page {
                  case .home: dashboard
                  case .log: history
                  case .stock: inventory
                  case .wallet: wallet
                  case .calendar: calendar
                  }
                }.frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 20).padding(
                  .top, page == .home ? 18 : 14
                ).padding(.bottom, 24)
              }.refreshable { await reload() }.id(page)
              if page == .log {
                Button {
                  open("", true)
                } label: {
                  VStack(spacing: 6) {
                    Image("Tori").resizable().scaledToFill().frame(width: 56, height: 56)
                      .background(Color.apricot).clipShape(Circle())
                    Text("토리와 더 이야기 나누기").font(.footnote.bold())
                  }.padding(.bottom, 16)
                }
              }
            }
            if !adding { HouseTabs(page: $page) }
          }.background(Color.paper.ignoresSafeArea()).toolbar(.hidden, for: .navigationBar)
        }
      }
    }.buttonStyle(.plain)
      .task { await reload() }
      .onChange(of: model.stockChange) { if lot == nil && !adding { Task { await reload() } } }
      .onChange(of: phase) {
        if phase == .active && !adding && !chat && panel == nil { Task { await reload() } }
      }
      .sheet(item: $panel, onDismiss: { Task { await reload() } }) { p in
        FoodView(model: model, initial: p)
      }
      .sheet(item: $lot, onDismiss: { Task { await reload() } }) { x in
        UseStock(model: model, item: x) {
          lot = nil
        }.presentationDetents([.large])
      }
      .sheet(item: $detail) { turn in
        LogDetail(turn: turn) {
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
          if showSettingsAfterChat {
            showSettingsAfterChat = false
            settings = true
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
            Button {
              withAnimation(.easeOut(duration: 0.2)) { menu = true }
            } label: {
              Image(systemName: "line.3.horizontal").font(.title2.bold()).foregroundStyle(
                Color.inkOrange
              )
              .frame(width: 44, height: 44)
            }.accessibilityLabel("메뉴 열기")
          }.padding(.trailing, 20)
          ChatView(
            model: model, settingsOpen: menu, initial: draft, listen: voice, keyboard: typing
          ).id(model.conversationID)
        }.accessibilityHidden(menu)
          .overlay(alignment: .trailing) {
            if menu {
              Color.black.opacity(0.22).ignoresSafeArea().onTapGesture { menu = false }
              ChatDrawer(
                close: { menu = false },
                select: { tab in
                  if let tab { page = tab } else { showSettingsAfterChat = true }
                  chat = false
                }
              ).transition(.move(edge: .trailing))
            }
          }.background(Color.paper.ignoresSafeArea()).preferredColorScheme(.light).tint(.black)
      }
  }
  private var intro: some View {
    Tutorial(
      ask: { text, mic in
        if text.hasPrefix("월세") {
          introduced = true
          page = .calendar
          reminder = .init(title: "월세 납부", category: "고정지출", date: Date())
        } else {
          open(text == "냉장고 털이" ? "냉장고 재료로 뭐 해 먹을까?" : text, mic, keyboard: !mic)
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
          if page == .home {
            Image("HouseMark").resizable().scaledToFit().frame(width: 66, height: 66).frame(
              width: 39, height: 42
            ).clipped()
          } else {
            Image(page == .log ? "LogIcon" : page == .stock ? "StockIcon" : page.icon).resizable()
              .scaledToFit().frame(width: 24, height: 26)
          }
          Text(page.rawValue).font(.system(size: 24, weight: .heavy, design: .rounded))
        }
      }.accessibilityHint("홈으로 돌아갑니다")
      Spacer()
      if loading { ProgressView() }
      if page == .home {
        Button {
          notices = true
        } label: {
          Image(systemName: "bell").frame(width: 44, height: 44)
        }.accessibilityLabel("알림 보기")
      }
      Button {
        open()
      } label: {
        Image(systemName: "bubble.left").frame(width: 44, height: 44)
      }.accessibilityLabel("채팅 열기")
      Button {
        settings = true
      } label: {
        Image(systemName: "person.crop.circle").frame(width: 36, height: 44)
      }.accessibilityLabel("계정과 서버")
    }.font(.title3).padding(.horizontal, 20).frame(height: 48)
  }
  private func title(_ label: String, _ tab: HousePage, _ count: String = "") -> some View {
    Button {
      page = tab
    } label: {
      HStack {
        Text(label).font(.headline)
        Spacer()
        Text(count).font(.caption).foregroundStyle(.secondary)
        Image(systemName: "chevron.right").font(.caption2)
      }.contentShape(Rectangle())
    }
  }
  private var dashboard: some View {
    let name = snapshot?.stock.filter { ($0.days_left ?? 0) >= 0 }.min {
      ($0.days_left ?? Int.max) < ($1.days_left ?? Int.max)
    }?.name
    return VStack(alignment: .leading, spacing: 21) {
      Button {
        open(name.map { "\($0)로 뭐 해 먹을까?" } ?? "오늘 뭐 먹지?")
      } label: {
        AskBanner(ingredient: name)
      }
      VStack(spacing: 10) {
        title("냉장노트", .stock, snapshot.map { "재료 \(Set($0.stock.map(\.name)).count)종" } ?? "")
        cards
      }
      HStack(spacing: 0) {
        summary(.wallet, remaining.map { "\($0.formatted())원" } ?? "예산 설정", "이번 주 남은 식비")
        summary(.log, "오늘 \(today)건", "대화 기록")
      }.background(.white, in: RoundedRectangle(cornerRadius: 10))
      title("생활달력", .calendar)
      reminders(limit: 3)
    }
  }
  private func summary(_ tab: HousePage, _ value: String, _ caption: String) -> some View {
    Button {
      page = tab
    } label: {
      VStack(alignment: .leading, spacing: 8) {
        HStack {
          Text(tab.rawValue)
          Spacer()
          Image(systemName: "chevron.right").font(.caption2)
        }.font(.subheadline.bold()).foregroundStyle(Color(red: 0.13, green: 0.39, blue: 0.64))
        Text(value).font(.system(size: 19, weight: .bold)).minimumScaleFactor(0.7).lineLimit(1)
        Text(caption).font(.caption).foregroundStyle(.secondary)
      }.padding(14).frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
    }
  }
  @ViewBuilder private var cards: some View {
    if let home = snapshot {
      if home.stock.isEmpty {
        if page == .home {
          Button {
            page = .stock
            adding = true
          } label: {
            Text("첫 재료 등록하기").houseAction()
          }
        }
      } else {
        let sorted = home.stock.sorted { ($0.days_left ?? Int.max) < ($1.days_left ?? Int.max) }
        LazyVGrid(
          columns: Array(
            repeating: GridItem(.flexible(), spacing: 10), count: type.isAccessibilitySize ? 1 : 2),
          spacing: 10
        ) {
          ForEach(Array(sorted.prefix(page == .home ? 2 : home.stock.count))) { x in
            Button {
              lot = x
            } label: {
              let urgent = (x.days_left ?? Int.max) <= 3
              VStack(alignment: .leading, spacing: 8) {
                VStack(spacing: 3) {
                  if let hint = x.dateHint {
                    Text(hint).font(.footnote.bold()).foregroundStyle(
                      urgent ? Color.inkOrange : Color.noteInk
                    )
                    .padding(.horizontal, 8).padding(.vertical, 3)
                    .background(urgent ? Color.apricot.opacity(0.24) : Color.white, in: Capsule())
                    .frame(maxWidth: .infinity, alignment: .leading)
                  }
                  if page == .home && ["두부", "계란", "달걀"].contains(x.name) {
                    Color.clear.frame(height: 76).overlay {
                      Image(x.name == "두부" ? "Tofu" : "Eggs").resizable().scaledToFill()
                    }.clipped()
                  } else {
                    IngredientArt(name: x.name, size: 52)
                  }
                }.padding(4).frame(maxWidth: .infinity, minHeight: 84)
                  .background(Color.paper).clipShape(RoundedRectangle(cornerRadius: 9))
                Text(x.name).font(.body.bold()).fixedSize(horizontal: false, vertical: true)
                  .padding(.horizontal, 6)
                ViewThatFits(in: .horizontal) {
                  HStack {
                    StockQuantity(model: model, item: x).font(.title3.bold()).fixedSize()
                    Spacer(minLength: 4)
                    Text(x.location ?? "").font(.footnote).fixedSize()
                  }
                  VStack(alignment: .leading) {
                    StockQuantity(model: model, item: x).font(.headline)
                    Text(x.location ?? "").font(.footnote)
                  }
                }.padding(.horizontal, 6).padding(.bottom, 7)
              }.padding(6).background(
                urgent ? Color.apricot.opacity(0.22) : .clear,
                in: RoundedRectangle(cornerRadius: 12)
              ).raised()
            }
          }
        }
      }
    }
  }
  @ViewBuilder private var inventory: some View {
    Button {
      adding = true
    } label: {
      Label(snapshot?.pending == nil ? "재료 추가하기" : "영수증 이어서 확인", systemImage: "plus").houseAction()
    }
    Button {
      if model.send("냉털", action: "clear_fridge") { open() }
    } label: {
      Label("냉털 · 기한이 가까운 재료부터", systemImage: "frying.pan").houseAction(primary: false)
    }.disabled(model.busy || model.pending != nil || snapshot?.stock.isEmpty != false)
    if let home = snapshot {
      NavigationLink {
        MonthlyView(model: model, home: home)
      } label: {
        SeasonalBanner()
      }.buttonStyle(.plain)
      HStack {
        Text("보관 중 \(home.stock.count)건").font(.title3.bold())
        Spacer()
        Button("취향 · 조리도구") { panel = .taste }.font(.footnote.bold())
      }
      Text(
        home.stock.isEmpty ? "영수증이나 사진으로 첫 재료를 추가해 보세요." : "기한이 가까운 순서예요. 재료를 눌러 수량과 날짜를 바꿀 수 있어요."
      ).font(.footnote).foregroundStyle(.secondary)
      cards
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
      Text("최근 지출").font(.headline)
      if home.ledger.isEmpty {
        Label("영수증을 등록하면 지출이 여기에 모여요.", systemImage: "receipt").font(.subheadline).foregroundStyle(
          .secondary
        ).padding().frame(maxWidth: .infinity, alignment: .leading).raised()
      }
      ForEach(home.ledger) { x in
        HStack {
          VStack(alignment: .leading) {
            Text(x.merchant ?? "구매").bold()
            Text(x.day + " · " + (x.items ?? "")).font(.footnote).foregroundStyle(.secondary)
          }
          Spacer()
          Text("\(x.total.formatted())원").bold()
        }
        Divider()
      }
    }
  }
  @ViewBuilder private var calendar: some View {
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
    Text("내 일정").font(.headline)
    reminders(limit: nil)
  }
  private func addReminder() { reminder = .init(title: "", category: "루틴", date: Date()) }
  @ViewBuilder private func reminders(limit: Int?) -> some View {
    let sorted = model.reminders.sorted { $0.done != $1.done ? !$0.done : $0.date < $1.date }
    if sorted.isEmpty {
      Button {
        addReminder()
      } label: {
        Label("첫 일정 추가하기", systemImage: "plus.circle").foregroundStyle(.secondary).frame(
          minHeight: 44)
      }
    }
    VStack(spacing: 0) {
      ForEach(Array(sorted.prefix(limit ?? sorted.count))) { item in
        HStack {
          Button {
            if let i = model.reminders.firstIndex(where: { $0.id == item.id }) {
              model.reminders[i].done.toggle()
              model.persistJournal()
            }
          } label: {
            Image(systemName: item.done ? "checkmark.circle.fill" : "circle").font(
              .system(size: 30)
            ).foregroundStyle(item.category == "고정지출" ? Color.apricot : .sky).frame(
              width: 40, height: 52)
          }.accessibilityLabel("완료 상태 변경")
          Button {
            reminder = item
          } label: {
            HStack {
              VStack(alignment: .leading, spacing: 4) {
                Text(item.title).bold().strikethrough(item.done)
                Text(item.category).font(.caption).foregroundStyle(.secondary)
              }
              Spacer()
              Text(item.date, format: .dateTime.month(.twoDigits).day()).bold()
            }.font(.subheadline).frame(minHeight: 60).contentShape(Rectangle())
          }
        }
        Divider()
      }
    }
  }

  private func category(_ turn: ChatModel.Turn) -> String {
    switch turn.reply.type {
    case "recipe", "meal_selection", "delivery": return "식사"
    case "inventory": return "냉장고"
    case "budget": return "지출"
    default:
      for (label, words) in [
        ("냉장고", ["냉장", "재고", "재료"]), ("식사", ["배달", "식사", "먹", "요리"]), ("지출", ["식비", "예산", "지출"]),
      ] where words.contains(where: turn.question.contains) { return label }
      return "생활"
    }
  }
  @ViewBuilder private var history: some View {
    let filtered = model.turns.filter { filter == "전체" || category($0) == filter }
    let grouped = Dictionary(grouping: filtered) { Calendar.current.startOfDay(for: $0.date) }
    VStack(alignment: .leading, spacing: 7) {
      Text("토리와 나눈 이야기").font(.title3.bold()).foregroundStyle(Color.inkOrange)
      Text("이 기기에서 토리에게 했던 말과 답변을 모았어요.").font(.footnote).foregroundStyle(.secondary)
    }
    HStack(spacing: 6) {
      ForEach(["전체", "냉장고", "식사", "지출", "생활"], id: \.self) { label in
        Button {
          filter = label
        } label: {
          Text(label).font(.footnote).bold(filter == label).frame(
            maxWidth: .infinity, minHeight: 40
          )
          .background(filter == label ? Color.apricot : .white, in: Capsule()).shadow(
            color: .apricot.opacity(0.16), radius: 4, y: 2)
        }
      }
    }
    if filtered.isEmpty { Button("아직 대화가 없어요. 토리에게 물어보기") { open() }.font(.subheadline) }
    ForEach(grouped.keys.sorted(by: >), id: \.self) { day in
      let entries = grouped[day] ?? []
      VStack(spacing: 0) {
        HStack {
          Text(
            Calendar.current.isDateInToday(day)
              ? "오늘"
              : Calendar.current.isDateInYesterday(day)
                ? "어제" : day.formatted(date: .abbreviated, time: .omitted)
          ).font(.headline)
          Spacer()
          Text("\(entries.count)건").font(.caption)
        }.padding(.bottom, 10)
        Divider()
        ForEach(entries.reversed()) { turn in
          Button {
            detail = turn
          } label: {
            HStack(spacing: 14) {
              Text(turn.date, format: .dateTime.hour(.twoDigits(amPM: .omitted)).minute()).font(
                .caption
              ).foregroundStyle(.secondary)
              VStack(alignment: .leading, spacing: 5) {
                Text(category(turn)).font(.footnote.bold()).foregroundStyle(Color.inkOrange)
                Text("“\(turn.question)”").font(.body.weight(.medium)).lineLimit(2)
              }
              Spacer()
              Image(systemName: "chevron.right").font(.caption2)
            }.frame(minHeight: 62).contentShape(Rectangle())
          }
          Divider()
        }
      }
    }
  }
}
struct ReminderEditor: View {
  @State var item: ChatModel.Reminder
  @ObservedObject var model: ChatModel
  @Environment(\.dismiss) private var dismiss
  @State private var confirm = false
  var body: some View {
    NavigationStack {
      Form {
        TextField("일정 이름", text: $item.title)
        DatePicker("날짜", selection: $item.date, displayedComponents: .date)
        Picker("분류", selection: $item.category) {
          ForEach(["루틴", "고정지출", "기타"], id: \.self) { Text($0) }
        }
        if model.reminders.contains(where: { $0.id == item.id }) {
          Button("일정 삭제", role: .destructive) { confirm = true }.confirmationDialog(
            "이 일정을 삭제할까요?", isPresented: $confirm
          ) {
            Button("삭제", role: .destructive) {
              model.reminders.removeAll { $0.id == item.id }
              model.persistJournal()
              dismiss()
            }
          }
        }
      }.scrollContentBackground(.hidden).background(Color.paper).navigationTitle("생활달력")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
          ToolbarItem(placement: .cancellationAction) { Button("취소") { dismiss() } }
          ToolbarItem(placement: .confirmationAction) {
            Button("저장") {
              if let i = model.reminders.firstIndex(where: { $0.id == item.id }) {
                model.reminders[i] = item
              } else {
                model.reminders.append(item)
              }
              model.persistJournal()
              dismiss()
            }.disabled(item.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
          }
        }
    }.presentationDetents([.medium, .large])
  }
}

struct LogDetail: View {
  let turn: ChatModel.Turn
  let stock: () -> Void
  @Environment(\.dismiss) private var dismiss
  var body: some View {
    NavigationStack {
      ScrollView {
        VStack(alignment: .leading, spacing: 18) {
          Text(turn.date.formatted()).font(.caption).foregroundStyle(.secondary)
          Text("토리로그 상세").font(.title3.bold())
          ToriPortrait(done: true).frame(maxWidth: .infinity)
          Text("답변 완료").font(.headline).foregroundStyle(Color.apricot).frame(maxWidth: .infinity)
          VStack(alignment: .leading, spacing: 8) {
            Text("내가 한 말").font(.caption)
            Text(turn.question).bold()
          }.frame(maxWidth: .infinity, alignment: .leading).padding().background(
            Color(white: 0.95), in: RoundedRectangle(cornerRadius: 10))
          Text(turn.reply.message).textSelection(.enabled)
          if let selected = turn.selected, turn.reply.options.indices.contains(selected) {
            Text("선택 · " + turn.reply.options[selected].label).font(.headline)
          }
          ForEach(turn.reply.options.indices, id: \.self) { i in
            let option = turn.reply.options[i]
            DisclosureGroup(option.label) {
              if let recipe = option.recipe {
                RecipeCard(recipe: recipe)
              } else {
                Text(option.detail ?? "")
              }
            }
          }
          if let sources = turn.reply.sources, !sources.isEmpty { GuideSources(sources: sources) }
          Button("냉장노트 보기", action: stock).houseAction()
        }.padding(20)
      }.background(Color.paper).navigationTitle("토리로그").navigationBarTitleDisplayMode(.inline)
        .toolbar { Button("닫기") { dismiss() } }
    }
  }
}
