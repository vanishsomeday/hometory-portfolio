import AVFoundation
import PhotosUI
import SwiftUI
import UniformTypeIdentifiers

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
  var busyState: Binding<Bool> = .constant(false)
  var expenseDraft: Card.ExpenseDraft? = nil
  var chatRequest: UUID? = nil
  let saved: () async -> Void
  @State private var photo: PhotosPickerItem?
  @State private var jpeg: Data?
  @State private var camera = false
  @State private var files = false
  @State private var package = false
  @State private var reminders = false
  @State private var savedTransaction: UUID?
  @State private var expense: ExpenseRecord?
  @State private var expenseDate = Date()
  @State private var requestedLots: Set<UUID>?
  @State private var previousDetails: [ReceiptLine]?

  @State private var dateLine: ReceiptLine?
  private let accent = Color.apricot

  @State private var key = UUID()
  @State private var job: UUID?
  @State private var skipPending = false
  private var activePending: UUID? { skipPending ? nil : pending }
  @State private var form = ReceiptForm()
  private enum Stage: Int { case input, summary, details, review, saved, editing }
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
      stage == .editing || stage == .details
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
        VStack(alignment: .leading, spacing: 10) {
          statusRows
          heading("무엇으로 재료를 추가할까요?", "사진을 찍거나 직접 입력해 기록할 수 있어요.")
          Text("촬영 유형").font(.system(size: 18, weight: .bold)).padding(.top, 40)
          HStack(spacing: 10) {
            kind(0, "EntrySlip", "영수증 촬영", "지출과 식재료를\n함께 기록")
            kind(1, "EntryFridge", "냉장고 촬영", "기존 재고와 비교해\n수량 확인")
          }
          Text("사진 가져오기").font(.system(size: 18, weight: .bold)).padding(.top, 20)
          HStack(spacing: 10) {
            PhotosPicker(selection: $photo, matching: .images) {
              photoLabel("EntryPhoto", "앨범에서 선택")
            }
            Button {
              files = true
            } label: {
              photoLabel("EntryFolder", "파일에서 선택")
            }
          }
          if inputKind == 1 {
            Toggle("포장지에서 제품명과 소비기한 읽기", isOn: $package).tint(accent).font(.subheadline)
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
              Text("분석하면 서버와 OpenAI에 사진을 보내요. 개인정보를 가려 주세요.").font(.footnote)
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
        .padding(.horizontal, 22)
        .padding(.vertical, 8)
      }
    } else if [.summary, .review, .details, .saved].contains(stage) {
      ScrollView {
        VStack(alignment: .leading, spacing: 0) {
          statusRows
          switch stage {
          case .summary: scanSummary
          case .review: review
          case .details: details.onAppear { previousDetails = form.items }
          default: success
          }
        }.frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 22).padding(
          .vertical, 8)
      }.buttonStyle(.plain)
    } else {
      Form {
        statusRows
        if stage == .editing {
          editor
        } else if let id = job ?? activePending {
          Section("분석 중이거나 확인할 영수증이 있어요") {
            Button("새 영수증 등록") {
              skipPending = true
              job = nil
              key = UUID()
              jpeg = nil
              photo = nil
              issue = ""
            }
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
        let current = stage == .editing ? 1 : stage.rawValue
        HStack(spacing: 0) {
          ForEach(0..<4, id: \.self) { index in
            if index > 0 {
              if index <= current || index == 1 {
                Rectangle().fill(accent).frame(width: 42, height: 1.5)
              } else {
                Image("EntryDash").resizable().frame(width: 42, height: 1.5)
              }
            }
            if index <= current {
              Image("EntryDot").resizable().frame(width: 44, height: 44).frame(
                width: 14, height: 14)
            } else {
              Image("EntryInactive").resizable().frame(width: 14, height: 14)
            }
          }
        }.frame(maxWidth: .infinity).frame(height: 42).background(Color.paper)
          .accessibilityElement(children: .ignore).accessibilityLabel("4단계 중 \(current+1)단계")
      }
    }
    .fileImporter(isPresented: $files, allowedContentTypes: [.image]) { result in
      do {
        let url = try result.get()
        let access = url.startAccessingSecurityScopedResource()
        defer { if access { url.stopAccessingSecurityScopedResource() } }
        guard let image = UIImage(contentsOfFile: url.path) else { throw APIError.invalid }
        photo = nil
        select(image)
      } catch { issue = "이미지 파일을 열 수 없어요." }
    }
    .sheet(item: $expense) { item in
      ExpenseEdit(model: model, item: item) { updated in
        expenseDate = ReceiptLine.day.date(from: updated.day) ?? expenseDate
        form.total = updated.total
        Task { balance = try? await model.stockSnapshot() }
      }
    }
    .sheet(item: $dateLine) { line in
      ReceiptCalendar(line: line) { date in
        guard let i = form.items.firstIndex(where: { $0.id == line.id }) else { return }
        if let date {
          form.items[i].overrideDate(date)
        } else if form.items[i].expiry_type == "label" {
          form.items[i].resetEstimate()
        }
      }
    }
    .sheet(item: $reviewStock) { request in
      StockReview(model: model, request: request) { Task { await saved() } }
    }
    .onAppear {
      guard choosingInput, let draft = expenseDraft, let chatRequest else { return }
      let item = ReceiptLine(name: draft.name, quantity: 1, unit: "건", amount: draft.amount,
        food: draft.food, stock: false, location: "")
      form = ReceiptForm(request_id: chatRequest, merchant: draft.name, day: draft.day,
        total: draft.amount, items: [item])
      stage = .editing
    }
    .task(id: inputs) { await fillUnknownDates() }
    .safeAreaInset(edge: .bottom, spacing: 0) {
      if [.summary, .review, .saved, .details].contains(stage) {
        footer
      } else if choosingInput {
        HStack(spacing: 10) {
          Button {
            Task { await saved() }
          } label: {
            Text("냉장노트 목록").receiptAction(false)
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
            Text("직접 입력").font(.system(size: 15, weight: .bold)).frame(
              maxWidth: .infinity, minHeight: 51
            ).foregroundStyle(
              .white
            ).background(Color(white: 0.114), in: RoundedRectangle(cornerRadius: 9))
          }
        }.buttonStyle(.plain).padding(.horizontal, 22).padding(.vertical, 5).background(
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
            .onChange(of: line.name) {
              if line.unit == "모" { line.unit = IngredientUnit.review(line.name, line.unit) }
              line.updateEstimate()
            }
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
        stage = frozen != nil || stockItems.isEmpty ? .review : .details
      }
      .disabled(!valid)
    }
  }

  private func kind(_ id: Int, _ icon: String, _ title: String, _ caption: String) -> some View {
    Button {
      if inputKind != id {
        package = false
        inputKind = id
        jpeg = nil
        photo = nil
        issue = ""
      }
      Task { await openCamera() }
    } label: {
      VStack(spacing: 6) {
        Image(icon).resizable().scaledToFit().frame(
          width: id == 0 ? 20 : 19, height: id == 0 ? 17 : 19)
        Text(title).font(.system(size: 15, weight: .bold)).lineLimit(1).minimumScaleFactor(0.7)
        Text(caption).font(.system(size: 13)).padding(.top, 6).fixedSize(
          horizontal: false, vertical: true
        )
        .multilineTextAlignment(
          .center)
      }.padding(.horizontal, 3).frame(maxWidth: .infinity, minHeight: 124)
        .foregroundStyle(inputKind == id ? Color.white : Color.black)
        .background(inputKind == id ? accent : .white, in: RoundedRectangle(cornerRadius: 9))
        .shadow(color: .apricot.opacity(inputKind == id ? 0 : 0.3), radius: 5, y: 2)
    }.accessibilityAddTraits(inputKind == id ? .isSelected : [])
  }
  private func photoLabel(_ icon: String, _ title: String) -> some View {
    HStack {
      Image(icon).resizable().scaledToFit().frame(
        width: icon == "EntryFolder" ? 18 : 16, height: icon == "EntryFolder" ? 18 : 16)
      Text(title).font(.system(size: 14, weight: .semibold))
    }
    .frame(maxWidth: .infinity, minHeight: 46).background(
      .white, in: RoundedRectangle(cornerRadius: 9)
    ).shadow(color: .sky.opacity(0.35), radius: 5, y: 2)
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
  private func heading(_ title: String, _ subtitle: String) -> some View {
    VStack(alignment: .leading, spacing: 5) {
      Text(title).font(.system(size: 19, weight: .bold)).foregroundStyle(accent)
      Text(subtitle).font(.system(size: 14)).foregroundStyle(Color(white: 0.33))
    }.fixedSize(horizontal: false, vertical: true)
  }
  private func sectionTitle(_ text: String, _ note: String = "") -> some View {
    HStack {
      Text(text).font(.system(size: 18, weight: .bold))
      Spacer()
      Text(note).font(.footnote).foregroundStyle(.secondary)
    }.padding(.bottom, 12)
  }
  private func items(_ lines: [ReceiptLine], prices: Bool = false) -> some View {
    ForEach(lines) { line in
      if line.id != lines.first?.id { Divider() }
      HStack {
        VStack(alignment: .leading, spacing: 4) {
          Text(line.name ?? "이름 확인 필요").font(.system(size: 14, weight: .semibold))
          if prices { Text(line.amount.map { $0.formatted() + "원" } ?? "금액 확인 필요").font(.footnote) }
        }.foregroundStyle(Color(white: 0.33))
        Spacer()
        Text((line.quantity?.formatted() ?? "?") + (line.unit ?? "")).font(.system(size: 15))
      }.frame(minHeight: 46).padding(.vertical, prices ? 7 : 0)
    }
  }
  @ViewBuilder private var review: some View {
    if !stockItems.isEmpty {
      heading("두 곳에 함께 저장할까요?", "저장하면 냉장노트와 살림지갑에 동시에 반영이 돼요.")
      sectionTitle("냉장노트", "재료 \(stockItems.count)종 추가").padding(.top, 52)
      items(stockItems)
    } else {
      heading("지출을 저장할까요?", "살림지갑에만 반영돼요.")
    }
    sectionTitle("살림지갑", "지출 1건 추가").padding(.top, 38)
    HStack {
      Text("지출 추가")
      Spacer()
      Text("+ \(sum.formatted())원")
    }.frame(minHeight: 46)
    if thisWeek, let home = balance ?? home, let weekly = home.preferences.weekly {
      let left = weekly - home.spent
      Divider()
      HStack {
        Text("남은 주간 식비")
        Spacer()
        Text("\(left.formatted())원 → \((left-spend).formatted())원").multilineTextAlignment(
          .trailing)
      }
      .foregroundStyle(accent).frame(minHeight: 46)
    }
  }
  @ViewBuilder private var scanSummary: some View {
    heading("영수증 확인", "촬영한 영수증 원본과 비교해 수량과 금액을 수정하세요.")
    preview.padding(.top, 48).frame(maxWidth: .infinity)
    sectionTitle("인식된 품목").padding(.top, 28)
    items(form.items, prices: true)
    Divider()
    LabeledContent("합계", value: totalLabel).foregroundStyle(accent).padding(.top, 14)
  }
  private var totalLabel: String {
    return "\(form.items.count)품목 · " + sum.formatted() + "원"
  }
  private var hasLabels: Bool { stockItems.contains { $0.expiry_type == "label" } }
  @ViewBuilder private var details: some View {
    heading("추가 정보 작성", "포장지에 적힌 소비기한을 선택해 주세요.")
    sectionTitle("품목별 추가 정보", "선택 사항").padding(.top, 34)
    Toggle(isOn: $reminders) {
      VStack(alignment: .leading, spacing: 4) {
        Text("소비기한 알림").bold()
        Text(hasLabels ? "하루 전에 토리가 알려줘요." : "날짜를 적으면 켤 수 있어요.").font(.footnote)
      }
    }.tint(accent).disabled(!hasLabels).padding(16).raised(9)
      .onChange(of: hasLabels) { if !hasLabels { reminders = false } }
    ForEach($form.items) { $line in
      if line.stock {
        VStack(alignment: .leading, spacing: 12) {
          LabeledContent(
            line.name ?? "", value: (line.quantity?.formatted() ?? "") + (line.unit ?? "")
          ).bold()
          HStack {
            Text("소비기한")
            Spacer()
            Button {
              dateLine = line
            } label: {
              HStack {
                Text(line.expiry_type == "label" ? (line.expiry_date ?? "날짜 선택") : "날짜 선택")
                Spacer()
                Image("EntryCalendar").resizable().frame(width: 14, height: 14)
              }.padding(.horizontal, 12).frame(maxWidth: 200, minHeight: 38).background(Color.paper)
                .overlay(
                  RoundedRectangle(cornerRadius: 8).stroke(
                    line.expiry_type == "label" ? accent : .gray.opacity(0.45)))
            }
          }
          HStack {
            Text("보관 장소")
            Spacer()
            ForEach(["냉장", "냉동", "실온"], id: \.self) { place in
              let chosen =
                line.location == place || line.location == place + "고"
                || line.location == place + "실"
              Button {
                line.location = place
                line.updateEstimate()
              } label: {
                Text(place).frame(minWidth: 50, minHeight: 36).padding(.horizontal, 3)
                  .foregroundStyle(chosen ? .white : .primary)
                  .background(chosen ? accent : .white, in: Capsule())
                  .overlay(Capsule().stroke(chosen ? accent : .gray.opacity(0.45)))
              }
            }
          }
          if line.expiry_type == "estimate", let date = line.expiry_date {
            LabeledContent("토리 예상 기한", value: date).foregroundStyle(Color.inkOrange).font(.footnote)
          }
        }.font(.system(size: 14)).padding(16).raised(9).padding(.top, 12)
      }
    }
  }
  @ViewBuilder private var success: some View {
    VStack(spacing: 8) {
      ToriPortrait(done: true)
      Text("반영 완료!").font(.title3.bold()).foregroundStyle(accent)
      Label {
        Text("같은 영수증은 한 번만 반영이 돼요.")
      } icon: {
        Image("EntryInfo")
      }.font(.caption)
    }.frame(maxWidth: .infinity).padding(.top, 12)
    if !stockItems.isEmpty {
      sectionTitle("냉장노트에 추가됨").padding(.top, 40)
      items(stockItems)
    }
    sectionTitle("살림지갑에 추가됨").padding(.top, 24)
    VStack(alignment: .leading, spacing: 8) {
      if let balance, let weekly = balance.preferences.weekly {
        Text("이번 주 남은 식비").bold()
        Text("\((weekly-balance.spent).formatted())원").font(.title.bold())
        Text("예산 \(weekly.formatted())원 − 지출 \(balance.spent.formatted())원").font(.footnote)
      } else {
        LabeledContent("지출", value: "\((form.total ?? sum).formatted())원")
      }
    }.frame(maxWidth: .infinity, alignment: .leading).padding(20).raised(9)
  }
  private var footer: some View {
    VStack(alignment: .leading, spacing: 10) {
      if stage == .summary || stage == .details {
        Label(
          stage == .summary
            ? (valid ? "아직 기록에 반영되지 않았어요." : "빈칸이나 금액을 먼저 수정하세요.")
            : "비워 둬도 저장돼요. 나중에 냉장노트에서 적을 수 있어요.", systemImage: "info.circle"
        ).font(.caption)
      }
      HStack(spacing: 10) {
        switch stage {
        case .summary:
          Button {
            stage = .editing
          } label: {
            Text("수량 수정").receiptAction(false)
          }
          Button {
            stage = stockItems.isEmpty ? .review : .details
          } label: {
            Text(totalLabel + " 확인").receiptAction(true)
          }.disabled(!valid).opacity(valid ? 1 : 0.5)
        case .details:
          Button {
            if let previousDetails { form.items = previousDetails }
            reminders = false
            stage = .review
          } label: {
            Text("건너뛰기").receiptAction(false)
          }
          Button {
            stage = .review
          } label: {
            Text("다음").receiptAction(true)
          }
        case .review:
          Button {
            // Keep form.request_id so an uncertain save cannot duplicate the expense.
            frozen = nil
            stage = .editing
          } label: {
            Text("내용 수정").receiptAction(false)
          }.disabled(working)
          Button {
            Task { await commit() }
          } label: {
            Text(
              working ? "저장 중…" : frozen != nil ? "저장 확인" : stockItems.isEmpty ? "지출 저장" : "함께 저장"
            ).receiptAction(true)
          }.disabled(!valid || working)
        default:
          Button {
            Task { await editExpense() }
          } label: {
            Text("내용 수정").receiptAction(false)
          }
          Button {
            Task { await saved() }
          } label: {
            Text("냉장노트 보기").receiptAction(true)
          }
        }
      }
    }.buttonStyle(.plain).padding(.horizontal, 22).padding(.vertical, 5).background(Color.paper)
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
          "kind": package ? "package" : "fridge", "jpeg": data.base64EncodedString(),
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
            let row = payload.items[index]
            if row.stock || row.food {
              payload.items[index].unit = IngredientUnit.review(row.name, row.unit)
            }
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
  private func editExpense() async {
    guard !working, let savedTransaction else { return }
    working = true
    defer { working = false }
    do {
      let records: [ExpenseRecord] = try await model.food(
        "expenses/period", JSONEncoder().encode(ExpensePeriod(expenseDate, weekly: false)))
      guard let match = records.first(where: { $0.id == savedTransaction }) else {
        throw APIError.invalid
      }
      expense = match
    } catch { issue = "저장한 결제 내역을 불러오지 못했어요. 살림지갑에서 확인해 주세요." }
  }
  private func refreshSavedStock() async {
    do {
      let fresh = try await model.stockSnapshot()
      balance = fresh
      guard reminders, let before = requestedLots, model.signedIn else { return }
      var candidates = fresh.stock.filter { !before.contains($0.id) }
      for line in stockItems where line.expiry_type == "label" {
        let matches = candidates.filter {
          $0.name == line.name && $0.unit == line.unit && $0.quantity == line.quantity
            && $0.expiry_date == line.expiry_date && $0.purchased_at == form.day
        }
        guard matches.count == 1, let target = matches.first else {
          issue = "저장했어요. 새 재료를 구분하기 어려워 알림은 냉장노트에서 켜 주세요."
          continue
        }
        try await LocalAlerts.shared.update(target, enabled: true)
        candidates.removeAll { $0.id == target.id }
      }
    } catch {
      issue = reminders ? "저장은 완료됐어요. 알림 설정은 냉장노트에서 확인해 주세요." : "저장했어요. 최신 잔액은 살림지갑에서 확인할 수 있어요."
    }
  }
  private func commit() async {
    guard !working, valid, stage == .review else { return }
    working = true
    defer { working = false }
    do {
      issue = ""
      if reminders && frozen == nil {
        requestedLots = Set((balance ?? home)?.stock.map(\.id) ?? [])
        if home == nil && balance == nil {
          requestedLots = nil
          reminders = false
          issue = "알림은 냉장노트에서 켜 주세요."
        }
      }
      let payload = try frozen ?? JSONEncoder().encode(form)
      frozen = payload
      let result: [String: String] = try await model.food("receipts/confirm", payload)
      model.refreshHousehold()
      savedTransaction = result["id"].flatMap(UUID.init(uuidString:))
      expenseDate = form.day.flatMap(ReceiptLine.day.date(from:)) ?? Date()
      stage = .saved
      jpeg = nil
      await refreshSavedStock()
    } catch APIError.http(422) {
      frozen = nil
      stage = .editing
      issue = "날짜 형식과 금액, 수량을 확인해 주세요."
    } catch APIError.http(409) {
      issue = "이미 처리되거나 제외된 영수증이에요. 살림지갑에서 지출을 확인해 주세요."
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

extension View {
  fileprivate func receiptAction(_ primary: Bool) -> some View {
    font(.system(size: 15, weight: .bold)).frame(maxWidth: .infinity, minHeight: 51)
      .foregroundStyle(primary ? Color.white : Color(white: 0.33))
      .background(
        primary ? Color(red: 250 / 255, green: 147 / 255, blue: 79 / 255) : Color(white: 0.95),
        in: RoundedRectangle(cornerRadius: 9))
  }
}

struct ReceiptCalendar: View {
  let line: ReceiptLine
  let choose: (Date?) -> Void
  @Environment(\.dismiss) private var dismiss
  @State private var date = Date()
  private var label: String {
    let formatter = DateFormatter()
    formatter.locale = Locale(identifier: "ko_KR")
    formatter.timeZone = ReceiptLine.day.timeZone
    formatter.dateFormat = "M월 d일"
    return formatter.string(from: date)
  }
  var body: some View {
    VStack(alignment: .leading, spacing: 10) {
      Text((line.name ?? "") + " 소비기한").font(.title3.bold())
      Text("소비기한을 선택해 주세요.").font(.subheadline).foregroundStyle(.secondary)
      DatePicker("소비기한", selection: $date, displayedComponents: .date)
        .datePickerStyle(.graphical).tint(.apricot).labelsHidden()
      HStack(spacing: 10) {
        Button {
          choose(nil)
          dismiss()
        } label: {
          Text("잘 모르겠어요").receiptAction(false)
        }
        Button {
          choose(date)
          dismiss()
        } label: {
          Text(
            label + "로 정하기"
          ).receiptAction(true)
        }
      }.buttonStyle(.plain)
    }.padding(22).presentationDetents([.height(495), .large])
      .environment(\.locale, Locale(identifier: "ko_KR")).environment(
        \.timeZone, ReceiptLine.day.timeZone
      )
      .onAppear { date = line.expiry_date.flatMap(ReceiptLine.day.date(from:)) ?? Date() }
  }
}
