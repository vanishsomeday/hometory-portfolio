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
          ReceiptView(model: model, pending: snapshot?.pending) {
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
                  NavigationLink("이달의 식재료") { MonthlyView(model:model,home:home) }
                  NavigationLink("공원 산책 코스") { WalkingView(model:model) }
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

struct ReceiptLine: Codable, Identifiable {
  var id = UUID()
  var original: String?
  var name: String?
  var quantity: Double?
  var unit: String?
  var amount: Int?
  var food = true
  var stock = true
  var location = "냉장고"
  enum CodingKeys: String, CodingKey {
    case original, name, quantity, unit, amount, food, stock, location
  }
}
struct ReceiptForm: Codable {
  var request_id: UUID?
  var merchant: String?
  var day: String?
  var total: Int?
  var items = [ReceiptLine()]
}
struct ScanState: Decodable {
  let status: String
  let result: ReceiptForm?
}
extension Binding where Value == String? {
  var filled: Binding<String> {
    Binding<String>(get: { wrappedValue ?? "" }, set: { wrappedValue = $0 })
  }
}

struct ReceiptView: View {
  @ObservedObject var model: ChatModel
  let pending: UUID?
  let saved: () async -> Void
  @State private var photo: PhotosPickerItem?
  @State private var jpeg: Data?
  @State private var camera = false
  @State private var key = UUID()
  @State private var job: UUID?
  @State private var form = ReceiptForm()
  @State private var editing = false
  @State private var working = false
  @State private var issue = ""
  @State private var confirm = false
  @State private var discard = false
  @State private var frozen: Data?
  private var sum: Int { form.items.reduce(0) { $0 + min(max($1.amount ?? 0, 0), 999_999_999) } }
  private var valid: Bool {
    guard let total = form.total, sum == total, !form.items.isEmpty,
      !(form.merchant ?? "").trimmingCharacters(in: .whitespaces).isEmpty, !(form.day ?? "").isEmpty
    else { return false }
    return form.items.allSatisfy {
      !($0.name ?? "").isEmpty && !($0.unit ?? "").isEmpty && ($0.amount ?? -1) >= 0
        && ($0.quantity ?? 0) > 0
    }
  }
  var body: some View {
    Form {
      if !issue.isEmpty { Text(issue).foregroundStyle(.red) }
      if working { ProgressView("확인 중…") }
      if editing {
        editor
      } else if let id = job ?? pending {
        Section("분석 중이거나 확인할 영수증이 있어요") {
          Button("결과 불러오기") { Task { await recover(id) } }
          Button("이 영수증 그만 보기", role: .destructive) { discard = true }
            .confirmationDialog("이 영수증을 목록에서 제외할까요?", isPresented: $discard) {
              Button("제외", role: .destructive) { Task { await dismissJob(id) } }
            }
        }
      } else {
        Section {
          Button {
            Task { await openCamera() }
          } label: {
            Label("영수증 촬영", systemImage: "camera")
          }
          PhotosPicker(selection: $photo, matching: .images) {
            Label("사진 선택", systemImage: "photo")
          }
          if let jpeg, let ui = UIImage(data: jpeg) {
            Image(uiImage: ui).resizable().scaledToFit().frame(maxHeight: 210)
            Text("개인정보와 카드번호를 가려 주세요. 분석을 누르면 사진을 서버와 OpenAI로 보냅니다.")
              .font(.footnote)
            Button("AI로 분석하기") { Task { await upload(jpeg) } }
          }
        } footer: {
          Text("분석만으로 지출이나 재고가 등록되지 않습니다.")
        }
        Button("직접 입력하기") {
          let formatter = DateFormatter()
          formatter.locale = Locale(identifier: "en_US_POSIX")
          formatter.timeZone = TimeZone(identifier: "Asia/Seoul")
          formatter.dateFormat = "yyyy-MM-dd"
          form = ReceiptForm(request_id: UUID(), day: formatter.string(from: Date()))
          editing = true
          issue = ""
        }
      }
    }
    .disabled(working)
    .scrollDismissesKeyboard(.interactively)
    .task(id: photo) {
      guard let photo else { return }
      do {
        guard let data = try await photo.loadTransferable(type: Data.self),
          let image = UIImage(data: data)
        else { throw APIError.invalid }
        select(image)
      } catch { issue = "사진을 열 수 없어요." }
    }
    .fullScreenCover(isPresented: $camera) {
      ReceiptCamera { image in
        camera = false
        if let image { select(image) }
      }.ignoresSafeArea()
    }
  }

  @ViewBuilder private var editor: some View {
    Group {
      Section("결제 정보") {
        TextField("상호", text: $form.merchant.filled)
        TextField("구매일 YYYY-MM-DD", text: $form.day.filled)
        LabeledContent("결제액") {
          TextField("총 결제액 (원)", value: $form.total, format: .number.grouping(.never)).keyboardType(
            .numberPad)
        }
      }
      ForEach($form.items) { $line in
        Section {
          if let original = line.original { Text("원문 · " + original).font(.caption) }
          TextField("품목명", text: $line.name.filled)
          HStack {
            TextField("수량", value: $line.quantity, format: .number.grouping(.never)).keyboardType(
              .decimalPad)
            TextField("단위", text: $line.unit.filled)
          }
          LabeledContent("품목 금액") {
            TextField("할인 후 합계 (원)", value: $line.amount, format: .number.grouping(.never))
              .keyboardType(.numberPad)
          }
          if line.food {
            NavigationLink("소매 시세 비교") { MarketView(model:model,line:line,day:form.day ?? "") }
          }
          Toggle("식비로 계산", isOn: $line.food)
          Toggle("재고에 등록", isOn: $line.stock)
          if line.stock { TextField("보관 장소", text: $line.location) }
          Button("품목 삭제", role: .destructive) {
            let removed = line.id
            form.items.removeAll { $0.id == removed }
          }
        }
      }
      if form.items.count < 30 { Button("품목 추가") { form.items.append(ReceiptLine()) } }
    }.disabled(frozen != nil)
    Section {
      LabeledContent("품목 합계", value: "\(sum.formatted())원")
      if !valid { Text("빈칸을 채우고 품목 합계와 결제액을 맞춰 주세요.").font(.footnote) }
      Button(frozen == nil ? "확인 후 저장" : "같은 요청으로 저장 확인") { confirm = true }
        .disabled(!valid)
        .confirmationDialog(
          "\(sum.formatted())원 지출과 선택한 재고를 등록할까요?", isPresented: $confirm, titleVisibility: .visible
        ) {
          Button("등록") { Task { await commit() } }
        }
    }
  }
  private func openCamera() async {
    guard UIImagePickerController.isSourceTypeAvailable(.camera),
      await AVCaptureDevice.requestAccess(for: .video)
    else {
      issue = "카메라 권한을 확인하거나 사진을 선택해 주세요."
      return
    }
    camera = true
  }
  private func select(_ image: UIImage) {
    let scale = min(1, 1800 / max(image.size.width, image.size.height))
    let format = UIGraphicsImageRendererFormat()
    format.scale = 1
    let size = CGSize(width: image.size.width * scale, height: image.size.height * scale)
    let data = UIGraphicsImageRenderer(size: size, format: format).jpegData(
      withCompressionQuality: 0.78
    ) { _ in image.draw(in: CGRect(origin: .zero, size: size)) }
    key = UUID()
    jpeg = data.count <= 2_100_000 ? data : nil
    issue = jpeg == nil ? "사진 크기를 줄여 주세요." : ""
  }
  private func upload(_ data: Data) async {
    guard !working else { return }
    working = true
    issue = ""
    do {
      let _: ScanState = try await model.food(
        "receipts",
        JSONEncoder().encode(["request_id": key.uuidString, "jpeg": data.base64EncodedString()]))
      jpeg = nil
      working = false
      await recover(key)
    } catch {
      working = false
      issue = error.localizedDescription
    }
  }
  private func recover(_ id: UUID) async {
    guard !working else { return }
    job = id
    working = true
    defer { working = false }
    issue = ""
    do {
      for _ in 0..<32 {
        let result: ScanState = try await model.food("receipts/" + id.uuidString)
        if var payload = result.result {
          payload.request_id = id
          form = payload
          editing = true
          return
        }
        if result.status == "failed" {
          issue = "판독하지 못했어요. 목록에서 제외한 뒤 다시 촬영하거나 직접 입력해 주세요."
          return
        }
        try await Task.sleep(for: .seconds(2))
      }
      issue = "아직 처리 중이에요. 잠시 뒤 다시 확인해 주세요."
    } catch { issue = error.localizedDescription }
  }
  private func dismissJob(_ id: UUID) async {
    working = true
    defer { working = false }
    do {
      let _: [String: Bool] = try await model.food(
        "receipts/" + id.uuidString + "/dismiss", Data("{}".utf8))
      await saved()
    } catch { issue = error.localizedDescription }
  }
  private func commit() async {
    guard !working, valid else { return }
    working = true
    defer { working = false }
    do {
      let payload = try frozen ?? JSONEncoder().encode(form)
      frozen = payload
      let _: [String: String] = try await model.food("receipts/confirm", payload)
      await saved()
    } catch APIError.http(422) {
      frozen = nil
      issue = "날짜 형식과 금액, 수량을 확인해 주세요."
    } catch { issue = "저장 결과를 확인하지 못했어요. 내 살림을 확인하거나 같은 요청으로 다시 확인해 주세요." }
  }
}

struct ReceiptCamera: UIViewControllerRepresentable {
  let completion: (UIImage?) -> Void
  func makeCoordinator() -> Coordinator { Coordinator(completion) }
  func makeUIViewController(context: Context) -> UIImagePickerController {
    let picker = UIImagePickerController()
    picker.sourceType = .camera
    picker.delegate = context.coordinator
    return picker
  }
  func updateUIViewController(_ uiViewController: UIImagePickerController, context: Context) {}
  final class Coordinator: NSObject, UINavigationControllerDelegate, UIImagePickerControllerDelegate
  {
    let completion: (UIImage?) -> Void
    init(_ completion: @escaping (UIImage?) -> Void) { self.completion = completion }
    func imagePickerControllerDidCancel(_ picker: UIImagePickerController) { completion(nil) }
    func imagePickerController(
      _ picker: UIImagePickerController,
      didFinishPickingMediaWithInfo info: [UIImagePickerController.InfoKey: Any]
    ) { completion(info[.originalImage] as? UIImage) }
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
        if !errorText.isEmpty { Text(errorText) }
        Button(retry != nil ? "같은 요청 다시 확인" : "사용 기록") { confirm = true }
          .disabled(busy || value <= 0 || value > item.quantity)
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
