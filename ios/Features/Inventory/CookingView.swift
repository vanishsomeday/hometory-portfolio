import SwiftUI

struct CookingView: View {
  let model: ChatModel
  let recipe: Card.Recipe
  @State private var step = 0
  @State private var actionID = UUID()
  @State private var reviewing: StockReviewRequest?
  @State private var question = ""
  @State private var answer = ""
  @State private var waiting = false
  @StateObject private var speech = ChatSpeech()
  @State private var finished = false
  var body: some View {
    VStack(alignment: .leading, spacing: 14) {
      RecipeCard(recipe: recipe)
      if !recipe.instructions.isEmpty {
        DisclosureGroup("토리와 단계별 요리하기") {
          VStack(alignment: .leading, spacing: 12) {
            Text("\(step+1) / \(recipe.instructions.count)").font(.headline).foregroundStyle(
              Color.inkOrange)
            Text(recipe.instructions[step]).lineSpacing(5)
            HStack {
              Button("이전") {
                step -= 1
                answer = ""
              }.disabled(step == 0)
              Spacer()
              Button("다음") {
                step += 1
                answer = ""
              }.disabled(step + 1 == recipe.instructions.count)
            }.disabled(waiting)
            if !answer.isEmpty { Text(answer).textSelection(.enabled) }
            HStack {
              TextField("이 단계에서 궁금한 점", text: $question, axis: .vertical)
              Button {
                if speech.phase == .idle { speech.start(draft: $question) } else { speech.stop() }
              } label: {
                Image(systemName: speech.phase == .idle ? "mic" : "stop.fill")
              }.accessibilityLabel("음성 질문")
              Button("질문") { Task { await ask() } }.disabled(
                waiting || question.isEmpty || speech.phase != .idle)
            }.padding().raised()
            if waiting { ProgressView() }
            if let issue = speech.issue { Text(issue) }
          }
        }
      }
      if !recipe.available.isEmpty {
        Button {
          reviewing = StockReviewRequest(
            id: actionID, title: recipe.title + " 조리 완료", recipe: recipe)
        } label: {
          Text(finished ? "재고 반영 완료" : "다 만들었어요 · 사용량 확인").houseAction()
        }.disabled(finished)
      }
    }.sheet(item: $reviewing) { request in
      StockReview(model: model, request: request) { finished = true }
    }
    .onDisappear { speech.cancel() }
  }
  private func ask() async {
    guard !waiting else { return }
    waiting = true
    defer { waiting = false }
    do {
      answer = try await model.cookingAnswer(recipe, step: step, question: question)
      question = ""
    } catch { answer = error.localizedDescription }
  }
}

struct ProposalButton: View {
  let model: ChatModel
  let turn: ChatModel.Turn
  @State private var review: StockReviewRequest?
  var body: some View {
    if let result = turn.result {
      Label(result, systemImage: "checkmark.circle.fill").foregroundStyle(Color.pineInk)
    } else if let items = turn.reply.data?.changes, !items.isEmpty {
      Button {
        review = StockReviewRequest(id: turn.id, title: turn.question, suggestions: items)
      } label: {
        Text("수량 확인 및 수정").houseAction()
      }
      .sheet(item: $review) { request in StockReview(model: model, request: request) }
    }
  }
}
