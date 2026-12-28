import PhotosUI
import SwiftUI

struct IssueFollowup: View {
  @ObservedObject var model: ChatModel
  let turn: ChatModel.Turn
  var standalone = false
  @State private var expanded = false
  @State private var place = ""
  @State private var product = ""
  @State private var observation = ""
  @State private var photo: PhotosPickerItem?
  @State private var busy = false
  @State private var issue = ""
  @State private var reminder: ChatModel.Reminder?
  var body: some View {
    DisclosureGroup("사진·제품 정보로 다시 물어보기", isExpanded: $expanded) {
      VStack(alignment: .leading, spacing: 12) {
        let prior = model.turns.prefix(while: { $0.id != turn.id }).last(where: {
          $0.reply.type == "guide"
        })
        if let prior { Text("지난 상담 · " + prior.question).font(.footnote) }
        TextField("위치 (창문, 냉동실 등)", text: $place)
        TextField("제품 모델", text: $product)
        Text("개인정보를 가린 사진을 선택하면 서버와 OpenAI에 보냅니다.").font(.footnote)
        PhotosPicker("생활 문제 사진 추가", selection: $photo, matching: .images).disabled(busy)
        if busy { ProgressView() }
        if !issue.isEmpty { Text(issue).foregroundStyle(.red) }
        TextField("사진 관찰 내용 또는 추가 질문", text: $observation, axis: .vertical)
        Button("다시 물어보기") {
          let text = [
            standalone ? "생활 문제 해결 방법과 공식 출처를 알려줘" : turn.question, place, product, observation,
          ].filter { !$0.isEmpty }.joined(separator: " · ")
          if !model.send(text) { issue = "질문은 400자 이내로 입력하고 진행 중인 답변을 확인해 주세요." }
        }.disabled(
          busy || model.busy || model.pending != nil
            || (standalone && observation.isEmpty && product.isEmpty))
      }.textFieldStyle(.roundedBorder)
    }.onAppear { if standalone { expanded = true } }.onChange(of: photo) {
      Task { await inspect() }
    }
    Button("생활달력에 할 일 추가") {
      reminder = .init(
        title: turn.question.contains("결로") || turn.reply.message.contains("환기")
          ? "환기하기" : turn.question, category: "루틴", date: Date())
    }.sheet(item: $reminder) { item in ReminderEditor(item: item, model: model) }
  }
  private func inspect() async {
    busy = true
    defer { busy = false }
    issue = ""
    observation = ""
    struct Result: Decodable { let observation: String }
    do {
      guard let bytes = try await photo?.loadTransferable(type: Data.self),
        let image = UIImage(data: bytes), let data = PhotoEncoder.encode(image)
      else { throw APIError.invalid }
      let result: Result = try await model.food(
        "photos/inspect",
        JSONEncoder().encode(["kind": "issue", "jpeg": data.base64EncodedString()]))
      observation = result.observation
    } catch { issue = error.localizedDescription }
  }
}

struct IssueDesk: View {
  @ObservedObject var model: ChatModel
  @State private var first = 0
  private var latest: ChatModel.Turn? { model.turns.last(where: { $0.reply.type == "guide" }) }
  var body: some View {
    ScrollView {
      VStack(alignment: .leading, spacing: 16) {
        let initial = ChatModel.Turn(
          id: UUID(), question: "생활 문제 확인",
          reply: Card(
            version: 1, type: "guide", state: "ready", message: "", sources: nil, actions: [],
            data: nil))
        if let latest { Text("지난 상담 · " + latest.question).font(.footnote) }
        IssueFollowup(model: model, turn: initial, standalone: true)
        if model.busy { ProgressView("답변을 확인하고 있어요") }
        if let issue = model.issue { Text(issue) }
        ForEach(model.turns.dropFirst(first)) { turn in
          Text(turn.question).font(.headline)
          Text(turn.reply.message)
          if let sources = turn.reply.sources, !sources.isEmpty { GuideSources(sources: sources) }
        }
      }.padding()
    }.onAppear { first = model.turns.count }.background(Color.paper).navigationTitle("생활 문제 상담")
      .navigationBarTitleDisplayMode(.inline)
  }
}
