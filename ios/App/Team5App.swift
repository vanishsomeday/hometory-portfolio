import SwiftUI

@main
struct Team5App: App {
  @AppStorage("useLocalAPI") private var useLocal = false

  private var base: URL {
    #if DEBUG && targetEnvironment(simulator)
      if useLocal { return URL(string: "http://127.0.0.1:8000")! }
    #endif
    #if DEBUG
      if let value = ProcessInfo.processInfo.environment["TEAM5_API_URL"],
        let url = URL(string: value), url.scheme == "https", url.host != nil,
        url.user == nil, url.password == nil, url.query == nil, url.fragment == nil
      {
        return url
      }
    #endif
    return TeamAPI.production
  }

  var body: some Scene {
    WindowGroup {
      RootView(base: base).id(base)
    }
  }
}

struct RootView: View {
  let base: URL
  @StateObject private var health: HomeViewModel
  @StateObject private var chat: ChatModel
  @State private var email = ""
  @State private var password = ""
  @State private var settings = false
  @AppStorage("useLocalAPI") private var useLocal = false

  init(base: URL) {
    self.base = base
    _health = StateObject(
      wrappedValue: HomeViewModel { try await HealthClient(baseURL: base).check() })
    _chat = StateObject(wrappedValue: ChatModel(base: base))
  }

  private func logout() {
    settings = false
    email = ""
    Task { await chat.logout() }
  }

  var body: some View {
    VStack(spacing: 0) {
      if chat.signedIn {
        HouseholdView(model: chat, settings: $settings, logout: logout)
      } else {
        HStack {
          Image("HouseMark").resizable().scaledToFit().frame(width: 60, height: 60)
          Text("홈토리").font(.title.bold())
          Spacer()
          Button {
            settings = true
          } label: {
            Image(systemName: "person.crop.circle").font(.title2).frame(width: 44, height: 44)
          }.accessibilityLabel("계정과 서버")
        }.padding(.horizontal, 16)
        ScrollView {
          VStack(alignment: .leading, spacing: 16) {
            Text("오늘의 살림").font(.system(size: 27, weight: .bold))
            Text("팀에서 발급한 이메일과 비밀번호로 로그인해 주세요.").foregroundStyle(.secondary)
            #if DEBUG
              if base == TeamAPI.production {
                Button("시연 계정 이메일 입력") {
                  email = "demo@team5.example.invalid"
                  password = ""
                }.disabled(chat.busy)
              }
            #endif
            TextField("이메일", text: $email)
              .keyboardType(.emailAddress).textContentType(.username)
              .autocorrectionDisabled().textInputAutocapitalization(.never)
              .padding().background(Color(white: 0.95), in: RoundedRectangle(cornerRadius: 12))
            SecureField("비밀번호", text: $password).textContentType(.password)
              .padding().background(Color(white: 0.95), in: RoundedRectangle(cornerRadius: 12))
            Button {
              Task {
                await chat.login(email, password: password)
                if chat.signedIn { password = "" }
              }
            } label: {
              Text(chat.busy ? "연결 중…" : "로그인").bold().foregroundStyle(.white)
                .frame(maxWidth: .infinity, minHeight: 50).background(Color.apricot, in: Capsule())
            }.disabled(
              chat.busy || password.isEmpty
                || email.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            if let issue = chat.issue { Text(issue).foregroundStyle(.red) }
            HStack {
              if health.state == .checking { ProgressView() }
              Text(health.state.rawValue).font(.footnote).foregroundStyle(.secondary)
              if health.state == .failed {
                Button("다시 연결") {
                  Task {
                    await health.connect()
                    await chat.restore()
                  }
                }
              }
            }
            if health.state == .checking { Text("첫 연결은 1분 정도 걸릴 수 있어요.").font(.footnote) }
          }.padding(22)
        }
      }
    }
    .background(Color.paper.ignoresSafeArea()).tint(.black).preferredColorScheme(.light)
    .task {
      await health.connect()
      if health.state == .ready { await chat.restore() }
    }
    .sheet(isPresented: $settings) {
      NavigationStack {
        Form {
          if chat.signedIn {
            Section {
              NavigationLink("우리 집 가전·조리도구 설정") { EquipmentSettings(model: chat) }
              NavigationLink("개인정보 설정") {
                Form {
                  Section("홈에서 부를 이름") {
                    TextField(
                      "이름 또는 별명",
                      text: Binding(get: { chat.displayName }, set: { chat.setDisplayName($0) })
                    )
                    .submitLabel(.done)
                    Text("‘님’을 빼고 입력하세요. 이 기기에서 계정별로 자동 저장돼요.").font(.caption)
                  }
                }.navigationTitle("개인정보 설정")
              }
            }
            Section("첫 살림 설정") {
              Button("처음 안내 다시 보기") {
                chat.setIntroComplete(false)
                settings = false
              }.disabled(chat.busy)
            }
            Section("메뉴") {
              NavigationLink("메뉴 순서 변경") { MenuEditor(model: chat) }
            }
          }
          Section("서버") {
            Text(base.absoluteString).textSelection(.enabled)
            Text(health.state.rawValue)
            #if DEBUG && targetEnvironment(simulator)
              Toggle("로컬 개발 서버", isOn: $useLocal).disabled(chat.busy || chat.signedIn)
            #endif
          }
          if chat.signedIn {
            Button("로그아웃", role: .destructive) {
              logout()
            }.foregroundStyle(.red).disabled(chat.busy)
          }
        }.navigationTitle("설정").navigationBarTitleDisplayMode(.inline)
          .toolbar { Button("닫기") { settings = false } }
      }
        .presentationDetents([.fraction(0.72), .large])
    }
  }
}
