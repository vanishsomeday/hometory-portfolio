import SwiftUI

struct EquipmentSettings: View {
  struct Profile: Decodable, Sendable {
    let facts: [String: String]
    let groups: [String: [String]]
    let limit: Int
    static let variants = [
      "쿡탑": ["가스레인지", "전기레인지", "인덕션"],
      "세탁기": ["드럼세탁기", "통돌이세탁기"],
      "밥솥": ["전기밥솥"],
    ]
    static let hidden = Set(["냄비", "찜기", "프라이팬"] + variants.values.flatMap { $0 })
    static func title(_ item: String) -> String {
      item == "쿡탑" ? "가스레인지·전기레인지·인덕션" : item
    }
    func items(_ group: String) -> [String] {
      (groups[group] ?? []).filter { !Self.hidden.contains($0) }
    }
    var other: [String] {
      let names = Set(groups.values.flatMap { $0 })
      return facts.keys.filter { !names.contains($0) }.sorted()
    }
    private func keys(_ item: String) -> [String] {
      [item] + (Self.variants[item] ?? [])
    }
    func original(_ item: String) -> String {
      let states = keys(item).compactMap { facts[$0] }
      if states.contains("있음") { return "있음" }
      return states.contains("없음") ? "없음" : ""
    }
    func next(_ item: String, draft: [String: String]) -> String {
      let initial = original(item)
      if (draft[item] ?? initial) != "있음" { return "있음" }
      return initial.isEmpty ? "" : "없음"
    }
    func count(_ draft: [String: String]) -> Int {
      draft.reduce(facts.count) { count, entry in
        count - keys(entry.key).filter { facts[$0] != nil }.count + (entry.value.isEmpty ? 0 : 1)
      }
    }
    func batch(_ draft: [String: String]) throws -> Data {
      var changes = [[String: Any]]()
      for item in draft.keys.sorted() {
        // Include each previous variant so concurrent edits reject the entire batch.
        for key in keys(item) {
          let value = key == item ? (draft[item] ?? "") : ""
          let state: Any = value.isEmpty ? NSNull() : value as Any
          changes.append(["name": key, "previous": facts[key] as Any? ?? NSNull(), "state": state])
        }
      }
      return try JSONSerialization.data(withJSONObject: ["changes": changes])
    }
  }

  @ObservedObject var model: ChatModel
  @State private var profile: Profile?
  @State private var draft = [String: String]()
  @State private var working = false
  @State private var conflict = false
  @State private var notice: String?

  private func sync(save: Bool = false) async {
    guard !working, model.signedIn else { return }
    let epoch = model.accountEpoch
    working = true
    defer { working = false }
    do {
      let next: Profile
      if save {
        guard let profile, !draft.isEmpty, profile.count(draft) <= profile.limit else { return }
        next = try await model.food("web/equipment/batch", profile.batch(draft))
      } else {
        next = try await model.food("web/equipment")
      }
      guard epoch == model.accountEpoch, !Task.isCancelled else { return }
      profile = next
      draft.removeAll()
      conflict = false
      notice = save ? "저장했어요." : nil
    } catch APIError.http(409) {
      conflict = true
      notice = "다른 곳에서 변경됐어요. 최신 상태를 다시 불러와 주세요."
    } catch {
      notice = save ? "저장 결과를 확인하지 못했어요. 다시 시도해 주세요." : "보유 기록을 불러오지 못했어요."
    }
  }

  private func update(_ item: String, _ state: String, _ profile: Profile) {
    draft[item] = state == profile.original(item) ? nil : state
    notice = nil
  }

  private func tile(_ item: String, _ profile: Profile) -> some View {
    let selected = (draft[item] ?? profile.original(item)) == "있음"
    return Button {
      update(item, profile.next(item, draft: draft), profile)
    } label: {
      Text(Profile.title(item))
        .font(.subheadline.weight(selected ? .bold : .medium))
        .foregroundStyle(selected ? Color(red: 0.66, green: 0.26, blue: 0.06) : Color.secondary)
        .padding(.horizontal, 3)
        .frame(maxWidth: .infinity, minHeight: 44)
        .background(selected ? Color.apricot.opacity(0.2) : Color(.systemGray6), in: RoundedRectangle(cornerRadius: 13))
        .overlay(RoundedRectangle(cornerRadius: 13).strokeBorder(selected ? Color.apricot : Color(.systemGray5), lineWidth: selected ? 2 : 1))
        .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
    .accessibilityAddTraits(selected ? .isSelected : [])
  }

  @ViewBuilder private func content(_ profile: Profile) -> some View {
    let groups = profile.groups.keys.sorted(by: >)
    ForEach(groups, id: \.self) { group in
      let items = profile.items(group)
      Text(group).font(.headline).accessibilityAddTraits(.isHeader)
      LazyVGrid(columns: [GridItem(.adaptive(minimum: 86), spacing: 6)], spacing: 6) {
        ForEach(items.filter { $0 != "쿡탑" }, id: \.self) { tile($0, profile) }
      }
      if items.contains("쿡탑") { tile("쿡탑", profile) }
    }
    let registered = groups.flatMap { profile.items($0) }.filter { !profile.original($0).isEmpty }
    if !registered.isEmpty {
      DisclosureGroup("보유 기록 초기화") {
        ForEach(registered, id: \.self) { item in
          let cleared = draft[item] == ""
          Button(Profile.title(item) + (cleared ? " 초기화 취소" : " 초기화")) {
            update(item, cleared ? profile.original(item) : "", profile)
          }.frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
        }
      }.padding(.top, 6)
    }
    if !profile.other.isEmpty {
      Text("토리가 기억한 내용").font(.headline)
      ForEach(profile.other, id: \.self) { key in LabeledContent(key, value: profile.facts[key] ?? "") }
    }
  }

  private func footer(_ profile: Profile) -> some View {
    let over = profile.count(draft) > profile.limit
    let enabled = !draft.isEmpty && !working && !over
    return VStack(spacing: 8) {
      Text(working ? "저장 중…" : notice ?? (over
        ? "기억 한도 \(profile.limit)개를 넘었어요. 선택을 줄이거나 기존 항목을 초기화해 주세요."
        : draft.isEmpty ? "보유한 항목을 선택해 주세요." : "\(draft.count)개 변경 · 저장하기를 누르면 계정에 반영돼요."))
        .font(.footnote).foregroundStyle(.secondary)
      if conflict {
        Button("최신 상태 다시 불러오기") { Task { await sync() } }.disabled(working)
      } else {
        Button { Task { await sync(save: true) } } label: {
          Text("저장하기").bold().frame(maxWidth: .infinity, minHeight: 44)
            .background(enabled ? Color.apricot : Color(.systemGray5), in: RoundedRectangle(cornerRadius: 13))
        }.buttonStyle(.plain).disabled(!enabled)
      }
    }.padding(.horizontal).padding(.vertical, 8).background(.background)
  }

  var body: some View {
    ScrollView {
      VStack(alignment: .leading, spacing: 8) {
        DisplayNameEditor(model: model)
        Divider()
        Text("우리 집 가전·조리도구").font(.title3.bold())
        if let profile {
          content(profile).disabled(working || conflict)
        } else if let notice {
          Text(notice)
          Button("다시 불러오기") { Task { await sync() } }.disabled(working)
        } else { ProgressView() }
      }.padding()
    }
    .safeAreaInset(edge: .bottom) { if let profile { footer(profile) } }
    .navigationTitle("마이 설정")
    .navigationBarTitleDisplayMode(.inline)
    .task { if profile == nil { await sync() } }
  }
}

private struct DisplayNameEditor: View {
  @ObservedObject var model: ChatModel
  @State private var draft: String?
  @State private var notice: String?
  @FocusState private var focused: Bool

  private var value: String {
    (draft ?? model.displayName).trimmingCharacters(in: .whitespacesAndNewlines)
  }
  private var tooLong: Bool { value.utf16.count > 16 }
  private var canSave: Bool {
    draft != nil && value != model.displayName && !tooLong && !model.savingName
  }

  private func save() {
    guard canSave else { return }
    let name = value
    focused = false
    Task {
      do {
        try await model.saveDisplayName(name)
        draft = nil
        notice = "이름을 저장했어요."
      } catch {
        notice = "이름을 저장하지 못했어요. 연결을 확인하고 다시 시도해 주세요."
      }
    }
  }

  var body: some View {
    VStack(alignment: .leading, spacing: 8) {
      Text("표시 이름").font(.headline)
      HStack(spacing: 10) {
        TextField("초보 홈토리", text: Binding(
          get: { draft ?? model.displayName },
          set: { draft = $0; notice = nil }
        ))
        .accessibilityLabel("표시 이름")
        .textFieldStyle(.roundedBorder).autocorrectionDisabled()
        .focused($focused).submitLabel(.done).onSubmit(save)
        .disabled(model.savingName)
        Button(model.savingName ? "저장 중…" : "이름 저장", action: save)
          .font(.subheadline.bold()).fixedSize().padding(.horizontal, 12)
          .frame(minHeight: 44)
          .background(canSave ? Color.apricot : Color(.systemGray5), in: RoundedRectangle(cornerRadius: 12))
          .buttonStyle(.plain).disabled(!canSave)
      }
      Text(tooLong ? "이름은 16자 이내로 입력해 주세요." :
        notice ?? "최대 16자 · 비우고 저장하면 기본 이름으로 돌아가요.")
        .font(.footnote).foregroundStyle(tooLong ? Color.red : Color.secondary)
    }
    .task {
      do { try await model.refreshDisplayName() }
      catch { if draft == nil && !Task.isCancelled { notice = "최신 이름을 불러오지 못했어요." } }
    }
  }
}
