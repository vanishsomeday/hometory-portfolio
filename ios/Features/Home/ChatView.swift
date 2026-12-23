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

  @State private var selected: [UUID: Int] = [:]
  @State private var shortcuts = false
  @State private var cooking = false

  private var choices: [ChatChoice] {
    guard !focus, speech.phase == .idle, !model.busy, model.pending == nil else { return [] }
    if shortcuts || model.turns.isEmpty { return ChatChoice.home }
    if let turn = model.turns.last, !turn.reply.options.isEmpty {
      return selected[turn.id] == nil ? ChatChoice.contextual(turn.id, turn.reply) : []
    }
    let ids = Set(model.turns.last?.reply.actions.map(\.id) ?? [])
    return ids == ["cook", "delivery"] ? ChatChoice.meals : []
  }

  var body: some View {
    GeometryReader { geometry in
      VStack(spacing: 12) {
        ScrollViewReader { proxy in
          ScrollView {
            VStack(alignment: .leading, spacing: 18) {
              if model.turns.isEmpty && !model.busy {
                Text("오늘의 살림").font(.system(size: 27, weight: .bold)).frame(
                  maxWidth: .infinity, alignment: .leading)
              }
              ForEach(model.turns) { turn in
                Text(turn.question).fontWeight(.medium).padding(12)
                  .background(Color(white: 0.94), in: RoundedRectangle(cornerRadius: 16))
                  .frame(maxWidth: .infinity, alignment: .trailing)
                if let index = selected[turn.id], turn.reply.options.indices.contains(index) {
                  let option = turn.reply.options[index]
                  VStack(alignment: .leading, spacing: 12) {
                    if let recipe = option.recipe {
                      RecipeCard(recipe: recipe)
                    } else {
                      Text(option.label).font(.title3.bold())
                      Text(option.detail ?? "").textSelection(.enabled)
                    }
                    if turn.id == model.turns.last?.id {
                      Button {
                        focus = false
                        speech.cancel()
                        shortcuts = false
                        selected[turn.id] = nil
                      } label: {
                        Label("다른 후보 보기", systemImage: "square.grid.2x2").font(.subheadline.bold())
                          .frame(minHeight: 44)
                      }
                    }
                  }.id(turn.id)
                } else if turn.reply.type == "recipe", let recipe = turn.reply.data?.recipe {
                  RecipeCard(recipe: recipe).id(turn.id)
                } else if !turn.reply.options.isEmpty && turn.id != model.turns.last?.id {
                  Text(turn.reply.options.map(\.label).joined(separator: " · ")).foregroundStyle(
                    .secondary)
                } else {
                  Text(turn.reply.message).font(
                    turn.reply.type == "meal_selection" ? .title3.bold() : .body
                  ).textSelection(.enabled)
                }
                if let sources = turn.reply.sources, !sources.isEmpty {
                  GuideSources(sources: sources)
                }
              }
              if model.busy && model.partial.isEmpty {
                ProgressView(cooking ? "요리 추천을 준비하고 있어요…" : "확인 중…")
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
            .onChange(of: model.turns.count) {
              if let last = model.turns.last, last.reply.data?.recipe != nil {
                proxy.scrollTo(last.id, anchor: .top)
              } else {
                proxy.scrollTo("end", anchor: .bottom)
              }
            }
            .onChange(of: selected) {
              if let last = model.turns.last, selected[last.id] != nil {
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
          if !model.turns.isEmpty && !model.busy && model.pending == nil {
            Button {
              let close = shortcuts && !focus && speech.phase == .idle
              speech.cancel()
              focus = false
              shortcuts = !close
            } label: {
              Image(systemName: shortcuts && !focus ? "xmark" : "square.grid.2x2")
                .font(.title3).frame(width: 44, height: 44)
            }.accessibilityLabel(shortcuts && !focus ? "바로가기 닫기" : "바로가기 열기")
          }
          TextField("메시지 입력", text: $text, axis: .vertical).lineLimit(1...4).focused($focus)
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
              speech.start(draft: $text)
            } else {
              speech.stop()
            }
          } label: {
            Image(systemName: speech.phase == .idle ? "mic.fill" : "stop.circle.fill")
              .font(.title2).foregroundStyle(speech.phase == .idle ? Color.black : Color.red)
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
        }.padding(.leading, model.turns.isEmpty ? 20 : 6).padding(.trailing, 10).padding(
          .vertical, 3
        ).frame(minHeight: 50)
          .background(Color(white: 0.88), in: RoundedRectangle(cornerRadius: 25))
          .padding(.horizontal, 20).padding(.bottom, 8)
        if text.count > 400 { Text("400자 이하로 입력해 주세요.").font(.caption) }
      }
    }
    .sheet(item: $panel) { page in
      FoodView(model: model, initial: page)
    }
    .onChange(of: focus) { if focus { speech.cancel() } }
    .onChange(of: settingsOpen) { if settingsOpen { speech.cancel() } }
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

  private func choose(_ choice: ChatChoice) {
    guard !model.busy else { return }
    shortcuts = false
    switch choice {
    case .receipt: panel = .receipt
    case .stock: panel = .stock
    case .taste: panel = .taste
    case .meal: submit("식사 선택")
    case .option(let id, let index, _, _):
      guard let turn = model.turns.last, turn.id == id, turn.reply.options.indices.contains(index)
      else { return }
      selected[id] = index
    case .cook, .delivery:
      Task {
        cooking = choice == .cook
        defer { cooking = false }
        _ = await model.send(choice.label, action: choice == .cook ? "cook" : "delivery")
      }
    }
  }

  private func submit(_ value: String) {
    shortcuts = false
    focus = false
    speech.cancel()
    Task {
      if await model.send(value), text == value { text = "" }
    }
  }
}
