import AVFoundation
import PhotosUI
import SwiftUI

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
  let home: FoodHome?
  let pending: UUID?
  @State private var completed: UUID?
  @State private var completedPending: UUID?
  private var activePending: UUID? { completedPending == pending ? nil : pending }
  var busyState: Binding<Bool> = .constant(false)
  let saved: () async -> Void
  @State private var photo: PhotosPickerItem?
  @State private var jpeg: Data?
  @State private var camera = false
  @State private var key = UUID()
  @State private var job: UUID?
  @State private var form = ReceiptForm()
  private enum Stage: Int { case input, summary, editing, review, saved }
  @State private var stage: Stage = .input
  @State private var working = false
  @State private var issue = ""
  @State private var inputKind = 0
  @State private var reviewStock: StockReviewRequest?
  @State private var balance: FoodHome?
  @State private var discard = false
  @State private var frozen: Data?
  private struct EstimateInput: Hashable, Encodable {
    let name: String
    let location: String
  }
  @FocusState private var typingIngredient: Bool
  @State private var requested: Set<EstimateInput> = []
  @State private var fetchingDates = false
  private var inputs: [EstimateInput] {
    guard job == nil, activePending == nil, frozen == nil, !typingIngredient,
      stage == .editing || stage == .review
    else { return [] }
    return form.items.compactMap { line in
      guard line.stock, line.expiry_type == "check", let name = line.name, !name.isEmpty,
        name.count <= 80
      else { return nil }
      return EstimateInput(name: name, location: line.location)
    }
  }

  private func fillUnknownDates() async {
    let batch = inputs.filter { !requested.contains($0) }
    guard !batch.isEmpty else { return }
    do { try await Task.sleep(for: .milliseconds(350)) } catch { return }
    requested.formUnion(batch)
    fetchingDates = true
    defer { fetchingDates = false }
    struct Result: Decodable { let days: [Int] }
    do {
      let result: Result = try await model.food("food/estimates", JSONEncoder().encode(batch))
      guard frozen == nil, result.days.count == batch.count else { return }
      for index in form.items.indices {
        let row = form.items[index]
        guard row.stock, row.expiry_type == "check",
          let match = batch.firstIndex(
            of: EstimateInput(name: row.name ?? "", location: row.location))
        else { continue }
        form.items[index].updateEstimate(modelDays: result.days[match])
      }
    } catch { if Task.isCancelled { requested.subtract(batch) } }
  }
  private var sum: Int { form.items.reduce(0) { $0 + min(max($1.amount ?? 0, 0), 999_999_999) } }
  private var validation: String? {
    func nameValid(_ name: String?) -> Bool {
      (1...80).contains(
        (name ?? "").trimmingCharacters(in: .whitespacesAndNewlines).unicodeScalars.count)
    }
    guard nameValid(form.merchant) else { return "상호를 1~80자로 입력하세요." }
    guard FoodInput.validDay(form.day ?? "") else { return "구매일을 YYYY-MM-DD 형식의 실제 날짜로 입력하세요." }
    guard !form.items.isEmpty else { return "품목을 추가하세요." }
    for (i, item) in form.items.enumerated() {
      let n = "\(i+1)번째 품목"
      guard nameValid(item.name), nameValid(item.unit) else { return n + "의 이름과 단위를 1~80자로 입력하세요." }
      guard item.location.unicodeScalars.count <= 30 else { return n + "의 보관 장소를 30자 이내로 입력하세요." }
      guard FoodInput.validQuantity(item.quantity ?? 0) else {
        return n + "의 수량은 0.001~999,999 사이, 소수점 세 자리까지 입력하세요."
      }
      guard (0...999_999_999).contains(item.amount ?? -1) else { return n + "의 금액을 확인하세요." }
    }
    guard let total = form.total, (0...999_999_999).contains(total), sum == total else {
      return "품목 합계와 총 결제액을 확인하세요."
    }
    return nil
  }
  private var valid: Bool { validation == nil }
  private var choosingInput: Bool {
    stage == .input && job == nil && activePending == nil
  }

  @ViewBuilder private var statusRows: some View {
    if !issue.isEmpty { Text(issue).foregroundStyle(.red) }
    if working { ProgressView("확인 중…") }
    if fetchingDates { ProgressView("소비기한 추정 중…").font(.caption) }
  }

  @ViewBuilder private var content: some View {
    if choosingInput {
      ScrollView {
        VStack(alignment: .leading, spacing: 14) {
          statusRows
          Text("무엇으로 재료를 추가할까요?").font(.headline).foregroundStyle(Color.inkOrange)
          Text("사진을 찍거나 직접 입력해 기록할 수 있어요.").font(.footnote).foregroundStyle(.secondary)
          Text("입력 유형").font(.headline).padding(.top, 16)
          HStack(spacing: 9) {
            kind(0, "ScanSlip", "영수증", "지출과 식재료를\n함께 기록")
            kind(1, "DiaryFridge", "냉장고 사진", "재료를 찾아\n수량 확인")
            kind(2, "ScanPhoto", "포장지 사진", "제품명과\n소비기한 확인")
          }
          Text("사진 가져오기").font(.headline).padding(.top, 16)
          HStack {
            PhotosPicker(selection: $photo, matching: .images) {
              photoLabel("ScanPhoto", "앨범에서 선택")
            }
            Button {
              Task { await openCamera() }
            } label: {
              photoLabel("ScanCamera", "사진 촬영")
            }
          }
          HStack {
            Image("ScanInfo").resizable().frame(width: 14, height: 14)
            Text(
              inputKind == 0
                ? "사진 없이도 품목과 금액을 직접 입력할 수 있어요." : "분석 시 사진을 서버와 OpenAI에 전송해요. 개인정보는 가려 주세요."
            ).font(.caption).foregroundStyle(.secondary)
          }
          if let previewData = jpeg {
            preview
            if inputKind == 0 {
              Text("개인정보와 카드번호를 가려 주세요. 분석을 누르면 사진을 서버와 OpenAI로 보냅니다.").font(.footnote)
              Button {
                Task { await upload(previewData) }
              } label: {
                Text("AI로 분석하기").houseAction()
              }
            } else {
              Button("AI로 재료 확인") { Task { await inspect(previewData) } }.houseAction()
              Text("현재 냉장노트").bold()
              ForEach((balance ?? home)?.stock ?? []) { row in
                LabeledContent(
                  row.name, value: row.unit == "보유분" ? "보유" : row.quantity.formatted() + row.unit)
              }
            }
            Button("사진 지우기") {
              jpeg = nil
              photo = nil
            }.font(.footnote)
          }
        }
        .buttonStyle(.plain)
        .padding(.horizontal, 16)
        .padding(.vertical, 32)
      }
    } else {
      Form {
        statusRows
        if stage == .saved {
          success
        } else if stage == .review {
          review
        } else if stage == .summary {
          scanSummary
        } else if stage == .editing {
          editor
        } else if let id = job ?? activePending {
          Section("분석 중이거나 확인할 영수증이 있어요") {
            Button("결과 불러오기") { Task { await recover(id) } }
            Button("이 영수증 그만 보기", role: .destructive) { discard = true }
              .confirmationDialog("이 영수증을 목록에서 제외할까요?", isPresented: $discard) {
                Button("제외", role: .destructive) { Task { await dismissJob(id) } }
              }
          }
        }
      }
    }
  }

  var body: some View {
    content.safeAreaInset(edge: .top, spacing: 0) {
      if stage != .saved {
        HStack(spacing: 0) {
          ForEach(0..<4, id: \.self) { index in
            if index > 0 {
              Rectangle().fill(index <= stage.rawValue ? Color.apricot : Color.gray.opacity(0.3))
                .frame(width: 40, height: 2)
            }
            Circle().fill(index <= stage.rawValue ? Color.apricot : Color.gray.opacity(0.3)).frame(
              width: 12, height: 12)
          }
        }.padding(.vertical, 12).frame(maxWidth: .infinity).background(Color.paper)
          .accessibilityElement(children: .ignore).accessibilityLabel("4단계 중 \(stage.rawValue+1)단계")
      }
    }
    .sheet(item: $reviewStock) { request in
      StockReview(model: model, request: request) { Task { await saved() } }
    }
    .task(id: inputs) { await fillUnknownDates() }
    .safeAreaInset(edge: .bottom) {
      if choosingInput {
        HStack(spacing: 10) {
          Button {
            Task { await saved() }
          } label: {
            Text("냉장노트 목록").houseAction(primary: false)
          }
          Button {
            let formatter = DateFormatter()
            formatter.locale = Locale(identifier: "en_US_POSIX")
            formatter.timeZone = TimeZone(identifier: "Asia/Seoul")
            formatter.dateFormat = "yyyy-MM-dd"
            form = ReceiptForm(request_id: UUID(), day: formatter.string(from: Date()))
            stage = .editing
            issue = ""
          } label: {
            Text("직접 입력").font(.headline).frame(maxWidth: .infinity, minHeight: 51).foregroundStyle(
              .white
            ).background(Color.black, in: RoundedRectangle(cornerRadius: 9))
          }
        }.buttonStyle(.plain).padding(.horizontal, 20).padding(.vertical, 10).background(
          Color.paper)
      }
    }
    .scrollContentBackground(.hidden).background(Color.paper)
    .id(stage)
    .disabled(working)
    .interactiveDismissDisabled(working)
    .onChange(of: working) { busyState.wrappedValue = working }
    .onDisappear { busyState.wrappedValue = false }
    .scrollDismissesKeyboard(.interactively)
    .task(id: photo) {
      guard let photo else { return }
      do {
        guard let data = try await photo.loadTransferable(type: Data.self),
          let image = UIImage(data: data)
        else { throw APIError.invalid }
        guard !Task.isCancelled, self.photo == photo else { return }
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
    VStack(alignment: .leading, spacing: 10) {
      Text("영수증 확인").font(.title3.bold()).foregroundStyle(Color.inkOrange)
      Text("수량과 할인 후 결제 금액을 확인하세요. 기한 추정이 필요한 직접 입력 품목은 이름과 보관 장소만 AI에 전달됩니다.").font(.footnote)
      preview
    }.listRowBackground(Color.clear).listRowInsets(EdgeInsets())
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
          TextField("품목명", text: $line.name.filled).focused($typingIngredient)
            .onChange(of: line.name) { line.updateEstimate() }
            .onChange(of: line.location) { line.updateEstimate() }
            .onChange(of: line.stock) { line.updateEstimate() }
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
            NavigationLink("소매 시세 비교") { MarketView(model: model, line: line, day: form.day ?? "") }
          }
          Toggle("식비로 계산", isOn: $line.food)
          Toggle("재고에 등록", isOn: $line.stock)
          if line.stock {
            TextField("보관 장소", text: $line.location).focused($typingIngredient)
            expiryField($line)
          }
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
      if let validation { Text(validation).font(.footnote) }
      Button(frozen == nil ? "품목과 금액 확인" : "같은 요청으로 저장 확인") {
        typingIngredient = false
        stage = .review
      }
      .disabled(!valid)
    }
  }

  private func kind(_ id: Int, _ icon: String, _ title: String, _ caption: String) -> some View {
    Button {
      if inputKind != id {
        inputKind = id
        jpeg = nil
        photo = nil
        issue = ""
      }
    } label: {
      VStack(spacing: 8) {
        Image(icon).resizable().scaledToFit().frame(width: 18, height: 18)
        Text(title).font(.subheadline.bold()).lineLimit(1).minimumScaleFactor(0.7)
        Text(caption).font(.footnote).fixedSize(horizontal: false, vertical: true)
          .multilineTextAlignment(
            .center)
      }.padding(.horizontal, 3).frame(maxWidth: .infinity, minHeight: 124)
        .foregroundStyle(Color.primary)
        .background(inputKind == id ? Color.apricot : .white, in: RoundedRectangle(cornerRadius: 9))
        .shadow(color: .apricot.opacity(0.2), radius: 5, y: 2)
    }.accessibilityAddTraits(inputKind == id ? .isSelected : [])
  }
  private func photoLabel(_ icon: String, _ title: String) -> some View {
    HStack {
      Image(icon).resizable().scaledToFit().frame(width: 16, height: 16)
      Text(title).font(.caption.bold())
    }
    .frame(maxWidth: .infinity, minHeight: 47).background(
      .white, in: RoundedRectangle(cornerRadius: 9)
    ).shadow(color: .sky.opacity(0.25), radius: 5, y: 2)
  }
  @ViewBuilder private var preview: some View {
    if let jpeg, let ui = UIImage(data: jpeg) {
      Image(uiImage: ui).resizable().scaledToFit().frame(maxWidth: .infinity, maxHeight: 245)
        .overlay(
          RoundedRectangle(cornerRadius: 10).stroke(
            Color.apricot, style: StrokeStyle(lineWidth: 1, dash: [4, 4])))
    }
  }
  private var stockItems: [ReceiptLine] { form.items.filter(\.stock) }
  private var spend: Int { form.items.filter(\.food).reduce(0) { $0 + ($1.amount ?? 0) } }
  private var thisWeek: Bool {
    var c = Calendar(identifier: .iso8601)
    c.timeZone = TimeZone(identifier: "Asia/Seoul")!
    let formatter = DateFormatter()
    formatter.locale = Locale(identifier: "en_US_POSIX")
    formatter.timeZone = c.timeZone
    formatter.dateFormat = "yyyy-MM-dd"
    guard let date = formatter.date(from: form.day ?? "") else { return false }
    return c.isDate(date, equalTo: Date(), toGranularity: .weekOfYear)
  }
  @ViewBuilder private func expiryField(_ binding: Binding<ReceiptLine>) -> some View {
    let line = binding.wrappedValue
    if let raw = line.expiry_date, let date = ReceiptLine.day.date(from: raw) {
      DatePicker(
        line.expiryTitle,
        selection: Binding(get: { date }, set: { binding.wrappedValue.overrideDate($0) }),
        displayedComponents: .date
      )
      .environment(\.timeZone, ReceiptLine.day.timeZone)
      if line.expiry_type == "label" {
        Button("자동 추정으로 되돌리기") { binding.wrappedValue.resetEstimate() }.buttonStyle(.borderless)
          .font(.caption)
      } else {
        Text(
          line.expiry_type == "check"
            ? "기한을 판단하기 어려워 오늘 확인하도록 표시했어요. 포장지 날짜로 바꿔 주세요."
            : "오늘 기준 추정치예요. 포장에 표시된 날짜와 보관 상태를 확인해 주세요."
        ).font(.caption).foregroundStyle(.secondary)
      }
    }
  }
  @ViewBuilder private var review: some View {
    Section {
      Text(stockItems.isEmpty ? "지출을 저장할까요?" : "두 곳에 함께 저장할까요?").font(.title3.bold())
        .foregroundStyle(Color.inkOrange)
      Text("저장 전에는 기록이 바뀌지 않아요.").font(.footnote)
    }.listRowBackground(Color.clear)
    if !stockItems.isEmpty {
      Section("냉장노트 · 재료 \(stockItems.count)건 추가") {
        ForEach($form.items) { $line in
          if line.stock {
            LabeledContent(
              line.name ?? "", value: (line.quantity ?? 0).formatted() + (line.unit ?? ""))
            expiryField($line).disabled(frozen != nil)
          }
        }
      }
    }
    Section("살림지갑 · 지출 1건 추가") {
      LabeledContent("결제액", value: "\(sum.formatted())원")
      if thisWeek, let home = balance ?? home, let weekly = home.preferences.weekly {
        let left = weekly - home.spent
        LabeledContent("예상 잔액", value: "\(left.formatted()) → \((left-spend).formatted())원")
          .foregroundStyle(Color.inkOrange)
      }
    }
    VStack(spacing: 6) {
      Image("ScanInfo").resizable().frame(width: 14, height: 14)
      Text("저장 중에는 다시 누를 수 없어요.\n실패하면 두 기록 모두 바뀌지 않아요.").font(.caption).multilineTextAlignment(
        .center
      ).foregroundStyle(.secondary)
    }.frame(maxWidth: .infinity).listRowBackground(Color.clear)
    HStack {
      Button("내용 수정") { stage = .editing }.houseAction(primary: false).disabled(frozen != nil)
      Button(frozen != nil ? "저장 확인" : stockItems.isEmpty ? "지출 저장" : "함께 저장") {
        Task { await commit() }
      }.houseAction()
    }.buttonStyle(.plain).listRowBackground(Color.clear).listRowInsets(EdgeInsets())
  }
  @ViewBuilder private var scanSummary: some View {
    Section {
      Text("영수증 확인").font(.title3.bold()).foregroundStyle(Color.inkOrange)
      Text("촬영한 영수증 원본과 비교해 수량과 금액을 수정하세요.").font(.footnote)
      preview
    }.listRowBackground(Color.clear)
    Section("인식된 품목") {
      ForEach(form.items) { line in
        LabeledContent {
          Text((line.quantity?.formatted() ?? "?") + (line.unit ?? ""))
        } label: {
          Text(line.name ?? "이름 확인 필요")
          if line.stock, let day = line.expiry_date {
            Text(line.expiryTitle + " · " + day).font(.caption)
          }
          Text(line.amount.map { "\($0.formatted())원" } ?? "금액 확인 필요")
        }
      }
      LabeledContent("합계", value: "\(sum.formatted())원").foregroundStyle(Color.inkOrange)
    }
    Text(valid ? "아직 기록에 반영되지 않았어요." : "빈칸이나 금액을 먼저 수정하세요.").font(.footnote).listRowBackground(
      Color.clear)
    HStack {
      Button {
        stage = .editing
      } label: {
        Text("내용 수정").houseAction(primary: false)
      }
      Button {
        stage = .review
      } label: {
        Text("\(sum.formatted())원 확인").houseAction()
      }.disabled(!valid).opacity(valid ? 1 : 0.45)
    }.buttonStyle(.plain).listRowBackground(Color.clear).listRowInsets(EdgeInsets())
  }
  @ViewBuilder private var success: some View {
    VStack(spacing: 12) {
      ToriPortrait(done: true)
      Text("반영 완료").font(.title3.bold()).foregroundStyle(Color.inkOrange)
      Text("같은 영수증은 한 번만 반영돼요.").font(.footnote)
    }.frame(maxWidth: .infinity).listRowBackground(Color.clear)
    if !stockItems.isEmpty {
      Section("냉장노트에 추가됨") {
        ForEach(stockItems) { line in
          LabeledContent(
            line.name ?? "", value: (line.quantity ?? 0).formatted() + (line.unit ?? ""))
        }
      }
    }
    Section("살림지갑") {
      if let balance, let weekly = balance.preferences.weekly {
        VStack(alignment: .leading, spacing: 8) {
          Text("이번 주 남은 식비").font(.subheadline.bold())
          Text("\((weekly-balance.spent).formatted())원").font(.title.bold())
          Text("예산 \(weekly.formatted())원 − 지출 \(balance.spent.formatted())원").font(.footnote)
            .foregroundStyle(.secondary)
        }
      } else {
        LabeledContent("지출", value: "\(sum.formatted())원")
      }
    }
    VStack(spacing: 10) {
      Button {
        completedPending = pending
        job = nil
        key = UUID()
        form = ReceiptForm()
        photo = nil
        jpeg = nil
        frozen = nil
        issue = ""
        inputKind = 0
        requested.removeAll()
        typingIngredient = false
        stage = .input
      } label: {
        Text("계속 추가하기").houseAction()
      }
      Button {
        Task { await saved() }
      } label: {
        Text("냉장노트 보기").houseAction(primary: false)
      }
    }.buttonStyle(.plain).listRowInsets(EdgeInsets()).listRowBackground(Color.clear)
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
    key = UUID()
    jpeg = PhotoEncoder.encode(image)
    issue = jpeg == nil ? "사진 크기를 줄여 주세요." : ""
  }
  private func inspect(_ data: Data) async {
    guard !working else { return }
    working = true
    issue = ""
    defer { working = false }
    struct Result: Decodable { let items: [StockSuggestion] }
    do {
      let result: Result = try await model.food(
        "photos/inspect",
        JSONEncoder().encode([
          "kind": inputKind == 1 ? "fridge" : "package", "jpeg": data.base64EncodedString(),
        ]))
      guard !result.items.isEmpty else {
        issue = "식재료를 찾지 못했어요."
        return
      }
      reviewStock = StockReviewRequest(
        id: key, title: "사진에서 찾은 새 재료 · 이미 등록된 품목은 제외하세요.", suggestions: result.items)
    } catch { issue = error.localizedDescription }
  }
  private func upload(_ data: Data) async {
    guard !working else { return }
    working = true
    issue = ""
    do {
      let _: ScanState = try await model.food(
        "receipts",
        JSONEncoder().encode(["request_id": key.uuidString, "jpeg": data.base64EncodedString()]))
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
          for index in payload.items.indices {
            payload.items[index].updateEstimate(modelDays: payload.items[index].storage_days)
          }
          form = payload
          stage = .summary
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
      stage = .saved
      jpeg = nil
      let receipt = form.request_id
      completed = receipt
      Task {
        let fresh: FoodHome? = try? await model.food("food")
        if completed == receipt { balance = fresh }
      }
    } catch APIError.http(422) {
      frozen = nil
      stage = .editing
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
