import SwiftUI

struct ShoppingView: View {
  let model: ChatModel
  let revision: Int
  @State private var report: ShoppingReport?
  @State private var issue = ""
  @State private var saving = false
  @State private var generation = UUID()

  var body: some View {
    VStack(alignment: .leading, spacing: 10) {
      Label("토리의 장보기 예보", systemImage: "basket").font(.headline)
      if !issue.isEmpty {
        Button(issue + " · 다시 시도") { generation = UUID() }.font(.footnote)
      } else if let report {
        if !report.shopping.isEmpty {
          Text("장보기 목록").font(.subheadline.bold())
          ForEach(report.shopping, id: \.self) { name in
            savedRow(name, "목록에서 빼기")
          }
        }
        if !report.suggestions.isEmpty {
          Text("슬슬 살 때예요").font(.subheadline.bold()).foregroundStyle(Color.inkOrange)
          ForEach(report.suggestions) { item in
            Divider()
            Text(item.name).bold()
            Text(item.reason).font(.footnote).foregroundStyle(.secondary)
            ViewThatFits(in: .horizontal) {
              HStack(spacing: 12) { actions(item.name) }.fixedSize()
              VStack(alignment: .leading) { actions(item.name) }
            }
          }
        } else if report.shopping.isEmpty {
          Text("지금은 추천할 재료가 없어요. 세 번 이상 구매한 재료의 주기와 재고를 살펴봐요.")
            .font(.footnote).foregroundStyle(.secondary)
        }
        if !report.hidden.isEmpty {
          DisclosureGroup("보류한 재료 \(report.hidden.count)개") {
            ForEach(report.hidden, id: \.self) { name in savedRow(name, "다시 추천받기") }
          }.font(.footnote)
        }
      } else {
        ProgressView()
      }
    }.frame(maxWidth: .infinity, alignment: .leading).padding().raised()
      .disabled(saving)
      .task(id: "\(revision)-\(generation)") {
        issue = ""
        do {
          let result: ShoppingReport = try await model.food("food/restock")
          try Task.checkCancellation()
          report = result
        } catch { if !Task.isCancelled { issue = "장보기 예보를 불러오지 못했어요" } }
      }
  }

  private func savedRow(_ name: String, _ title: String) -> some View {
    HStack {
      Text(name)
      Spacer()
      control(name, title, "remove")
    }
  }

  @ViewBuilder private func actions(_ name: String) -> some View {
    control(name, "장보기 추가", "list").bold()
    control(name, "아직 있어요", "later").accessibilityHint("7일 동안 추천을 쉬어요")
    control(name, "추천 안 받기", "mute")
  }

  private func control(_ name: String, _ title: String, _ action: String) -> some View {
    Button {
      saving = true
      Task {
        defer { saving = false }
        do {
          let body = try JSONEncoder().encode(["name": name, "action": action])
          let _: Bool = try await model.food("food/restock", body)
          generation = UUID()
        } catch APIError.http(409) { issue = "목록 공간이 부족해요. 기존 항목을 정리해 주세요" } catch {
          issue = "저장 여부를 확인하지 못했어요"
        }
      }
    } label: {
      Text(title).font(.footnote).foregroundStyle(Color.inkOrange).frame(minHeight: 44)
    }.accessibilityLabel("\(name) \(title)")
  }
}
