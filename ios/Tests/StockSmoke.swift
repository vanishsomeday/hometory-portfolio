import Foundation

@main struct StockSmoke {
  @MainActor static func main() async throws {
    let today = ReceiptLine.day.date(from: "2026-12-31")!
    var line = ReceiptLine(name: "테스트")
    line.updateEstimate(modelDays: 2, now: today)
    precondition(line.expiry_date == "2027-01-02" && line.expiry_type == "estimate")
    line.overrideDate(today)
    line.updateEstimate(modelDays: 4, now: today)
    precondition(line.expiry_date == "2026-12-31" && line.expiry_type == "label")
    typealias Values = StockAutosave.Values
    func value(_ n: Double) -> Values {
      Values(quantity: n, unit: "개", purchased_at: nil, opened_at: nil, expiry_date: nil)
    }
    var calls = [StockAutosave.Edit]()
    var offline = false
    let state = StockAutosave(lot: UUID(), revision: UUID(), initial: value(1)) { edit in
      calls.append(edit)
      try await Task.sleep(for: .milliseconds(90))
      if offline { throw APIError.invalid }
    }
    state.change(value(2))
    state.change(value(3))
    try await Task.sleep(for: .milliseconds(620))
    precondition(calls.count == 1 && state.saved == value(3))
    state.change(value(4))
    async let sending: Void = state.flush()
    try await Task.sleep(for: .milliseconds(35))
    state.change(value(7))
    await sending
    precondition(
      calls.count == 3 && calls[2].revision == calls[1].request_id && calls[2].expected == 4
        && state.saved == value(7))
    offline = true
    state.change(value(8))
    await state.flush()
    precondition(!state.error.isEmpty && state.saved == value(7))
    offline = false
    state.change(value(8))
    await state.flush()
    precondition(calls[3].request_id == calls[4].request_id && state.saved == value(8))
    state.beginEditing()
    state.change(value(9))
    state.endEditing(value(9))
    precondition(!state.editing && state.current == value(9) && state.saved == value(8))
    try await Task.sleep(for: .milliseconds(30))
    state.beginEditing()
    precondition(state.writing && state.current == value(9))
    state.change(value(12))
    state.endEditing(value(12))
    try await Task.sleep(for: .milliseconds(300))
    precondition(state.saved == value(12) && calls.last?.expected == 9 && !state.queued)
    state.beginEditing()
    state.change(value(13))
    try await Task.sleep(for: .milliseconds(440))
    state.endEditing(value(15))
    try await Task.sleep(for: .milliseconds(300))
    precondition(state.saved == value(15) && calls.last?.expected == 13)
    print("PASS nonblocking close, reopen and edit during active save")
    print("PASS coalescing, close flush, in-flight update, version and retry")
  }
}
