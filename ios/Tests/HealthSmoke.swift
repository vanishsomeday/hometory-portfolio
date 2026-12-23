import Foundation

@main
struct HealthSmoke {
    @MainActor
    static func main() async throws {
        let client = HealthClient(baseURL: URL(string: "http://127.0.0.1:18273")!)
        var attempts = 0
        let model = HomeViewModel {
            attempts += 1
            if attempts == 1 { throw URLError(.notConnectedToInternet) }
            try await client.check()
        }
        precondition(model.state == .checking)
        await model.connect()
        precondition(model.state == .failed)
        await model.connect()
        precondition(model.state == .ready)
        await model.connect()
        precondition(attempts == 2)
        let missing = HomeViewModel(check: nil)
        await missing.connect()
        precondition(missing.state == .unconfigured)
        print("Health check, retry, deduplication and missing URL passed")
    }
}
