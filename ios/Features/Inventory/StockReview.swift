import SwiftUI

struct StockReview: View {
  let model: ChatModel
  let request: StockReviewRequest
  var finished: () -> Void = {}
  @Environment(\.dismiss) private var dismiss
  @State private var rows: [StockRow] = []
  @State private var stock: [FoodHome.Stock] = []
  @State private var issue = ""
  @State private var loading = true
  @State private var saving = false
  @State private var frozen: Data?
  @State private var loaded = false
  private var valid: Bool {
    let ids = rows.compactMap(\.lot)
    return !rows.isEmpty && rows.allSatisfy(\.valid) && Set(ids).count == ids.count
  }
  var body: some View {
    NavigationStack {
      Form {
        if loading { ProgressView("현재 재고 확인 중") }
        if !issue.isEmpty { Text(issue).foregroundStyle(.red) }
        if !loaded && !loading { Button("다시 조회") { Task { await load() } } }
        if loaded {
          Section {
            Text(request.title).font(.headline)
            Text("재고만 변경해요. 식비는 그대로예요. 같은 재료는 한 줄로 합쳐 주세요.").font(.subheadline)
          }
          ForEach($rows) { $row in
            Section(row.kind == "use" ? "사용 · " + row.name : "추가") {
              if row.kind == "add", let existing = stock.first(where: { $0.name == row.name }) {
                Text("이미 보관 중 · " + existing.quantity.formatted() + existing.unit + " (새 수량만 입력)")
                  .font(.footnote)
              }
              if row.kind == "use" {
                Picker(
                  "재고 선택",
                  selection: Binding(
                    get: { row.lot },
                    set: { id in
                      if let item = stock.first(where: { $0.id == id }) { row.select(item) }
                    })
                ) {
                  Text("선택하세요").tag(UUID?.none)
                  ForEach(stock) { item in
                    Text(
                      "\(item.name) · \(item.quantity.formatted())\(item.unit) · \(item.dateHint ?? item.location ?? "")"
                    ).tag(Optional(item.id))
                  }
                }
              } else {
                TextField("재료명", text: $row.name)
                TextField("보관 장소", text: $row.location)
                if let day = row.expiry_date.flatMap(ReceiptLine.day.date(from:)) {
                  DatePicker(
                    row.estimated ? "추정 기한" : "소비기한",
                    selection: Binding(
                      get: { day },
                      set: {
                        row.expiry_date = ReceiptLine.day.string(from: $0)
                        row.estimated = false
                      }), displayedComponents: .date)
                  Button("날짜 지우기") {
                    row.expiry_date = nil
                    row.estimated = false
                  }
                } else {
                  Button("소비기한 입력") { row.expiry_date = ReceiptLine.day.string(from: Date()) }
                }
              }
              HStack {
                TextField("수량", value: $row.quantity, format: .number.grouping(.never))
                  .keyboardType(.decimalPad)
                if row.kind == "add" {
                  TextField("단위", text: $row.unit).frame(width: 80)
                } else {
                  Text(row.unit)
                }
                Stepper(
                  "수량 조절", value: Binding(get: { row.quantity ?? 0 }, set: { row.quantity = $0 }),
                  in: 0...999999, step: row.unit == "모" ? 0.5 : 1
                ).labelsHidden()
              }
              if let q = row.expected {
                Text("남은 수량  \(q.formatted()) → \((q-(row.quantity ?? 0)).formatted())\(row.unit)")
                  .bold()
              }
              if !row.valid {
                Text("재료와 단위, 사용 가능한 수량을 확인해 주세요.").foregroundStyle(.red).font(.footnote)
              }
              Button("이 항목 제외") {
                let id = row.id
                rows.removeAll { $0.id == id }
              }
            }.disabled(frozen != nil || saving)
          }
          if rows.isEmpty { Text("반영할 품목이 없어요.") }
          Button("재고 변경 확정") { Task { await save() } }.disabled(!valid || saving)
        }
      }.houseSurface().navigationTitle("저장할 내용 확인").navigationBarTitleDisplayMode(.inline)
        .toolbar { Button("닫기") { dismiss() }.disabled(saving) }
        .interactiveDismissDisabled(saving).task { await load() }
    }
  }
  private func load() async {
    guard !loaded else { return }
    loading = true
    issue = ""
    defer { loading = false }
    do {
      stock = try await model.stockSnapshot().stock
      rows = StockPlanner.make(request, stock: stock)
      let indexes = rows.indices.filter { rows[$0].kind == "add" && rows[$0].expiry_date == nil }
      if !indexes.isEmpty {
        struct Days: Decodable { let days: [Int] }
        let inputs = indexes.map { ["name": rows[$0].name, "location": rows[$0].location] }
        if let estimates: Days = try? await model.food(
          "food/estimates", JSONEncoder().encode(inputs))
        {
          for (i, n) in zip(indexes, estimates.days) where n > 0 {
            rows[i].expiry_date = ReceiptLine.day.string(
              from: Date().addingTimeInterval(Double(n) * 86400))
            rows[i].estimated = true
          }
        }
      }
      loaded = true
    } catch { issue = error.localizedDescription }
  }
  private func save() async {
    guard valid, !saving else { return }
    saving = true
    defer { saving = false }
    struct Batch: Encodable {
      let request_id: UUID
      let items: [StockRow]
    }
    do {
      if frozen == nil {
        frozen = try JSONEncoder().encode(Batch(request_id: request.id, items: rows))
      }
      guard let frozen else { return }
      let ok: Bool = try await model.food("food/batch", frozen)
      guard ok else { throw APIError.invalid }
      let summary = rows.map { row in
        "\(row.name) \(row.kind=="use" ? "−":"+")\((row.quantity ?? 0).formatted())\(row.unit)"
      }.joined(separator: " · ")
      model.recordChange(request.id, title: request.title, summary: summary)
      dismiss()
      finished()
    } catch APIError.http(422) {
      issue = "수량이나 재고가 변경됐어요. 닫고 다시 확인해 주세요."
      frozen = nil
    } catch APIError.http(409) { issue = "이미 처리됐거나 재고가 변경됐어요. 냉장노트를 다시 확인해 주세요." } catch {
      issue = "저장 결과를 확인하지 못했어요. 같은 요청으로 다시 시도해 주세요."
    }
  }
}
