import Foundation

struct HealthClient {
    struct Payload: Decodable {
        let status: String
        let version: Int
    }

    enum Failure: Error { case invalidResponse }

    let baseURL: URL

    func check() async throws {
        var request = URLRequest(url: baseURL.appendingPathComponent("health"))
        request.timeoutInterval = 90
        request.cachePolicy = .reloadIgnoringLocalCacheData
        let (data, response) = try await URLSession.shared.data(for: request)
        guard (response as? HTTPURLResponse)?.statusCode == 200 else {
            throw Failure.invalidResponse
        }
        let result = try JSONDecoder().decode(Payload.self, from: data)
        guard result.version == 1, result.status == "ok" else {
            throw Failure.invalidResponse
        }
    }
}
