import SwiftUI

@MainActor final class StockAutosave: ObservableObject {
  struct Values: Equatable {
    let quantity: Double
    let unit: String
    let purchased_at, opened_at, expiry_date: String?
  }
  struct Edit: Encodable {
    let lot, revision, request_id: UUID
    let expected, quantity: Double
    let unit: String
    let purchased_at, opened_at, expiry_date: String?
  }

  @Published private(set) var saved: Values
  @Published private(set) var writing = false
  @Published private(set) var error = ""
  @Published private(set) var conflict = false
  @Published private(set) var queued = false
  private(set) var revision: UUID
  private(set) var editing = false
  var current: Values { latest ?? saved }
  var notify: (() -> Void)?
  var status: String? {
    if !error.isEmpty { return "저장 실패 · 다시 열기" }
    return writing || queued ? "저장 중" : nil
  }
  func beginEditing() { editing = true }
  func endEditing(_ value: Values?) {
    guard editing else { return }
    editing = false
    if let value, value != current { change(value) }
    notify?()
    // Keep the writer alive independently of SwiftUI's view task lifetime.
    if queued && !writing { Task { await self.flush() } }
  }
  func invalidate() {
    timer?.cancel()
    latest = nil
    queued = false
    notify = nil
  }
  private let lot: UUID
  private var latest: Values?
  private var timer: Task<Void, Never>?
  private var retry: (Values, Edit)?
  private let write: (Edit) async throws -> Void
  init(lot: UUID, revision: UUID, initial: Values, write: @escaping (Edit) async throws -> Void) {
    self.lot = lot
    self.revision = revision
    saved = initial
    self.write = write
  }

  func change(_ value: Values?) {
    guard !conflict else { return }
    timer?.cancel()
    latest = value
    queued = value != nil && (writing || value != saved || retry != nil)
    if retry == nil { error = "" }
    guard queued else { return }
    timer = Task { [weak self] in
      do { try await Task.sleep(for: .milliseconds(400)) } catch { return }
      await self?.flush()
    }
  }

  func flush() async {
    guard !writing, !conflict, queued else { return }
    // A new edit can cancel the debounce timer but must never cancel a request in flight.
    timer = nil
    writing = true
    defer {
      writing = false
      if !editing { notify?() }
    }
    while let value = latest, value != saved || retry != nil {
      // An interrupted request may already have committed. Resolve its ID before the next edit.
      let (target, edit) =
        retry ?? (
          value,
          Edit(
            lot: lot, revision: revision, request_id: UUID(),
            expected: saved.quantity, quantity: value.quantity, unit: value.unit,
            purchased_at: value.purchased_at,
            opened_at: value.opened_at, expiry_date: value.expiry_date)
        )
      do {
        try await write(edit)
        saved = target
        revision = edit.request_id
        error = ""
        retry = nil
      } catch APIError.http(409) {
        conflict = true
        error = "재고가 변경됐어요. 최신 재고를 불러와 주세요."
        break
      } catch APIError.http(422) {
        retry = nil
        error = "수량과 단위, 구매일과 개봉일을 확인해 주세요."
        break
      } catch {
        retry = (target, edit)
        self.error = "저장 여부를 확인하지 못했어요. 연결을 확인하고 다시 시도해 주세요."
        break
      }
    }
    queued = false
  }
}
