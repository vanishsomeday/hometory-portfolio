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
  @State private var name = ""
  @State private var state = ""
  @State private var working = false
  @State private var error: String?
  @State private var saved = false

  private func sync(save: Bool = false) async {
    guard !working else { return }
    working = true
    saved = false
    defer { working = false }
    do {
      let body = save ? try profile?.change(name, state) : nil
      let next: Profile = try await model.food("web/equipment", body)
      guard model.signedIn, !Task.isCancelled else { return }
      profile = next
      if !next.names.contains(name) { name = next.names.first ?? "" }
      state = next.facts[name] ?? ""
      error = nil
      saved = save
    } catch APIError.http(409) {
      error = "다른 곳에서 수정했어요. 다시 불러와 주세요."
    } catch {
      self.error = save ? "저장 결과를 확인하지 못했어요." : "기억을 불러오지 못했어요."
    }
  }

  var body: some View {
    Section("우리 집 가전·조리도구") {
      if let error {
        Text(error)
        Button("다시 불러오기") { Task { await sync() } }.disabled(working)
      } else if let profile {
        ForEach(profile.groups.keys.sorted(), id: \.self) { group in
          DisclosureGroup(group) {
            ForEach(profile.groups[group] ?? [], id: \.self) { item in
              Button {
                name = item
                state = profile.facts[item] ?? ""
                saved = false
              } label: { LabeledContent(item, value: profile.facts[item] ?? "미등록") }
              .buttonStyle(.borderless)
            }
          }
        }
        Picker("가전·도구", selection: $name) {
          ForEach(profile.names, id: \.self) { Text($0).tag($0) }
        }.onChange(of: name) { state = profile.facts[name] ?? ""; saved = false }
        Picker("보유 상태", selection: $state) {
          Text("미등록").tag("")
          Text("있음").tag("있음")
          Text("없음").tag("없음")
        }.pickerStyle(.segmented).onChange(of: state) {
          if state != (profile.facts[name] ?? "") { saved = false }
        }
        let full = profile.facts[name] == nil && profile.facts.count >= profile.limit
        if full { Text("기억이 가득 찼어요. 미등록으로 바꿔 자리를 비워 주세요.").font(.caption) }
        Button(saved ? "저장했어요" : "보유 상태 저장") { Task { await sync(save: true) } }
          .disabled(name.isEmpty || full || state == (profile.facts[name] ?? ""))
      }
      if working { ProgressView() }
    }.disabled(working).task { if profile == nil { await sync() } }
    if let profile, error == nil {
      Section("토리가 기억한 내용") {
        if profile.other.isEmpty { Text("다른 기억이 아직 없어요.").foregroundStyle(.secondary) }
        ForEach(profile.other, id: \.self) { key in LabeledContent(key, value: profile.facts[key] ?? "") }
      }
    }
  }
}
