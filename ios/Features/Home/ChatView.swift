import AVFoundation
import SwiftUI

struct ChatView: View {
  @ObservedObject var model: ChatModel
  @FocusState private var focus: Bool
  @State private var text = ""
  @State private var panel: FoodPanel?
  let settingsOpen: Bool
  @StateObject private var speech = ChatSpeech()
  @Environment(\.scenePhase) private var scenePhase

  @State private var walk: ChatModel.Turn?
  let listen: Bool
  let startTyping: Bool
  @State private var started = false
  @State private var reviewing = false
  @State private var dismissedVoice = false
  init(
    model: ChatModel, settingsOpen: Bool, initial: String = "", listen: Bool = false,
    keyboard: Bool = false
  ) {
    self.model = model
    self.settingsOpen = settingsOpen
    self.listen = listen
    self.startTyping = keyboard || !initial.isEmpty
    _text = State(initialValue: initial)
  }
  @State private var shortcuts = false

  private var choices: [ChatChoice] {
    guard !focus, !reviewing, speech.phase == .idle, !model.busy, model.pending == nil
    else { return [] }
    if shortcuts { return ChatChoice.home }
    guard text.isEmpty else { return [] }
    if model.conversation.isEmpty { return [] }
    if let turn = model.conversation.last, !turn.reply.options.isEmpty {
      return turn.selected == nil ? ChatChoice.contextual(turn.id, turn.reply) : []
    }
    let ids = Set(model.conversation.last?.reply.actions.map(\.id) ?? [])
    return ids == ["cook", "delivery"] ? ChatChoice.meals : []
  }

  var body: some View {
    GeometryReader { geometry in
      VStack(spacing: 12) {
        ScrollViewReader { proxy in
          ScrollView {
            LazyVStack(alignment: .leading, spacing: 18) {
              if model.conversation.isEmpty && model.outgoing == nil && !model.busy {
                VStack(spacing: 12) {
                  ToriPortrait()
                  Text("안녕하세요! 저는 토리예요.").font(.title3.bold())
                  Text("무엇이든 편하게 물어보세요.").foregroundStyle(Color.noteInk)
                }.frame(maxWidth: .infinity).padding(.vertical, 24)
              }
              ForEach(model.conversation) { turn in
                questionBubble(turn.question)
                if let index = turn.selected, turn.reply.options.indices.contains(index) {
                  let option = turn.reply.options[index]
                  VStack(alignment: .leading, spacing: 12) {
                    if let recipe = option.recipe {
                      CookingView(model: model, recipe: recipe)
                    } else {
                      Text(option.label).font(.title3.bold())
                      Text(option.detail ?? "").textSelection(.enabled)
                    }
                    if turn.id == model.conversation.last?.id {
                      Button {
                        focus = false
                        speech.cancel()
                        shortcuts = false
                        model.select(nil, for: turn.id)
                      } label: {
                        Label("다른 후보 보기", systemImage: "square.grid.2x2").font(.subheadline.bold())
                          .frame(minHeight: 44)
                      }
                    }
                  }.id(turn.id)
                } else if turn.reply.type == "recipe", let recipe = turn.reply.data?.recipe {
                  CookingView(model: model, recipe: recipe).id(turn.id)
                } else if !turn.reply.options.isEmpty && turn.id != model.conversation.last?.id {
                  Text(turn.reply.options.map(\.label).joined(separator: " · ")).foregroundStyle(
                    .secondary)
                } else {
                  Text(turn.reply.message).font(
                    turn.reply.type == "meal_selection" ? .title3.bold() : .body
                  ).lineSpacing(5).fixedSize(horizontal: false, vertical: true)
                    .padding(14).background(.white, in: RoundedRectangle(cornerRadius: 13))
                    .textSelection(.enabled)
                }
                ProposalButton(model: model, turn: turn)
                if turn.id == model.conversation.last?.id {
                  if turn.reply.type == "meal_selection" {
                    MealContextView(model: model) { panel = .taste }
                  }
                  if turn.reply.type == "recipe", let reasons = turn.reply.data?.priority,
                    !reasons.isEmpty
                  {
                    Text("먼저 쓸 재료 · " + reasons.joined(separator: " · ")).font(.subheadline.bold())
                  }
                  if turn.reply.type == "guide" { IssueFollowup(model: model, turn: turn) }
                }
                if turn.reply.type == "walk" {
                  if let summary = turn.walkSummary { Text(summary).font(.headline) }
                  Button {
                    walk = turn
                  } label: {
                    Label("실제 산책 경로 보기", systemImage: "figure.walk").houseAction()
                  }
                }
                if let sources = turn.reply.sources, !sources.isEmpty {
                  GuideSources(sources: sources)
                }
              }
              if let message = model.outgoing {
                questionBubble(message.question).id(message.id)
                if !model.busy && model.pending == nil {
                  Button("다시 편집") {
                    if let original = model.takeFailedQuestion() {
                      text = original
                      focus = true
                    }
                  }.disabled(!text.isEmpty || speech.phase != .idle)
                }
              }
              if model.busy && model.partial.isEmpty {
                ProgressView(model.outgoing?.action == "cook" ? "요리 추천을 준비하고 있어요…" : "확인 중…")
              }
              if !model.partial.isEmpty { Text(model.partial) }
              if let issue = model.issue { Text(issue).foregroundStyle(.red).font(.footnote) }
              if model.pending != nil && !model.busy {
                HStack {
                  Button("결과 확인") { Task { await model.recover() } }
                  Spacer()
                  Button("조회 그만하기") { model.dismissPending() }
                }
              }
              Color.clear.frame(height: 1).id("end")
            }.padding(.horizontal, 22).padding(.top, 20)
          }.scrollDismissesKeyboard(.interactively)
            .onAppear {
              if !model.conversation.isEmpty || model.outgoing != nil {
                proxy.scrollTo("end", anchor: .bottom)
              }
            }
            .onChange(of: model.outgoing?.id) {
              if model.outgoing != nil { proxy.scrollTo("end", anchor: .bottom) }
            }
            .onChange(of: model.conversation.count) {
              if let last = model.conversation.last, last.reply.type == "walk" { walk = last }
              if let last = model.conversation.last, last.reply.data?.recipe != nil {
                proxy.scrollTo(last.id, anchor: .top)
              } else {
                proxy.scrollTo("end", anchor: .bottom)
              }
            }
            .onChange(of: model.conversation.last?.selected) {
              if let last = model.conversation.last, last.selected != nil {
                proxy.scrollTo(last.id, anchor: .top)
              }
            }
            .onChange(of: choices) {
              if !choices.isEmpty { proxy.scrollTo("end", anchor: .bottom) }
            }
            .onChange(of: focus) { if focus { proxy.scrollTo("end", anchor: .bottom) } }
            .onChange(of: model.partial) { proxy.scrollTo("end") }
        }
        if speech.phase != .idle || reviewing {
          VStack(spacing: 16) {
            HStack {
              Text(reviewing ? "보낼 내용 확인" : "음성으로 추가").font(.title3.bold())
              Spacer()
              Button {
                dismissedVoice = true
                speech.cancel()
                reviewing = false
              } label: {
                Image(systemName: "xmark").frame(width: 44, height: 44)
              }.accessibilityLabel("음성 입력 닫기")
            }
            if speech.phase != .idle {
              Image(systemName: "waveform").font(.title).foregroundStyle(Color.apricot)
            }
            Text(text.isEmpty ? "말씀해 주세요" : text).font(.headline).lineLimit(3).frame(
              maxWidth: .infinity, minHeight: 54
            ).background(Color(white: 0.95), in: RoundedRectangle(cornerRadius: 10))
            if reviewing {
              HStack {
                Button("직접 수정") {
                  reviewing = false
                  focus = true
                }.houseAction(primary: false)
                Button("보내기") {
                  reviewing = false
                  submit(text)
                }.houseAction().disabled(model.busy || model.pending != nil || text.count > 400)
              }
            } else {
              Button {
                speech.stop()
              } label: {
                Image(systemName: "stop.fill").foregroundStyle(.white).frame(width: 50, height: 50)
                  .background(Color.apricot, in: Circle())
              }.accessibilityLabel("녹음 끝내기")
            }
          }.padding(.horizontal, 20).padding(.bottom, 10).background(
            .white, in: RoundedRectangle(cornerRadius: 28))
        }
        if !choices.isEmpty {
          ChoiceGrid(choices: choices, space: geometry.size, select: choose)
            .layoutPriority(1)
        }
        if let issue = speech.issue {
          HStack {
            Text(issue).font(.caption)
            if speech.needsSettings, let url = URL(string: UIApplication.openSettingsURLString) {
              Link("설정 열기", destination: url).font(.caption.bold())
            }
          }.padding(.horizontal)
        }
        if speech.phase != .idle {
          Text(
            speech.phase == .listening
              ? "듣고 있어요 · 다시 누르면 멈춰요" : speech.phase == .preparing ? "마이크 준비 중…" : "문장 정리 중…"
          ).font(.caption)
        }
        HStack(spacing: 4) {
          if !model.busy && model.pending == nil {
            Button {
              let close = shortcuts && !focus && speech.phase == .idle
              speech.cancel()
              focus = false
              shortcuts = !close
            } label: {
              Image(systemName: shortcuts && !focus ? "xmark" : "plus")
                .foregroundStyle(Color.inkOrange).font(.title2).frame(width: 44, height: 44)
            }.accessibilityLabel(shortcuts && !focus ? "바로가기 닫기" : "바로가기 열기")
          }
          TextField("토리에게 이야기해 보세요", text: $text, axis: .vertical).lineLimit(1...4).focused($focus)
            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
            .contentShape(Rectangle())
            .simultaneousGesture(
              TapGesture().onEnded {
                speech.cancel()
                focus = true
              })
          Button {
            if speech.phase == .idle {
              focus = false
              dismissedVoice = false
              speech.start(draft: $text)
            } else {
              speech.stop()
            }
          } label: {
            Image(systemName: speech.phase == .idle ? "mic.fill" : "stop.circle.fill")
              .font(.title2).foregroundStyle(speech.phase == .idle ? Color.apricot : Color.red)
              .frame(width: 44, height: 44).contentShape(Rectangle())
          }
          .accessibilityLabel(speech.phase == .idle ? "음성 입력 시작" : "음성 입력 중지")
          .disabled(speech.phase == .finishing)
          if !text.isEmpty {
            Button {
              submit(text)
            } label: {
              Image(systemName: "arrow.up.circle.fill").font(.title)
            }
            .accessibilityLabel("보내기")
            .disabled(
              speech.phase != .idle || model.busy || model.pending != nil || text.count > 400
                || text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
          }
        }.padding(.leading, 6).padding(.trailing, 10).padding(
          .vertical, 3
        ).frame(minHeight: 50)
          .raised(25)
          .padding(.horizontal, 20).padding(.bottom, 8)
        if text.count > 400 { Text("400자 이하로 입력해 주세요.").font(.caption) }
      }
    }
    .sheet(item: $walk) { turn in
      NavigationStack {
        WalkingView(
          model: model, origin: turn.id == model.conversation.last?.id ? model.lastOrigin : "",
          minutes: turn.walkMinutes ?? turn.reply.data?.minutes ?? 30
        ) { summary, minutes, origin in
          model.recordWalk(summary, minutes: minutes, origin: origin, id: turn.id)
        }.toolbar { Button("닫기") { walk = nil } }
      }.presentationDetents([.large])
    }
    .sheet(item: $panel) { page in
      FoodView(model: model, initial: page)
    }
    .onAppear {
      guard !started else { return }
      started = true
      if listen { speech.start(draft: $text) } else if startTyping { focus = true }
    }
    .onChange(of: speech.phase) { before, after in
      if after == .idle && !dismissedVoice && before != .preparing && !focus
        && !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
      {
        reviewing = true
      }
    }
    .onChange(of: focus) {
      if focus {
        reviewing = false
        speech.cancel()
      }
    }
    .onReceive(NotificationCenter.default.publisher(for: Notification.Name("resumeToriVoice"))) {
      _ in
      if !settingsOpen && speech.phase == .idle {
        focus = false
        dismissedVoice = false
        speech.start(draft: $text)
      }
    }
    .onChange(of: settingsOpen) {
      if settingsOpen {
        focus = false
        speech.cancel()
      }
    }
    .onChange(of: scenePhase) {
      if scenePhase == .background || (scenePhase == .inactive && speech.phase == .listening) {
        speech.cancel()
      }
    }
    .onReceive(NotificationCenter.default.publisher(for: AVAudioSession.interruptionNotification)) {
      _ in
      speech.cancel()
    }
    .onDisappear { speech.cancel() }
  }

  private func questionBubble(_ question: String) -> some View {
    Text(question).fontWeight(.medium).lineSpacing(4).padding(12)
      .background(Color.apricot.opacity(0.22), in: RoundedRectangle(cornerRadius: 16))
      .frame(maxWidth: .infinity, alignment: .trailing)
      .textSelection(.enabled)
  }

  private func choose(_ choice: ChatChoice) {
    guard !model.busy else { return }
    shortcuts = false
    switch choice {
    case .receipt: panel = .receipt
    case .stock: panel = .stock
    case .taste: panel = .taste
    case .meal: submit("식사 선택")
    case .option(let id, let index, _, _):
      guard let turn = model.conversation.last, turn.id == id,
        turn.reply.options.indices.contains(index)
      else { return }
      model.select(index, for: id)
    case .cook, .delivery:
      model.send(choice.label, action: choice == .cook ? "cook" : "delivery")
    }
  }

  private func submit(_ value: String) {
    guard model.send(value) else { return }
    if text == value { text = "" }
    reviewing = false
    shortcuts = false
    focus = false
    speech.cancel()
  }
}
