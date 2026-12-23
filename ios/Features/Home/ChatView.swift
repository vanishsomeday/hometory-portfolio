import SwiftUI

struct ChatView: View {
  @ObservedObject var model: ChatModel
  @FocusState private var focus: Bool
  @State private var text = ""
  @State private var dictationTip = false

  var body: some View {
    VStack(spacing: 12) {
      ScrollViewReader { proxy in
        ScrollView {
          VStack(alignment: .leading, spacing: 18) {
            Text("오늘의 살림").font(.system(size: 27, weight: .bold)).frame(
              maxWidth: .infinity, alignment: .leading)
            if model.turns.isEmpty && !model.busy && model.pending == nil {
              Button {
                submit("오늘 뭐 먹지")
              } label: {
                VStack(alignment: .leading, spacing: 10) {
                  Text("식사 선택").font(.footnote.bold())
                  Text("“오늘 뭐 먹지?”").font(.title2.bold())
                }.frame(maxWidth: .infinity, alignment: .leading)
                  .padding(17).background(
                    Color(white: 0.95), in: RoundedRectangle(cornerRadius: 12))
              }
            }
            ForEach(model.turns) { turn in
              Text(turn.question).fontWeight(.medium).padding(12)
                .background(Color(white: 0.94), in: RoundedRectangle(cornerRadius: 16))
                .frame(maxWidth: .infinity, alignment: .trailing)
              Text(turn.reply.message).font(
                turn.reply.type == "meal_selection" ? .title2.bold() : .body
              )
              .textSelection(.enabled)
              ForEach(turn.reply.actions.filter { ["cook", "delivery"].contains($0.id) }) {
                action in
                Divider()
                Button {
                  Task { _ = await model.send(action.label, action: action.id) }
                } label: {
                  HStack(spacing: 12) {
                    Image(action.id == "cook" ? "Cook" : "Bag").resizable().scaledToFit().frame(
                      width: 16, height: 16)
                    Text(action.label).fontWeight(.semibold)
                    Spacer()
                    Image(systemName: "chevron.right").font(.caption)
                  }.frame(minHeight: 44)
                }.disabled(model.busy || model.pending != nil)
              }
              if !turn.reply.actions.isEmpty {
                HStack {
                  Image("Info")
                  Text("메뉴를 봐도 재고와 지출은 바뀌지 않아요.").font(.footnote)
                }
              }
            }
            if model.busy && model.partial.isEmpty { ProgressView("확인 중…") }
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
          .onChange(of: model.turns.count) { proxy.scrollTo("end") }
          .onChange(of: model.partial) { proxy.scrollTo("end") }
      }
      if !focus {
        Button {
          dictationTip = true
          focus = true
        } label: {
          VStack(spacing: 4) {
            Image("Voice").resizable().frame(width: 22, height: 22).frame(width: 46, height: 46)
              .background(Color(white: 0.08), in: Circle())
            Text("음성으로 추가").font(.caption.bold())
          }
        }
      }
      if focus && dictationTip { Text("키보드의 마이크를 눌러 받아쓰세요.").font(.caption) }
      HStack {
        TextField("메시지 입력", text: $text, axis: .vertical).lineLimit(1...4).focused($focus)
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
      }.padding(.horizontal, 20).padding(.vertical, 8).frame(minHeight: 50)
        .background(Color(white: 0.88), in: RoundedRectangle(cornerRadius: 25))
        .padding(.horizontal, 20).padding(.bottom, 8)
      if text.count > 400 { Text("400자 이하로 입력해 주세요.").font(.caption) }
    }
  }

  private func submit(_ value: String) {
    focus = false
    dictationTip = false
    Task {
      if await model.send(value), text == value { text = "" }
    }
  }
}
