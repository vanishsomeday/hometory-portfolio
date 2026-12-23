import SwiftUI

@main
struct Team5App: App {
    @StateObject private var model = HomeViewModel(check: serverURL.map { url in
        { try await HealthClient(baseURL: url).check() }
    })

    private static var serverURL: URL? {
        if let value = ProcessInfo.processInfo.environment["TEAM5_API_URL"],
           let url = URL(string: value), url.scheme == "https", url.host != nil {
            return url
        }
        #if DEBUG && targetEnvironment(simulator)
        return URL(string: "http://127.0.0.1:8000")
        #else
        return nil
        #endif
    }

    var body: some Scene {
        WindowGroup {
            NavigationStack {
                List {
                    Section {
                        LabeledContent {
                            if model.state == .checking { ProgressView() }
                        } label: {
                            Text(model.state.rawValue)
                        }
                        if model.state == .failed {
                            Button("다시 연결") { Task { await model.connect() } }
                        }
                    } footer: {
                        if model.state == .checking {
                            Text("첫 연결은 1분 정도 걸릴 수 있어요.")
                        }
                    }
                }
                .navigationTitle("오늘")
            }
            .task { await model.connect() }
        }
    }
}
