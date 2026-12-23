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
    let location: String?
    let quantity: Double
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
  init(model: ChatModel, initial: FoodPanel) {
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
          ReceiptView(model: model, home: snapshot, pending: snapshot?.pending) {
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
                  NavigationLink("공원 산책 코스") { WalkingView(model: model) }
                }
                Section("보유 재료 · 눌러서 사용 기록") {
                  if home.stock.isEmpty { Text("등록한 재료가 없어요.") }
                  ForEach(home.stock) { x in
                    Button {
                      selected = x
                    } label: {
                      LabeledContent {
                        Text(x.unit == "보유분" ? "보유" : x.quantity.formatted() + x.unit)
                      } label: {
                        Text(x.name)
                        if let location = x.location { Text(location) }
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
      .navigationTitle(page.rawValue).navigationBarTitleDisplayMode(.inline)
      .toolbar { Button("닫기") { dismiss() } }
    }
    .sheet(item: $selected) { x in
      UseStock(model: model, item: x) {
        selected = nil
        await reload()
      }.presentationDetents([.medium])
    }
    .task { await reload() }
  }
  private func reload() async {
    busy = true
    defer { busy = false }
    do {
      let data: FoodHome = try await model.food("food")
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
  struct Use: Encodable {
    let request_id: UUID
    let lot: UUID
    let amount: Double
  }
  @ObservedObject var model: ChatModel
  let item: FoodHome.Stock
  let done: () async -> Void
  @State private var amount: Double?
  @State private var busy = false
  @State private var errorText = ""
  @State private var retry: Use?
  @State private var confirm = false
  private var value: Double { retry?.amount ?? (item.unit == "보유분" ? item.quantity : amount ?? 0) }
  var body: some View {
    NavigationStack {
      Form {
        if item.unit == "보유분" {
          Text("수량을 모르는 재료예요. 모두 사용한 경우에만 기록해 주세요.")
        } else {
          LabeledContent("남은 수량", value: item.quantity.formatted() + item.unit)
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
            item.unit == "보유분" ? "모두 사용했나요?" : "\(value.formatted())\(item.unit) 사용했나요?",
            isPresented: $confirm, titleVisibility: .visible
          ) {
            Button("확인") { Task { await apply() } }
          }
      }.navigationTitle(item.name).navigationBarTitleDisplayMode(.inline)
    }.interactiveDismissDisabled(busy)
  }
  private func apply() async {
    guard !busy else { return }
    busy = true
    defer { busy = false }
    let data = retry ?? Use(request_id: UUID(), lot: item.id, amount: value)
    retry = data
    do {
      let _: [String: Double] = try await model.food("food/use", JSONEncoder().encode(data))
      await done()
    } catch APIError.http(422) {
      retry = nil
      errorText = "재고와 수량을 확인해 주세요. 소수점 세 자리까지 입력할 수 있어요."
    } catch { errorText = "사용 기록을 확인하지 못했어요. 같은 요청으로 다시 확인해 주세요." }
  }
}
