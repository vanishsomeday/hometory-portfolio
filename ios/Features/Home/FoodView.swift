import AVFoundation
import PhotosUI
import SwiftUI

enum FoodPanel: String, Identifiable, CaseIterable {
  case receipt = "영수증"
  case stock = "내 살림"
  case taste = "내 취향"
  var id: Self { self }
  var icon: String {
    switch self {
    case .receipt: "receipt"
    case .stock: "refrigerator"
    case .taste: "slider.horizontal.3"
    }
  }
}

struct FoodHome: Decodable {
  struct Stock: Decodable, Identifiable {
    let id: UUID
    let name, unit: String
    var unit_hint: String? = nil
    var displayUnit: String { IngredientUnit.display(name, unit, hint: unit_hint) }
    let location: String?
    let quantity: Double
    let revision: UUID?
    let purchased_at, opened_at, expiry_date, check_date: String?
    var expiry_type: String? = nil
    let estimated: Bool?
    let days_left: Int?
    var dateHint: String? {
      guard let date = check_date, let days = days_left else { return nil }
      let label = expiry_type == "check" ? "확인일" : estimated == true ? "추정 기한" : "소비기한"
      return label + " · " + (days == 0 ? "오늘" : days < 0 ? "경과" : String(date.suffix(5)))
    }
  }
  struct Expense: Decodable, Identifiable {
    let id: UUID
    let day: String
    let merchant, items: String?
    let total: Int
  }
  struct Taste: Codable {
    var likes, avoid, tools: String?
    var weekly: Int?
  }
  let stock: [Stock]
  let ledger: [Expense]
  let spent: Int
  let preferences: Taste
  let pending: UUID?
}

struct FoodView: View {
  @ObservedObject var model: ChatModel
  @Environment(\.dismiss) private var dismiss
  @State private var page: FoodPanel
  @State private var snapshot: FoodHome?
  @State private var likes = ""
  @State private var avoid = ""
  @State private var tools = ""
  @State private var weekly = ""
  @State private var status = ""
  @State private var busy = false
  @State private var reset = false
  @State private var selected: FoodHome.Stock?
  let expense: Card.ExpenseDraft?
  let request: UUID?
  init(model: ChatModel, initial: FoodPanel, expense: Card.ExpenseDraft? = nil, request: UUID? = nil) {
    self.expense = expense
    self.request = request
    self.model = model
    _page = State(initialValue: initial)
  }
  var body: some View {
    NavigationStack {
      Group {
        if snapshot == nil {
          if status.isEmpty || busy {
            ProgressView()
          } else {
            VStack {
              Text(status)
              Button("다시 시도") { Task { await reload() } }
            }
          }
        } else if page == .receipt {
          ReceiptView(model: model, home: snapshot, pending: snapshot?.pending, expenseDraft: expense, chatRequest: request) {
            page = .stock
            await reload()
          }
        } else {
          Form {
            Picker("보기", selection: $page) {
              Text("내 살림").tag(FoodPanel.stock)
              Text("내 취향").tag(FoodPanel.taste)
            }.pickerStyle(.segmented)
            if let home = snapshot {
              if page == .stock {
                Section("이번 주 식비 · 월요일 시작") {
                  LabeledContent("사용", value: "\(home.spent.formatted())원")
                  if let budget = home.preferences.weekly {
                    LabeledContent("남은 예산", value: "\((budget-home.spent).formatted())원")
                  } else {
                    Button("주간 예산 설정") { page = .taste }
                  }
                  Button(home.pending == nil ? "영수증 등록" : "영수증 이어서 확인") { page = .receipt }
                }
                Section("생활 정보") {
                  NavigationLink("이달의 식재료") { MonthlyView(model: model, home: home) }
                  NavigationLink("시간별 산책 코스") { WalkingView(model: model) }
                }
                Section("보유 재료 · 눌러서 사용 기록") {
                  if home.stock.isEmpty { Text("등록한 재료가 없어요.") }
                  ForEach(home.stock) { x in
                    Button {
                      selected = x
                    } label: {
                      LabeledContent {
                        StockQuantity(model: model, item: x)
                      } label: {
                        Text(x.name)
                        if let location = x.location { Text(location) }
                        if let hint = x.dateHint { Text(hint).font(.caption) }
                      }
                    }
                  }
                }
                Section("최근 지출 · 최대 30건") {
                  if home.ledger.isEmpty { Text("아직 등록한 지출이 없어요.") }
                  ForEach(home.ledger) { x in
                    LabeledContent {
                      Text("\(x.total.formatted())원")
                    } label: {
                      Text(x.merchant ?? "구매")
                      Text(x.day + " · " + (x.items ?? ""))
                    }
                  }
                }
              } else {
                Section("추천에 반영할 내용") {
                  LabeledContent("선호") { TextField("좋아하는 음식", text: $likes) }
                  LabeledContent("제외") { TextField("피하고 싶은 재료", text: $avoid) }
                  ToolPicker(tools: $tools)
                  LabeledContent("도구") { TextField("사용 가능한 조리도구", text: $tools) }
                  LabeledContent("주간 예산") {
                    TextField("식비 (원)", text: $weekly).keyboardType(.numberPad)
                  }
                }
                Text("저장한 내용은 다음 대화에도 적용됩니다. 식사 관련 질문을 하면 재고와 함께 AI에 전달됩니다.").font(.footnote)
                Button("기억 저장") { Task { await save(false) } }
                Button("저장한 취향과 예산 지우기", role: .destructive) { reset = true }
                  .confirmationDialog("취향과 주간 예산을 지울까요?", isPresented: $reset) {
                    Button("지우기", role: .destructive) { Task { await save(true) } }
                  }
              }
            }
            if busy { ProgressView() }
            if !status.isEmpty { Text(status).font(.footnote) }
            if snapshot == nil && !busy { Button("다시 불러오기") { Task { await reload() } } }
          }.disabled(busy)
        }
      }
      .houseSurface().navigationTitle(page.rawValue).navigationBarTitleDisplayMode(.inline)
      .toolbar { Button("닫기") { dismiss() } }
    }
    .sheet(item: $selected, onDismiss: { Task { await reload() } }) { x in
      UseStock(model: model, item: x) {
        selected = nil
      }.presentationDetents([.large])
    }
    .task { await reload() }
    .onChange(of: model.stockChange) {
      if page == .stock && selected == nil { Task { await reload() } }
    }
  }
  private func reload() async {
    busy = true
    defer { busy = false }
    do {
      let data = try await model.stockSnapshot()
      snapshot = data
      likes = data.preferences.likes ?? ""
      avoid = data.preferences.avoid ?? ""
      tools = data.preferences.tools ?? ""
      weekly = data.preferences.weekly.map(String.init) ?? ""
      status = ""
    } catch { status = error.localizedDescription }
  }
  private func save(_ clear: Bool) async {
    guard !busy else { return }
    if !clear && !weekly.isEmpty && !(0...999_999_999).contains(Int(weekly) ?? -1) {
      status = "예산은 원 단위 숫자로 입력해 주세요."
      return
    }
    busy = true
    defer { busy = false }
    do {
      let prefs =
        clear
        ? FoodHome.Taste()
        : FoodHome.Taste(likes: likes, avoid: avoid, tools: tools, weekly: Int(weekly))
      let _: [String: Bool] = try await model.food("food/preferences", JSONEncoder().encode(prefs))
      await reload()
      if status.isEmpty { status = clear ? "기억을 지웠어요." : "저장했어요." }
    } catch { status = error.localizedDescription }
  }
}

struct UseStock: View {
  @ObservedObject var model: ChatModel
  let item: FoodHome.Stock
  let done: () async -> Void
  @Environment(\.dismiss) private var dismiss
  @State private var editing = true
  @State private var busy = false
  @State private var raw = ""
  @State private var unit = "개"
  @State private var purchase: Date?
  @State private var opened: Date?
  @State private var expiry: Date?
  @StateObject private var saver: StockAutosave
  @State private var ready = false
  @Environment(\.scenePhase) private var phase
  init(model: ChatModel, item: FoodHome.Stock, done: @escaping () async -> Void) {
    self.model = model
    self.item = item
    self.done = done
    let values = StockAutosave.Values(
      quantity: item.quantity, unit: item.unit, purchased_at: item.purchased_at,
      opened_at: item.opened_at, expiry_date: item.expiry_date)
    _saver = StateObject(
      wrappedValue: model.stockWriter(
        lot: item.id, revision: item.revision ?? UUID(), initial: values))
  }
  private static let day: DateFormatter = {
    let f = DateFormatter()
    f.locale = Locale(identifier: "en_US_POSIX")
    f.timeZone = TimeZone(identifier: "Asia/Seoul")
    f.dateFormat = "yyyy-MM-dd"
    return f
  }()
  private var unknown: Bool { item.unit == "보유분" }
  private var quantity: Double? {
    if unknown && raw.isEmpty { return item.quantity }
    return Double(raw.replacingOccurrences(of: ",", with: "."))
  }
  private var values: StockAutosave.Values? {
    guard ready, let quantity, FoodInput.validQuantity(quantity), item.revision != nil else {
      return nil
    }
    if unknown && raw.isEmpty && saver.saved.unit != "보유분" { return nil }
    return .init(
      quantity: quantity, unit: unknown && !raw.isEmpty ? unit : item.unit,
      purchased_at: purchase.map { Self.day.string(from: $0) },
      opened_at: opened.map { Self.day.string(from: $0) },
      expiry_date: expiry.map { Self.day.string(from: $0) })
  }
  private var savedItem: FoodHome.Stock {
    let v = saver.saved
    return FoodHome.Stock(
      id: item.id, name: item.name, unit: v.unit, location: item.location, quantity: v.quantity,
      revision: item.revision, purchased_at: v.purchased_at, opened_at: v.opened_at,
      expiry_date: v.expiry_date, check_date: nil, estimated: nil, days_left: nil)
  }
  var body: some View {
    NavigationStack {
      VStack(spacing: 0) {
        Picker("작업", selection: $editing) {
          Text("수량 수정").tag(true)
          Text("사용 기록").tag(false)
        }.pickerStyle(.segmented).padding().disabled(
          busy || saver.queued || saver.writing || !saver.error.isEmpty)
        if editing {
          Form {
            Section("현재 남은 수량") {
              HStack {
                TextField(unknown ? "수량 미상" : "남은 수량", text: $raw).keyboardType(.decimalPad)
                if unknown {
                  Picker("단위", selection: $unit) {
                    ForEach(
                      ["개", "모", "팩", "봉", "병", "통", "장", "인분", "g", "kg", "mL", "L"], id: \.self
                    ) { Text($0) }
                  }.labelsHidden()
                } else {
                  Text(item.displayUnit)
                }
              }
              if let q = quantity, !raw.isEmpty {
                Stepper("수량 조절", onIncrement: { set(q + 1) }, onDecrement: { set(q - 1) })
              }
              if values == nil && ready {
                Text("0보다 큰 수량을 소수점 세 자리까지 입력하세요.").foregroundStyle(.red).font(.footnote)
              } else if saver.queued || saver.writing {
                ProgressView("자동 저장 중").font(.footnote)
              } else if saver.error.isEmpty {
                Text("변경하면 자동으로 저장돼요. 다 쓴 재료는 사용 기록에서 처리하세요.").font(.footnote)
              }
            }
            Section("보관 정보") {
              dateRow("구매일", $purchase)
              dateRow("개봉일", $opened)
              dateRow(
                item.estimated == true
                  && item.expiry_date == expiry.map({ Self.day.string(from: $0) })
                  ? (item.expiry_type == "check" ? "확인 권장일" : "추정 소비기한") : "포장지 소비기한", $expiry,
                future: true)
              if let hint = item.dateHint, item.estimated == true {
                Text("저장된 추정 확인일 · " + (item.check_date ?? hint)).font(.footnote)
              }
              Text(
                "날짜를 모르면 비워 두세요. 일부 냉장 재료만 4°C 이하 보관 기준으로 확인일을 추정해요. 두부는 개봉 후 깨끗한 물에 담아 냉장한 경우에만 해당해요. 추정일은 섭취 가능 여부를 보장하지 않아요."
              ).font(.footnote)
            }
            if !saver.error.isEmpty {
              Text(saver.error).foregroundStyle(.red)
              if saver.conflict {
                Button("최신 재고 불러오기") {
                  model.releaseStock(item.id)
                  Task { await done() }
                }
              } else {
                Button("다시 시도") { saver.change(values) }
              }
            }
          }.disabled(busy).scrollDismissesKeyboard(.interactively)
        } else {
          RecordUsage(model: model, item: savedItem, done: done, busy: $busy)
        }
      }.houseSurface().navigationTitle(item.name).navigationBarTitleDisplayMode(.inline)
        .toolbar {
          ToolbarItem(placement: .cancellationAction) {
            Button("닫기") { dismiss() }.disabled(busy)
          }
          ToolbarItemGroup(placement: .keyboard) {
            Spacer()
            Button("완료") {
              UIApplication.shared.sendAction(
                #selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
            }
          }
        }
    }.interactiveDismissDisabled(busy)
      .onDisappear { saver.endEditing(values) }
      .onChange(of: values) { before, after in
        if before != nil || after != saver.current { saver.change(after) }
      }
      .onChange(of: phase) { if phase != .active { Task { await saver.flush() } } }
      .environment(\.timeZone, Self.day.timeZone)
      .onAppear {
        saver.beginEditing()
        guard !ready else { return }
        let v = saver.current
        if v.unit != "보유분" {
          unit = v.unit
          set(v.quantity)
        }
        purchase = v.purchased_at.flatMap { Self.day.date(from: $0) }
        opened = v.opened_at.flatMap { Self.day.date(from: $0) }
        expiry = v.expiry_date.flatMap { Self.day.date(from: $0) }
        ready = true
      }
  }
  private func set(_ q: Double) {
    guard q > 0 && q <= 999999 else { return }
    raw = q.formatted(
      .number.locale(Locale(identifier: "en_US_POSIX")).grouping(.never).precision(
        .fractionLength(0...3)))
  }
  @ViewBuilder private func dateRow(_ title: String, _ value: Binding<Date?>, future: Bool = false)
    -> some View
  {
    if let date = value.wrappedValue {
      HStack {
        DatePicker(
          title,
          selection: Binding(get: { value.wrappedValue ?? date }, set: { value.wrappedValue = $0 }),
          in: ...(future ? Date.distantFuture : Date()), displayedComponents: .date)
        Button {
          value.wrappedValue = nil
        } label: {
          Image(systemName: "xmark.circle")
        }.buttonStyle(.borderless).accessibilityLabel(title + " 지우기")
      }
    } else {
      Button {
        value.wrappedValue = Date()
      } label: {
        LabeledContent(title, value: "날짜 추가")
      }
    }
  }
}

private struct RecordUsage: View {
  struct Use: Encodable {
    let request_id: UUID
    let lot: UUID
    let amount: Double
  }
  @ObservedObject var model: ChatModel
  let item: FoodHome.Stock
  let done: () async -> Void
  @State private var amount: Double?
  @Binding var busy: Bool
  @State private var errorText = ""
  @State private var retry: Use?
  @State private var confirm = false
  private var value: Double { retry?.amount ?? (item.unit == "보유분" ? item.quantity : amount ?? 0) }
  var body: some View {
    Form {
      if item.unit == "보유분" {
        Text("수량을 모르는 재료예요. 모두 사용한 경우에만 기록해 주세요.")
      } else {
        LabeledContent("남은 수량", value: item.quantity.formatted() + item.displayUnit)
        TextField("사용한 수량", value: $amount, format: .number.grouping(.never)).keyboardType(
          .decimalPad
        ).disabled(retry != nil)
      }
      if amount != nil && (!FoodInput.validQuantity(value) || value > item.quantity) {
        Text("남은 수량 이내에서 소수점 세 자리까지 입력하세요.")
      }
      if !errorText.isEmpty { Text(errorText) }
      Button(retry != nil ? "같은 요청 다시 확인" : "사용 기록") { confirm = true }
        .disabled(busy || !FoodInput.validQuantity(value) || value > item.quantity)
        .confirmationDialog(
          item.unit == "보유분" ? "모두 사용했나요?" : "\(value.formatted())\(item.displayUnit) 사용했나요?",
          isPresented: $confirm, titleVisibility: .visible
        ) {
          Button("확인") { Task { await apply() } }
        }
    }
  }
  private func apply() async {
    guard !busy else { return }
    busy = true
    defer { busy = false }
    let data = retry ?? Use(request_id: UUID(), lot: item.id, amount: value)
    retry = data
    do {
      let _: [String: Double] = try await model.food("food/use", JSONEncoder().encode(data))
      model.releaseStock(item.id)
      await done()
    } catch APIError.http(422) {
      retry = nil
      errorText = "재고와 수량을 확인해 주세요. 소수점 세 자리까지 입력할 수 있어요."
    } catch { errorText = "사용 기록을 확인하지 못했어요. 같은 요청으로 다시 확인해 주세요." }
  }
}

extension ChatModel {
  func stockSnapshot() async throws -> FoodHome {
    let generation = stockChange
    var data: FoodHome = try await food("food")
    if generation != stockChange { data = try await food("food") }
    if generation == stockChange {
      reconcileStock(
        Dictionary(
          uniqueKeysWithValues: data.stock.compactMap { row in row.revision.map { (row.id, $0) } }))
    }
    return data
  }
}

struct StockQuantity: View {
  @ObservedObject var model: ChatModel
  let item: FoodHome.Stock
  var body: some View {
    let writer = model.stockWriters[item.id]
    let unit = writer?.current.unit ?? item.unit
    let quantity = writer?.current.quantity ?? item.quantity
    VStack(alignment: .leading) {
      Text(
        unit == "보유분"
          ? "보유"
          : quantity.formatted() + IngredientUnit.display(item.name, unit, hint: item.unit_hint))
      if let status = writer?.status {
        Text(status).font(.caption2).foregroundStyle(
          writer?.error.isEmpty == true ? Color.secondary : Color.red)
      }
    }
  }
}
