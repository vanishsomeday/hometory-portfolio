import SwiftUI
import WebKit

struct RecipeBrowser: View {
  let site: RecipeSearch
  let title: String
  let url: URL
  @Environment(\.dismiss) private var dismiss
  @StateObject private var browser = RecipePage()
  var body: some View {
    NavigationStack {
      VStack(spacing: 0) {
        HStack {
          Button {
            browser.web.goBack()
          } label: {
            Image(systemName: "chevron.left").frame(width: 44, height: 44)
          }
          .disabled(!browser.back).accessibilityLabel("이전 페이지")
          Spacer()
          Button(site == .video ? "YouTube 검색 결과" : "만개의레시피 검색 결과") { browser.load(url) }.font(
            .subheadline.bold())
          Spacer()
          Button {
            browser.web.reload()
          } label: {
            Image(systemName: "arrow.clockwise").frame(width: 44, height: 44)
          }.accessibilityLabel("새로고침")
        }.padding(.horizontal, 12).background(Color.paper)
        if browser.loading { ProgressView().progressViewStyle(.linear) }
        RecipeWeb(page: browser)
          .overlay {
            if browser.failed {
              VStack(spacing: 18) {
                Text("검색 결과를 불러오지 못했어요.")
                Button("다시 검색") { browser.load(url) }.buttonStyle(.bordered)
                Button("조리 단계로 돌아가기") { dismiss() }
              }.frame(maxWidth: .infinity, maxHeight: .infinity).background(Color.paper)
            }
          }
      }.navigationTitle(title).navigationBarTitleDisplayMode(.inline)
        .toolbar { ToolbarItem(placement: .confirmationAction) { Button("닫기") { dismiss() } } }
        .onAppear {
          if browser.web.url == nil {
            browser.site = site
            browser.load(url)
          }
        }
    }.tint(.primary).presentationDragIndicator(.visible)
  }
}

@MainActor private final class RecipePage: NSObject, ObservableObject, WKNavigationDelegate {
  @Published var loading = false
  @Published var back = false
  @Published var failed = false
  var site: RecipeSearch = .instructions
  lazy var web: WKWebView = {
    let config = WKWebViewConfiguration()
    config.allowsInlineMediaPlayback = true
    config.websiteDataStore = .nonPersistent()
    let view = WKWebView(frame: .zero, configuration: config)
    view.navigationDelegate = self
    view.allowsBackForwardNavigationGestures = true
    return view
  }()
  func load(_ url: URL) {
    failed = false
    web.load(URLRequest(url: url))
  }
  func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction) async
    -> WKNavigationActionPolicy
  {
    if action.targetFrame?.isMainFrame == false { return .allow }
    guard let url = action.request.url, site.accepts(url) else { return .cancel }
    if action.targetFrame == nil || action.navigationType == .linkActivated {
      webView.load(action.request)
      return .cancel
    }
    return .allow
  }
  func webView(_ webView: WKWebView, didStartProvisionalNavigation navigation: WKNavigation!) {
    loading = true
    failed = false
  }
  func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
    loading = false
    back = webView.canGoBack
  }
  func webView(
    _ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!,
    withError error: Error
  ) {
    if (error as NSError).code != NSURLErrorCancelled {
      loading = false
      failed = true
    }
  }
  func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
    self.webView(webView, didFailProvisionalNavigation: navigation, withError: error)
  }
}

private struct RecipeWeb: UIViewRepresentable {
  let page: RecipePage
  func makeUIView(context: Context) -> WKWebView { page.web }
  func updateUIView(_ view: WKWebView, context: Context) {}
  static func dismantleUIView(_ view: WKWebView, coordinator: ()) {
    view.stopLoading()
    view.pauseAllMediaPlayback(completionHandler: nil)
  }
}
