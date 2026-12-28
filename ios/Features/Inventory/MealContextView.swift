import SwiftUI

struct MealContextView: View {
  let model: ChatModel
  let edit: () -> Void
  @State private var home: FoodHome?
  @State private var issue = ""
  var body: some View {
    DisclosureGroup("참고할 재고·조리도구·식비") {
      VStack(alignment: .leading, spacing: 8) {
        if let home {
          Text(
            home.stock.map { $0.name + " " + $0.quantity.formatted() + $0.displayUnit }.joined(
              separator: " · "))
          Text("조리도구 · " + (home.preferences.tools ?? "미설정"))
          if let weekly = home.preferences.weekly {
            Text("이번 주 남은 식비 · " + (weekly - home.spent).formatted() + "원")
          }
        }
        if !issue.isEmpty { Text(issue) }
        Button("조리도구와 취향 선택", action: edit)
      }.task {
        do { home = try await model.stockSnapshot() } catch { issue = error.localizedDescription }
      }
    }
  }
}

struct ToolPicker: View {
  @Binding var tools: String
  var body: some View {
    let selected = tools.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }
    ScrollView(.horizontal, showsIndicators: false) {
      HStack {
        ForEach(["프라이팬", "전자레인지", "냄비", "에어프라이어", "오븐"], id: \.self) { tool in
          let included = selected.contains(tool)
          Button {
            tools = (included ? selected.filter { $0 != tool } : selected + [tool]).joined(
              separator: ", ")
          } label: {
            Text(tool).padding(9).background(included ? Color.apricot : Color.paper, in: Capsule())
          }.buttonStyle(.plain).accessibilityAddTraits(included ? .isSelected : [])
        }
      }
    }
  }
}
