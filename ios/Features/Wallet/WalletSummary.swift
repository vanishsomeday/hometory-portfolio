import SwiftUI

struct WalletSummary: View {
  let model: ChatModel
  let revision: Int
  @State private var report: WalletReport?
  @State private var edit = false
  @State private var failed = false
  @State private var generation = UUID()

  var body: some View {
    VStack(alignment: .leading, spacing: 14) {
      if failed {
        Button("지출을 불러오지 못했어요 · 다시 시도") { generation = UUID() }
      } else if let report {
        HStack {
          Text("지출과 예산").font(.headline)
          Spacer()
          Button(report.budgets.isEmpty ? "예산 설정" : "예산 수정") { edit = true }
            .foregroundStyle(Color.inkOrange).frame(minHeight: 44)
        }
        period("이번 달", "calendar", .apricot, report.total, report.budgets["monthly"])
        period("이번 주", "clock", .sky, report.week_total, report.budgets["weekly"])
        if !report.categories.isEmpty {
          Divider()
          Label("이번 달 항목별 지출", systemImage: "chart.bar").font(.headline)
          ForEach(report.categories) { category in
            LabeledContent(category.name, value: category.amount.formatted() + "원")
          }
          Text("상호와 품목명으로 추정한 분류예요.").font(.caption).foregroundStyle(.secondary)
        }
      } else {
        ProgressView()
      }
    }.frame(maxWidth: .infinity, alignment: .leading).padding().raised()
      .task(id: "\(revision)-\(generation)") {
        failed = false
        do {
          let current: WalletReport = try await model.food("web/expenses/month")
          try Task.checkCancellation()
          report = current
        } catch { if !Task.isCancelled { failed = true } }
      }
      .sheet(isPresented: $edit) {
        if let report {
          WalletEditor(model: model, report: report) { generation = UUID() }
        }
      }
  }
  private func period(_ title: String, _ icon: String, _ color: Color, _ spent: Int, _ limit: Int?)
    -> some View
  {
    VStack(alignment: .leading, spacing: 6) {
      LabeledContent {
        Text(spent.formatted() + "원").bold()
      } label: {
        Label(title + " 지출", systemImage: icon)
      }
      if let limit {
        ProgressView(value: Double(min(spent, max(1, limit))), total: Double(max(1, limit))).tint(
          color)
        Text("예산 \(limit.formatted())원").font(.caption)
      }
      Text(WalletReport.balance(limit, spent)).font(.subheadline)
        .foregroundStyle(limit.map { spent > $0 } == true ? Color.red : .secondary)
    }
  }
}

private struct WalletEditor: View {
  let model: ChatModel
  let report: WalletReport
  let refresh: () -> Void
  @State private var month = ""
  @State private var week = ""
  @State private var saving = false
  @State private var issue = ""
  @State private var expired = false
  @Environment(\.dismiss) private var dismiss

  private func valid(_ text: String) -> Bool {
    text.isEmpty || (text.count <= 9 && text.allSatisfy { $0.isNumber } && Int(text) != nil)
  }
  private func field(_ label: String, _ value: Binding<String>, _ spent: Int) -> some View {
    Section(label + " 전체 예산") {
      TextField("금액 입력 (원)", text: value).keyboardType(.numberPad)
      Text(
        "지출 \(spent.formatted())원 · "
          + (valid(value.wrappedValue)
            ? WalletReport.balance(Int(value.wrappedValue), spent) : "9자리 이내 숫자를 입력하세요"))
    }
  }
  var body: some View {
    NavigationStack {
      Form {
        field("이번 달", $month, report.total)
        field("이번 주", $week, report.week_total)
        Text("비워 두면 해당 예산이 해제돼요. 주간 식비 설정은 유지돼요.").font(.footnote)
        if !issue.isEmpty { Text(issue).foregroundStyle(.red) }
      }.navigationTitle("예산 설정").navigationBarTitleDisplayMode(.inline)
        .toolbar {
          ToolbarItem(placement: .cancellationAction) { Button("취소") { dismiss() } }
          ToolbarItem(placement: .confirmationAction) {
            Button("예산 저장") {
              saving = true
              Task {
                defer { saving = false }
                do {
                  let _: Bool = try await model.food(
                    "web/budgets", report.payload(month: month, week: week))
                  refresh()
                  dismiss()
                } catch APIError.http(409) {
                  expired = true
                  issue = "기간이 바뀌었어요. 닫고 다시 설정해 주세요."
                  refresh()
                } catch { issue = "예산을 저장하지 못했어요. 다시 시도해 주세요." }
              }
            }.disabled(!valid(month) || !valid(week) || expired)
          }
        }
    }.disabled(saving).interactiveDismissDisabled(saving)
      .onAppear {
        month = report.budgets["monthly"].map(String.init) ?? ""
        week = report.budgets["weekly"].map(String.init) ?? ""
      }
  }
}
