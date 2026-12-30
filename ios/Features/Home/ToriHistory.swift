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

  var body: some View {
    let filtered = model.turns.filter { filter == "전체" || $0.category == filter }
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
      Text("토리와 나눈 이야기를 주제별로 모아 뒀어요.").font(.footnote).foregroundStyle(.secondary)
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
      Text("이 기기에서 선택한 질문과 답변을 지우면 되돌릴 수 없어요. 재고와 지출은 그대로 남아요.")
    }
    .alert("대화를 삭제하지 못했어요", isPresented: $failed) {
      Button("확인", role: .cancel) {}
    } message: {
      Text("진행 중인 요청이나 기기의 저장 공간을 확인하고 다시 시도해 주세요.")
    }
    HistoryFilters(filter: $filter)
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
                  Text(turn.category + (turn.result.map { " · 반영 완료 · " + $0 } ?? "")).font(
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

struct HistorySheet: View {
  @ObservedObject var model: ChatModel
  let newChat: () -> Void
  let stock: () -> Void
  @Environment(\.dismiss) private var dismiss
  @State private var local = false
  @State private var filter = "전체"
  @State private var detail: ChatModel.Turn?
  @State private var rows = [ChatModel.HistoryPage.Row]()
  @State private var before: UUID?
  @State private var loading = false
  @State private var failed = false
  @State private var removal: ChatModel.HistoryPage.Row?
  @State private var deleteFailed = false
  @State private var showingStock = false

  private func load() async {
    guard !loading else { return }
    loading = true
    defer { loading = false }
    do {
      let page = try await model.historyPage(before: before)
      rows.append(contentsOf: page.turns.reversed())
      before = page.before
      failed = false
    } catch { failed = true }
  }

  var body: some View {
    NavigationStack {
      ScrollView {
        LazyVStack(alignment: .leading, spacing: 14) {
          Picker("기록 위치", selection: $local) {
            Text("계정").tag(false)
            Text("이 기기").tag(true)
          }.pickerStyle(.segmented)
          if local {
            ToriHistory(model: model, detail: $detail, filter: $filter) {
              dismiss()
              newChat()
            }
          } else {
            accountLog
          }
        }.padding(16)
      }.background(Color.paper).navigationTitle("토리로그").navigationBarTitleDisplayMode(.inline)
        .toolbar { Button("닫기") { dismiss() } }
        .task { await load() }
        .sheet(item: $detail, onDismiss: {
          if showingStock { stock() }
        }) { turn in
          LogDetail(model: model, turn: turn) {
            showingStock = true
            detail = nil
          }
        }
        .alert("대화방 전체를 삭제할까요?", isPresented: Binding(
          get: { removal != nil }, set: { if !$0 { removal = nil } }
        ), presenting: removal) { row in
          Button("취소", role: .cancel) {}
          Button("대화방 삭제", role: .destructive) {
            Task {
              do {
                try await model.removeRoom(row.thread)
                rows = []
                before = nil
                await load()
              } catch { deleteFailed = true }
            }
          }
        } message: { row in
          Text("‘\(row.title ?? row.question)’ 방의 모든 문답이 웹 계정과 이 기기에서 삭제돼요. 되돌릴 수 없어요. 재고와 지출은 남아요.")
        }
        .alert("삭제 결과를 확인하지 못했어요", isPresented: $deleteFailed) {
          Button("다시 불러오기") { rows = []; before = nil; Task { await load() } }
        }
    }
    .interactiveDismissDisabled(model.busy)
  }

  @ViewBuilder private var accountLog: some View {
    HistoryFilters(filter: $filter)
    Text("웹과 공유하는 최근 대화방 100개의 기록이에요.").font(.footnote).foregroundStyle(.secondary)
    let entries = rows.filter { filter == "전체" || $0.category == filter }
    ForEach(entries, id: \.request_id) { row in
      DisclosureGroup {
        VStack(alignment: .leading, spacing: 10) {
          Text(row.card.message).textSelection(.enabled)
          ForEach(row.card.options.indices, id: \.self) { i in
            Text(row.card.options[i].label)
          }
          Button("대화방 전체 삭제", role: .destructive) { removal = row }
            .frame(minHeight: 44).disabled(!model.canDeleteHistory || loading)
        }.frame(maxWidth: .infinity, alignment: .leading).padding(.top, 8)
      } label: {
        Text(row.category + " · " + row.question).font(.body.weight(.medium)).frame(minHeight: 44)
      }
      Divider()
    }
    if loading { ProgressView() }
    else if failed || before != nil {
      Button(failed ? "대화를 다시 불러오기" : "이전 문답 더 보기") { Task { await load() } }
        .frame(minHeight: 44).disabled(model.busy)
    } else if entries.isEmpty {
      Text("아직 이 주제로 나눈 이야기가 없어요.").foregroundStyle(.secondary)
    }
  }
}

private struct HistoryFilters: View {
  @Binding var filter: String
  var body: some View {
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
  }
}
