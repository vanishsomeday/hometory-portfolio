import SwiftUI

@MainActor final class StockReviewDraft {
  var rows: [StockRow]?
  var estimate: Task<[UUID: String], Never>?
  var frozen: Data?
  var resolved = false
}

struct StockReview: View {
  @State private var compact = true
  @State private var editingDate: StockRow?
  @State private var draft = StockReviewDraft()
  @State private var finishedSaving = false
  @State private var estimating = false
  private var additions: Bool {
    !request.suggestions.isEmpty && request.suggestions.allSatisfy { $0.kind == "add" }
  }
  private func shownUnit(_ row: StockRow) -> String {
    if let lot = row.lot, let item = stock.first(where: { $0.id == lot }) {
      return item.displayUnit
    }
    return row.unit
  }
  private func existing(_ row: StockRow) -> Double {
    let key = StockKey(row.name, row.unit)
    return stock.filter { StockKey($0.name, $0.unit) == key }.reduce(0) { $0 + $1.quantity }
  }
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
      if additions && compact {
        VStack(alignment: .leading, spacing: 16) {
          VStack(spacing: 7) {
            Text("내가 한 말").font(.caption).foregroundStyle(.secondary)
            Text(request.title).bold()
          }.frame(maxWidth: .infinity).padding(.vertical, 14).background(
            Color(white: 0.96), in: RoundedRectangle(cornerRadius: 9))
          HStack {
            Text("냉장노트에 추가").foregroundStyle(Color.sky).bold()
            Spacer()
            Button("직접 수정") { compact = false }.disabled(!loaded || saving || frozen != nil)
          }
          Divider()
          ScrollView {
            VStack(alignment: .leading, spacing: 12) {
              ForEach(rows) { row in
                HStack {
                  Text(row.name)
                  Spacer()
                  Text(row.quantity.map { "+" + $0.formatted() + row.unit } ?? "수량 입력 필요").bold()
                }
                if loaded, let q = row.quantity, existing(row) > 0, row.unit != "보유분" {
                  Text(
                    "현재 \(existing(row).formatted())\(row.unit) → 총 \((existing(row)+q).formatted())\(shownUnit(row))"
                  ).font(.footnote)
                }
                if let day = row.expiry_date {
                  Text((row.estimated ? "추정 기한 " : "소비기한 ") + day).font(.caption).foregroundStyle(
                    .secondary)
                }
              }
              if loading { ProgressView("보관 중인 수량 확인 중") }
              if estimating { ProgressView("기한 확인 중") }
              if !issue.isEmpty { Text(issue).foregroundStyle(.red) }
              if !loaded && !loading { Button("다시 조회") { Task { await load() } } }
            }
          }
          Text("저장하면 토리로그와 냉장노트에 반영이 돼요.").font(.caption)
          HStack {
            Button {
              dismiss()
            } label: {
              Text("취소").houseAction(primary: false)
            }.disabled(saving)
            Button {
              Task { await save() }
            } label: {
              Text(saving ? "저장 중…" : frozen == nil ? "기록 추가" : "저장 확인").houseAction()
            }.disabled(!loaded || !valid || saving).opacity(!loaded || !valid || saving ? 0.5 : 1)
          }.buttonStyle(.plain)
        }.padding(.horizontal, 22).padding(.bottom, 8)
          .navigationTitle("저장할 내용 확인").navigationBarTitleDisplayMode(.inline)
          .toolbar { Button("닫기") { dismiss() }.disabled(saving) }
      } else {
        Form {
          if loading { ProgressView("현재 재고 확인 중") }
          if !issue.isEmpty { Text(issue).foregroundStyle(.red) }
          if !loaded && !loading { Button("다시 조회") { Task { await load() } } }
          if loaded {
            Section {
              Text(request.title).font(.headline)
              Text("재고만 변경해요. 식비는 그대로예요.").font(.subheadline)
            }
            ForEach($rows) { $row in
              Section(row.kind == "use" ? "사용 · " + row.name : "추가") {
                if row.kind == "add", existing(row) > 0 {
                  Text("이미 보관 중 · " + existing(row).formatted() + row.unit + " (새 수량만 입력)")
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
                        "\(item.name) · \(item.quantity.formatted())\(item.displayUnit) · \(item.dateHint ?? item.location ?? "")"
                      ).tag(Optional(item.id))
                    }
                  }
                } else {
                  TextField("재료명", text: $row.name)
                  TextField("보관 장소", text: $row.location)
                  Button {
                    editingDate = row
                  } label: {
                    HStack {
                      Text(row.estimated ? "추정 기한" : "소비기한")
                      Spacer()
                      Text(row.expiry_date ?? "날짜 선택")
                      Image("EntryCalendar")
                    }
                  }
                }
                HStack {
                  TextField("수량", value: $row.quantity, format: .number.grouping(.never))
                    .keyboardType(.decimalPad)
                  if row.kind == "add" {
                    TextField("단위", text: $row.unit).frame(width: 80)
                  } else {
                    Text(shownUnit(row))
                  }
                  Stepper(
                    "수량 조절", value: Binding(get: { row.quantity ?? 0 }, set: { row.quantity = $0 }),
                    in: 0...999999, step: shownUnit(row) == "모" ? 0.5 : 1
                  ).labelsHidden()
                }
                if let q = row.expected {
                  Text(
                    "남은 수량  \(q.formatted()) → \((q-(row.quantity ?? 0)).formatted())\(shownUnit(row))"
                  )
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
            if rows.isEmpty {
              Button("제외한 품목 다시 불러오기") { rows = StockPlanner.make(request, stock: stock) }
            }
            Button("재고 변경 확정") { Task { await save() } }.disabled(!valid || saving)
          }
        }.houseSurface().navigationTitle("저장할 내용 확인").navigationBarTitleDisplayMode(.inline)
          .toolbar { Button("닫기") { dismiss() }.disabled(saving) }
      }
    }.presentationDetents(additions && compact ? [.height(440), .large] : [.large])
      .presentationDragIndicator(.visible)
      .sheet(item: $editingDate) { row in
        ReceiptCalendar(line: ReceiptLine(name: row.name, expiry_date: row.expiry_date)) { day in
          guard let index = rows.firstIndex(where: { $0.id == row.id }) else { return }
          rows[index].expiry_date = day.map(ReceiptLine.day.string(from:))
          rows[index].estimated = false
        }
      }
      .interactiveDismissDisabled(saving).task { await load() }
      .onDisappear {
        if additions && !finishedSaving && loaded && !rows.isEmpty {
          draft.rows = rows
          draft.frozen = frozen
        }
      }
  }
  private func load() async {
    guard !loaded else { return }
    loading = true
    issue = ""
    defer { loading = false }
    do {
      if additions {
        if let previous = model.reviewDrafts[request.id] {
          draft = previous
        } else {
          model.reviewDrafts[request.id] = draft
        }
        rows = draft.rows ?? StockPlanner.make(request, stock: [])
        if rows.contains(where: { $0.unit.isEmpty || $0.quantity == nil }) { compact = false }
        frozen = draft.frozen
      }
      stock = try await model.stockSnapshot().stock
      try Task.checkCancellation()
      if !additions { rows = StockPlanner.make(request, stock: stock) }
      loaded = true
      loading = false
      guard !draft.resolved, frozen == nil else { return }
      let inputs = rows.filter { $0.kind == "add" && $0.expiry_date == nil }
      guard !inputs.isEmpty else { return }
      estimating = true
      defer { estimating = false }
      if draft.estimate == nil {
        draft.estimate = Task { [model] in
          struct Days: Decodable, Sendable { let days: [Int] }
          let body = inputs.map { ["name": $0.name, "location": $0.location] }
          guard
            let result: Days = try? await model.food("food/estimates", JSONEncoder().encode(body)),
            result.days.count == inputs.count
          else { return [:] }
          var dates = [UUID: String]()
          for (row, n) in zip(inputs, result.days) where n > 0 {
            dates[row.id] = ReceiptLine.day.string(
              from: Date().addingTimeInterval(Double(n) * 86400))
          }
          return dates
        }
      }
      let dates = await draft.estimate?.value ?? [:]
      guard !Task.isCancelled, !saving, frozen == nil, !finishedSaving else { return }
      for i in rows.indices {
        let row = rows[i]
        if let date = dates[row.id], row.expiry_date == nil,
          inputs.contains(where: {
            $0.id == row.id && $0.name == row.name && $0.location == row.location
          })
        {
          rows[i].expiry_date = date
          rows[i].estimated = true
        }
      }
      draft.resolved = true
      draft.estimate = nil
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
      let current = try? await model.stockSnapshot()
      let groups = StockGroup.list(current?.stock ?? [])
      let summary = rows.map { row in
        let unit = shownUnit(row)
        let change = "\(row.name) \(row.kind=="use" ? "−":"+")\((row.quantity ?? 0).formatted())\(unit)"
        guard current != nil, row.kind == "use" else { return change }
        let total = groups.first { $0.id == StockKey(row.name, row.unit) }?.total ?? 0
        return change + " (남은 양 \(total.formatted())\(unit))"
      }.joined(separator: " · ")
      finishedSaving = true
      model.reviewDrafts.removeValue(forKey: request.id)?.estimate?.cancel()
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
