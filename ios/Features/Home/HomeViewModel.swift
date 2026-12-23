import SwiftUI

@MainActor
final class HomeViewModel: ObservableObject {
    enum State: String {
        case checking = "서버에 연결하고 있어요"
        case ready = "서버에 연결됐어요"
        case failed = "서버에 연결할 수 없어요"
        case unconfigured = "서버 주소가 설정되지 않았어요"
    }

    @Published private(set) var state = State.checking
    private var running = false
    private let check: (() async throws -> Void)?

    init(check: (() async throws -> Void)?) {
        self.check = check
    }

    func connect() async {
        guard !running, state != .ready else { return }
        guard let check else { state = .unconfigured; return }
        running = true
        defer { running = false }
        state = .checking
        do {
            try await check()
            state = .ready
        } catch {
            state = .failed
        }
    }
}
