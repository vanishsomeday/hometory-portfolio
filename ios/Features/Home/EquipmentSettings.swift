import SwiftUI

struct EquipmentSettings: View {
  struct Profile: Decodable {
    let facts: [String: String]
    let groups: [String: [String]]
    let limit: Int
    var names: [String] { groups.keys.sorted().flatMap { groups[$0] ?? [] } }
    var other: [String] { facts.keys.filter { !names.contains($0) }.sorted() }
    func change(_ name: String, _ state: String) throws -> Data {
      let previous: Any = facts[name] as Any? ?? NSNull()
      let value: Any = state.isEmpty ? NSNull() : state as Any
      return try JSONSerialization.data(withJSONObject: ["name": name, "previous": previous, "state": value])
    }
  }
  @ObservedObject var model: ChatModel
  @State private var profile: Profile?
  @State private var working = false
  @State private var error: String?

  private func sync(item: String? = nil, state: String = "") async {
    guard !working else { return }
    working = true
    defer { working = false }
    do {
      let body = try item.flatMap { try profile?.change($0, state) }
      let next: Profile = try await model.food("web/equipment", body)
      guard model.signedIn, !Task.isCancelled else { return }
      profile = next
      error = nil
    } catch APIError.http(409) {
      error = "다른 곳에서 수정했어요. 다시 불러와 주세요."
    } catch {
      self.error = item == nil ? "기억을 불러오지 못했어요." : "저장 결과를 확인하지 못했어요."
    }
  }

  private func tile(_ item: String, profile: Profile) -> some View {
    let current = profile.facts[item] ?? ""
    let owned = current == "있음"
    return Menu {
      ForEach(["있음", "없음", ""], id: \.self) { state in
        Button {
          if current != state { Task { await sync(item: item, state: state) } }
        } label: {
          let label = state.isEmpty ? "미등록" : state
          if current == state { Label(label, systemImage: "checkmark") }
          else { Text(label) }
        }
      }
    } label: {
      VStack(spacing: 8) {
        Text(item).font(.subheadline.weight(.semibold)).foregroundStyle(.primary)
        HStack(spacing: 5) {
          Text(current.isEmpty ? "미등록" : current)
          Image(systemName: "chevron.down").imageScale(.small)
        }.font(.caption).foregroundStyle(.secondary)
      }
      .frame(maxWidth: .infinity, minHeight: 78)
      .background(owned ? Color.apricot.opacity(0.18) : Color(.systemGray6), in: RoundedRectangle(cornerRadius: 14))
      .overlay(RoundedRectangle(cornerRadius: 14).stroke(owned ? Color.apricot : Color(.systemGray4)))
    }
    .disabled(working || (current.isEmpty && profile.facts.count >= profile.limit))
    .accessibilityLabel(item)
    .accessibilityValue(current.isEmpty ? "미등록" : current)
  }

  var body: some View {
    ScrollView {
      VStack(alignment: .leading, spacing: 14) {
        Text("우리 집 가전·조리도구").font(.title3.bold())
        if let error {
          Text(error)
          Button("다시 불러오기") { Task { await sync() } }.disabled(working)
        } else if let profile {
          Text(profile.facts.count >= profile.limit
            ? "기억이 가득 찼어요. 미등록으로 바꿔 자리를 비워 주세요."
            : "타일에서 선택하면 계정에 저장돼요. 미등록을 선택하면 해당 기억을 지워요.")
            .font(.footnote).foregroundStyle(.secondary)
          ForEach(profile.groups.keys.sorted(by: >), id: \.self) { group in
            Text(group).font(.headline).accessibilityAddTraits(.isHeader)
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 104), spacing: 8)], spacing: 8) {
              ForEach(profile.groups[group] ?? [], id: \.self) { item in
                tile(item, profile: profile)
              }
            }
          }
          Text("토리가 기억한 내용").font(.headline)
          if profile.other.isEmpty { Text("다른 기억이 아직 없어요.").foregroundStyle(.secondary) }
          ForEach(profile.other, id: \.self) { key in LabeledContent(key, value: profile.facts[key] ?? "") }
        }
      }.padding()
    }
    .navigationTitle("마이 설정")
    .overlay { if working { ProgressView() } }
    .task { if profile == nil { await sync() } }
  }
}
