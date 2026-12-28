import SwiftUI

struct ToriHistory: View {
  @ObservedObject var model: ChatModel
  @Binding var detail: ChatModel.Turn?
  @Binding var filter: String
  let open: () -> Void
  @State private var deletion = Set<UUID>()
  @State private var confirm = false
  @State private var failed = false

  private func requestDeletion(_ entries: [ChatModel.Turn]) {
    deletion = Set(entries.map(\.id))
    confirm = true
  }

  private func category(_ turn: ChatModel.Turn) -> String {
    switch turn.reply.type {
    case "recipe", "meal_selection", "delivery": return "식사"
    case "inventory", "confirmation": return "냉장고"
    case "budget": return "지출"
    default:
      for (label, words) in [
        ("냉장고", ["냉장", "재고", "재료"]), ("식사", ["배달", "식사", "먹", "요리"]), ("지출", ["식비", "예산", "지출"]),
      ] where words.contains(where: turn.question.contains) { return label }
      return "생활"
    }
  }
  var body: some View {
    let filtered = model.turns.filter { filter == "전체" || category($0) == filter }
    let grouped = Dictionary(grouping: filtered) { Calendar.current.startOfDay(for: $0.date) }
    VStack(alignment: .leading, spacing: 7) {
      HStack {
        Text("토리와 나눈 이야기").font(.title3.bold()).foregroundStyle(Color.inkOrange)
        Spacer()
        if !filtered.isEmpty {
          Button(filter == "전체" ? "전체 삭제" : "분류 삭제", role: .destructive) {
            requestDeletion(filtered)
          }.font(.footnote.bold()).frame(minHeight: 44).disabled(!model.canDeleteHistory)
        }
      }
      Text("이 기기에서 토리에게 했던 말과 답변을 모았어요.").font(.footnote).foregroundStyle(.secondary)
    }
    .alert("대화 \(deletion.count)건을 삭제할까요?", isPresented: $confirm) {
      Button("취소", role: .cancel) {}
      Button("삭제", role: .destructive) {
        do {
          try model.deleteHistory(deletion)
          if let selected = detail, deletion.contains(selected.id) { detail = nil }
        } catch { failed = true }
      }
    } message: {
      Text("이 기기에서 선택한 질문과 답변을 지우면 되돌릴 수 없어요. 재고, 지출, 일정은 그대로 남아요.")
    }
    .alert("대화를 삭제하지 못했어요", isPresented: $failed) {
      Button("확인", role: .cancel) {}
    } message: {
      Text("진행 중인 요청이나 기기의 저장 공간을 확인하고 다시 시도해 주세요.")
    }
    HStack(spacing: 6) {
      ForEach(["전체", "냉장고", "식사", "지출", "생활"], id: \.self) { label in
        Button {
          filter = label
        } label: {
          Text(label).font(.footnote).bold(filter == label).frame(
            maxWidth: .infinity, minHeight: 40
          )
          .background(filter == label ? Color.apricot : .white, in: Capsule()).shadow(
            color: .apricot.opacity(0.16), radius: 4, y: 2)
        }
      }
    }
    if filtered.isEmpty { Button("아직 대화가 없어요. 토리에게 물어보기") { open() }.font(.subheadline) }
    ForEach(grouped.keys.sorted(by: >), id: \.self) { day in
      let entries = grouped[day] ?? []
      VStack(spacing: 0) {
        HStack {
          Text(
            Calendar.current.isDateInToday(day)
              ? "오늘"
              : Calendar.current.isDateInYesterday(day)
                ? "어제" : day.formatted(date: .abbreviated, time: .omitted)
          ).font(.headline)
          Spacer()
          Text("\(entries.count)건").font(.caption)
        }.padding(.bottom, 10)
        Divider()
        ForEach(entries.reversed()) { turn in
          HStack(spacing: 4) {
            Button {
              detail = turn
            } label: {
              HStack(spacing: 14) {
                Text(turn.date, format: .dateTime.hour(.twoDigits(amPM: .omitted)).minute()).font(
                  .caption
                ).foregroundStyle(.secondary)
                VStack(alignment: .leading, spacing: 5) {
                  Text(category(turn) + (turn.result.map { " · 반영 완료 · " + $0 } ?? "")).font(
                    .footnote.bold()
                  ).foregroundStyle(Color.inkOrange)
                  Text("“\(turn.question)”").font(.body.weight(.medium)).lineLimit(2)
                }
                Spacer()
                Image(systemName: "chevron.right").font(.caption2)
              }.frame(minHeight: 62).contentShape(Rectangle())
            }
            Button(role: .destructive) {
              requestDeletion([turn])
            } label: {
              Image(systemName: "trash").frame(width: 44, height: 44).contentShape(Rectangle())
            }.accessibilityLabel("\(turn.question) 대화 삭제").disabled(!model.canDeleteHistory)
          }
          Divider()
        }
      }
    }
  }
}
struct LogDetail: View {
  @ObservedObject var model: ChatModel
  let turn: ChatModel.Turn
  let stock: () -> Void
  @Environment(\.dismiss) private var dismiss
  var body: some View {
    NavigationStack {
      ScrollView {
        VStack(alignment: .leading, spacing: 18) {
          Text(turn.date.formatted()).font(.caption).foregroundStyle(.secondary)
          Text("토리로그 상세").font(.title3.bold())
          ToriPortrait(done: true).frame(maxWidth: .infinity)
          Text(
            turn.result != nil ? "반영 완료" : turn.reply.data?.changes == nil ? "답변 완료" : "수량 확인 필요"
          ).font(.headline).foregroundStyle(Color.apricot).frame(maxWidth: .infinity)
          VStack(alignment: .leading, spacing: 8) {
            Text("내가 한 말").font(.caption)
            Text(turn.question).bold()
          }.frame(maxWidth: .infinity, alignment: .leading).padding().background(
            Color(white: 0.95), in: RoundedRectangle(cornerRadius: 10))
          Text(turn.reply.message).textSelection(.enabled)
          ProposalButton(model: model, turn: model.turns.first(where: { $0.id == turn.id }) ?? turn)
          if let selected = turn.selected, turn.reply.options.indices.contains(selected) {
            Text("선택 · " + turn.reply.options[selected].label).font(.headline)
          }
          ForEach(turn.reply.options.indices, id: \.self) { i in
            let option = turn.reply.options[i]
            DisclosureGroup(option.label) {
              if let recipe = option.recipe {
                CookingView(model: model, recipe: recipe)
              } else {
                Text(option.detail ?? "")
              }
            }
          }
          if let sources = turn.reply.sources, !sources.isEmpty { GuideSources(sources: sources) }
          Button("냉장노트 보기", action: stock).houseAction()
        }.padding(20)
      }.background(Color.paper).navigationTitle("토리로그").navigationBarTitleDisplayMode(.inline)
        .toolbar { Button("닫기") { dismiss() } }
    }
  }
}
