import SwiftUI

struct ExpenseRecord: Codable, Identifiable, Sendable {
  struct Line: Codable, Identifiable, Sendable {
    let id: UUID
    var name: String
    var amount: Int
    var food: Bool
  }
  let id, edit_id: UUID
  var merchant, day: String
  var fixed: Bool
  var lines: [Line]
  var total: Int { lines.reduce(0) { $0 + max(0, min(999_999_999, $1.amount)) } }
}

struct ExpensePeriod: Encodable, Hashable {
  let first_day, last_day: String
  init(_ date: Date, weekly: Bool, previous: Bool = false) {
    var cal = Calendar(identifier: .iso8601)
    cal.timeZone = ReceiptLine.day.timeZone
    let base =
      previous
      ? cal.date(byAdding: weekly ? .weekOfYear : .year, value: weekly ? -52 : -1, to: date)! : date
    let period = cal.dateInterval(of: weekly ? .weekOfYear : .month, for: base)!
    first_day = ReceiptLine.day.string(from: period.start)
    last_day = ReceiptLine.day.string(from: period.end.addingTimeInterval(-1))
  }
}

struct ExpenseBook: View {
  let model: ChatModel
  @State private var mode = 1
  @State private var date = Date()
  @State private var records: [ExpenseRecord] = []
  @State private var prior: Int?
  @State private var edit: ExpenseRecord?
  @State private var error = ""
  @State private var busy = false
  @State private var generation = UUID()
  private var selected: [ExpenseRecord] { records.filter { mode != 2 || $0.fixed } }
  private var current: ExpensePeriod { ExpensePeriod(date, weekly: mode == 0) }
  var body: some View {
    VStack(alignment: .leading, spacing: 14) {
      Picker("기간", selection: $mode) {
        Text("주간").tag(0)
        Text("월간").tag(1)
        Text("고정지출").tag(2)
      }.pickerStyle(.segmented)
      DatePicker("기준일", selection: $date, displayedComponents: .date).environment(
        \.timeZone, ReceiptLine.day.timeZone)
      Text(current.first_day + " ~ " + current.last_day).font(.footnote)
      if busy {
        ProgressView()
      } else if !error.isEmpty {
        Button(error + " · 다시 시도") { generation = UUID() }
      } else {
        LabeledContent("지출 합계", value: selected.reduce(0) { $0 + $1.total }.formatted() + "원").font(
          .headline)
        if let prior {
          LabeledContent(mode == 0 ? "52주 전 같은 요일 기준" : "작년 같은 달", value: prior.formatted() + "원")
        }
        if selected.isEmpty { Text("해당 기간의 지출이 없어요.") }
        ForEach(selected) { row in
          Button {
            edit = row
          } label: {
            HStack {
              VStack(alignment: .leading) {
                Text(row.merchant).bold()
                ForEach(row.lines) { line in
                  Text(line.name + " · " + line.amount.formatted() + "원").font(.caption)
                    .foregroundStyle(.secondary)
                }
                Text(row.day + (row.fixed ? " · 고정지출" : "")).font(.caption)
              }
              Spacer()
              Text(row.total.formatted() + "원")
              Label("수정", systemImage: "pencil").font(.footnote.bold()).fixedSize()
                .foregroundStyle(Color.inkOrange)
            }.padding().raised()
          }
        }
      }
    }.task(id: "\(mode)-\(current.first_day)-\(generation)") {
      busy = true
      error = ""
      let filter = mode
      do {
        let now: [ExpenseRecord] = try await model.food(
          "expenses/period", JSONEncoder().encode(current))
        let earlier: [ExpenseRecord]? = try? await model.food(
          "expenses/period",
          JSONEncoder().encode(ExpensePeriod(date, weekly: filter == 0, previous: true)))
        try Task.checkCancellation()
        records = now
        prior = earlier?.filter { filter != 2 || $0.fixed }.reduce(0) { $0 + $1.total }
      } catch { if !Task.isCancelled { self.error = error.localizedDescription } }
      if !Task.isCancelled { busy = false }
    }.sheet(item: $edit) { item in
      ExpenseEdit(model: model, item: item) { _ in
        generation = UUID()
        model.refreshHousehold()
      }
    }
  }
}

struct ExpenseEdit: View {
  let model: ChatModel
  @State private var item: ExpenseRecord
  let original: ExpenseRecord
  init(model: ChatModel, item: ExpenseRecord, saved: @escaping (ExpenseRecord) -> Void) {
    self.model = model
    self.original = item
    self._item = State(initialValue: item)
    self.saved = saved
  }
  let saved: (ExpenseRecord) -> Void
  @Environment(\.dismiss) private var dismiss
  @State private var busy = false
  @State private var issue = ""
  var body: some View {
    NavigationStack {
      Form {
        TextField("상호", text: $item.merchant)
        DatePicker(
          "결제일",
          selection: Binding(
            get: { ReceiptLine.day.date(from: item.day) ?? Date() },
            set: { item.day = ReceiptLine.day.string(from: $0) }), displayedComponents: .date
        ).environment(\.timeZone, ReceiptLine.day.timeZone)
        Toggle("고정지출", isOn: $item.fixed)
        ForEach($item.lines) { $line in
          Section("지출 품목") {
            TextField("품목명", text: $line.name)
            TextField("금액", value: $line.amount, format: .number.grouping(.never)).keyboardType(
              .numberPad)
            Toggle("식비에 포함", isOn: $line.food)
          }
        }
        Text("합계 " + item.total.formatted() + "원").bold()
        Text("재고는 변경되지 않아요.")
        if !issue.isEmpty { Text(issue).foregroundStyle(.red) }
        Button("지출 수정") {
          busy = true
          Task {
            defer { busy = false }
            do {
              let renamed = original.lines.map(\.name) != item.lines.map(\.name)
              let ok: Bool = try await model.food(
                renamed ? "expenses/revise" : "expenses/edit", JSONEncoder().encode(item))
              if ok {
                saved(item)
                dismiss()
              }
            } catch APIError.http(409) { issue = "다른 곳에서 내역이 바뀌었어요. 닫고 최신 내역을 다시 열어 주세요." } catch {
              issue = "저장하지 못했어요. 입력한 내역을 확인해 주세요."
            }
          }
        }.disabled(
          item.lines.contains { !(0...999_999_999).contains($0.amount) } || item.total > 999_999_999
            || item.merchant.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            || item.merchant.count > 60
            || item.lines.contains {
              $0.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || $0.name.count > 80
            })
      }.disabled(busy).navigationTitle("지출 수정")
        .toolbar {
          ToolbarItem(placement: .cancellationAction) { Button("취소") { dismiss() }.disabled(busy) }
        }
    }.interactiveDismissDisabled(busy)
  }
}
