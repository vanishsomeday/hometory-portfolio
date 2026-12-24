import Foundation

@main struct StockSmoke {
  @MainActor static func main() async throws {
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
    print("PASS coalescing, close flush, in-flight update, version and retry")
  }
}
