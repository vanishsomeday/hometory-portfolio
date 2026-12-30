import SwiftUI

private struct ReplyWait: View {
  let label: String
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @State private var start = Date()

  var body: some View {
    HStack(spacing: 9) {
      TimelineView(.animation(minimumInterval: 1.0 / 60, paused: reduceMotion)) { tick in
        let turns = reduceMotion ? 0 : tick.date.timeIntervalSince(start) / 0.9
        Circle().trim(from: 0.125, to: 0.875)
          .stroke(Color.inkOrange, style: StrokeStyle(lineWidth: 2.5, lineCap: .round))
          .rotationEffect(.degrees(turns * 360))
      }
      .frame(width: 16, height: 16).padding(1).accessibilityHidden(true)
      Text(label).font(.subheadline).foregroundStyle(Color.noteInk)
        .fixedSize(horizontal: false, vertical: true)
    }
  }
}

struct ChatView: View {
  @ObservedObject var model: ChatModel
  @FocusState private var focus: Bool
  @State private var text = ""
  @State private var receiptTurn: ChatModel.Turn?
  @State private var panel: FoodPanel?
  let settingsOpen: Bool
  @State private var recording = false
  let listen: Bool
  let startTyping: Bool
  @State private var started = false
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
    guard !focus, !recording, !model.busy, model.pending == nil
    else { return [] }
    if shortcuts { return ChatChoice.home }
    guard text.isEmpty else { return [] }
    if model.conversation.isEmpty { return [] }
    if model.conversation.last?.reply.data?.recipe != nil { return [] }
    if let turn = model.conversation.last, !turn.reply.options.isEmpty {
      return turn.selected == nil ? ChatChoice.contextual(turn.id, turn.reply) : []
    }
    let ids = Set(model.conversation.last?.reply.actions.map(\.id) ?? [])
    return ids == ["cook", "clear_fridge"] ? ChatChoice.meals : []
  }

  var body: some View {
    GeometryReader { geometry in
      VStack(spacing: 12) {
        ScrollViewReader { proxy in
          ScrollView {
            LazyVStack(alignment: .leading, spacing: 18) {
              if model.conversation.isEmpty && model.outgoing == nil && !model.busy {
                VStack(spacing: 12) {
                  ToriPortrait().modifier(ToriStoryTrigger())
                  Text("안녕하세요, 토리예요!").font(.title3.bold())
                  Text("취향이나 집에 있는 도구를 알려 주세요.").foregroundStyle(Color.noteInk)
                }.frame(maxWidth: .infinity).padding(.vertical, 24)
              }
              if model.before != nil, let room = model.currentRoom {
                Button("이전 대화 불러오기") {
                  Task { await model.loadRoom(room, older: true) }
                }.disabled(model.busy)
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
                    if turn.id == model.conversation.last?.id && turn.reply.options.count > 1 {
                      Button {
                        focus = false
                        shortcuts = false
                        model.select(nil, for: turn.id)
                      } label: {
                        Label("다른 후보 보기", systemImage: "square.grid.2x2").font(.subheadline.bold())
                          .frame(minHeight: 44)
                      }
                    }
                  }.id(turn.id)
                } else if turn.reply.type == "recipe", let recipe = turn.reply.data?.recipe {
                  Text(turn.reply.message).textSelection(.enabled)
                  CookingView(model: model, recipe: recipe).id(turn.id)
                } else if !turn.reply.options.isEmpty && turn.id != model.conversation.last?.id {
                  Text(turn.reply.options.map(\.label).joined(separator: " · ")).foregroundStyle(
                    .secondary)
                } else if turn.reply.data?.changes?.isEmpty != false {
                  Text(verbatim: turn.reply.message).foregroundStyle(Color.chagokBlack).font(
                    turn.reply.type == "meal_selection" ? .title3.bold() : .body
                  ).lineSpacing(5).fixedSize(horizontal: false, vertical: true)
                    .padding(14).background(.white, in: RoundedRectangle(cornerRadius: 13))
                    .textSelection(.enabled)
                }
                if turn.archived == true && ["receipt", "confirmation"].contains(turn.reply.type) {
                  Text("이전 요청입니다. 저장 여부는 냉장노트와 살림지갑에서 확인해 주세요.").font(.footnote)
                } else if turn.reply.type == "receipt" {
                  Button(turn.reply.data?.expense == nil ? "영수증 등록" : "지출 확인 및 수정") {
                    receiptTurn = turn
                  }.houseAction()
                }
                if turn.archived != true { ProposalButton(model: model, turn: turn) }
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
                if let sources = turn.reply.sources, !sources.isEmpty {
                  GuideSources(sources: sources)
                }
              }
              if let message = model.outgoing,
                !model.conversation.contains(where: { $0.id == message.id })
              {
                questionBubble(message.question).id("pending-" + message.id.uuidString)
                if !model.busy && model.pending == nil {
                  HStack(spacing: 24) {
                    Button("다시 보내기") {
                      if let original = model.takeFailedQuestion() {
                        model.send(original, action: message.action)
                      }
                    }
                    Button("다시 편집") {
                      if let original = model.takeFailedQuestion() {
                        text = original
                        focus = true
                      }
                    }.disabled(!text.isEmpty)
                  }.font(.subheadline.bold()).frame(minHeight: 44)
                }
              }
              if model.busy && model.partial.isEmpty {
                if model.outgoing == nil {
                  ReplyWait(label: "확인 중…")
                } else {
                  ReplyWait(label: model.outgoing?.action == "cook"
                    ? "요리 추천을 준비하고 있어요…" : "토리가 답변을 준비하고 있어요…")
                }
              }
              if !model.partial.isEmpty {
                Text(verbatim: model.partial).foregroundStyle(Color.chagokBlack).lineSpacing(5)
                  .fixedSize(
                    horizontal: false, vertical: true
                  )
                  .padding(14).background(.white, in: RoundedRectangle(cornerRadius: 13))
              }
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
            .onChange(of: model.conversation.last?.id) {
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
        if !choices.isEmpty {
          ChoiceGrid(choices: choices, space: geometry.size, select: choose)
            .layoutPriority(1)
        }
        HStack(spacing: 4) {
          if !model.busy && model.pending == nil {
            Button {
              let close = shortcuts && !focus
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
          Button {
            focus = false
            recording = true
          } label: {
            Image(systemName: "mic.fill").font(.title2).foregroundStyle(Color.apricot)
              .frame(width: 44, height: 44).contentShape(Rectangle())
          }.accessibilityLabel("음성 입력 시작").disabled(model.busy || model.pending != nil)
          if !text.isEmpty {
            Button {
              submit(text)
            } label: {
              Image(systemName: "arrow.up.circle.fill").font(.title)
            }
            .accessibilityLabel("보내기")
            .disabled(
              model.busy || model.pending != nil || text.count > 400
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
    .sheet(item: $receiptTurn) { turn in
      FoodView(model: model, initial: .receipt, expense: turn.reply.data?.expense, request: turn.id)
    }
    .sheet(item: $panel) { page in
      FoodView(model: model, initial: page)
    }
    .onAppear {
      guard !started else { return }
      started = true
      if listen { recording = true } else if startTyping { focus = true }
    }
    .sheet(isPresented: $recording) {
      VoiceEntry(model: model, initial: text) { words in
        text = words
        submit(words)
      } saved: {
        text = ""
      }
    }
    .onReceive(NotificationCenter.default.publisher(for: Notification.Name("resumeToriVoice"))) {
      _ in
      if !settingsOpen && !recording {
        focus = false
        recording = true
      }
    }
    .onChange(of: settingsOpen) { if settingsOpen { focus = false } }
  }

  private func questionBubble(_ question: String) -> some View {
    Text(verbatim: question).foregroundStyle(Color.chagokBlack).fontWeight(.medium).lineSpacing(4)
      .padding(12)
      .background(Color.softApricot, in: RoundedRectangle(cornerRadius: 16))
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
    case .memory: submit("기억 보여줘")
    case .option(let id, let index, _, _):
      guard let turn = model.conversation.last, turn.id == id,
        turn.reply.options.indices.contains(index)
      else { return }
      if turn.reply.isReplyPrompt { submit(choice.label) } else { model.select(index, for: id) }
    case .cook, .clearFridge:
      model.send(choice.label, action: choice == .cook ? "cook" : "clear_fridge")
    }
  }

  private func submit(_ value: String) {
    guard model.send(value) else { return }
    if text == value { text = "" }
    shortcuts = false
    focus = false
  }
}
