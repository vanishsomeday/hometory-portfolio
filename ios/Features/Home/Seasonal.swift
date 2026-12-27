import SwiftUI

extension Color {
  static let springLeaf = Color(red: 0.89, green: 0.96, blue: 0.86)
  static let pineInk = Color(red: 0.19, green: 0.37, blue: 0.24)
}
extension View {
  func houseSurface() -> some View {
    scrollContentBackground(.hidden).background(Color.paper).tint(Color.apricot)
  }
}
struct SeasonalBanner: View {
  var link = true
  var body: some View {
    HStack(spacing: 12) {
      Image(systemName: "leaf.fill").font(.title2).frame(width: 46, height: 46).background(
        .white.opacity(0.75), in: Circle())
      VStack(alignment: .leading, spacing: 5) {
        Text("이달의 식재료").font(.headline)
        Text("냉장노트에 없는 제철 재료").font(.subheadline)
      }
      Spacer(minLength: 0)
      if link { Image(systemName: "chevron.right").font(.footnote.bold()) }
    }.padding(16).foregroundStyle(Color.pineInk).background(
      Color.springLeaf, in: RoundedRectangle(cornerRadius: 16))
  }
}

struct SeasonalGrid: View {
  let names: [String]
  let model: ChatModel
  @State private var cache: [String: [Card.Recipe]] = [:]

  var body: some View {
    LazyVGrid(columns: [GridItem(.adaptive(minimum: 130), spacing: 12)], spacing: 12) {
      ForEach(names, id: \.self) { name in
        NavigationLink {
          SeasonalRecipes(name: name, model: model, cache: $cache)
        } label: {
          HStack(spacing: 8) {
            Image(systemName: "leaf").font(.subheadline)
            Text(name).font(.body.bold()).fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
            Image(systemName: "chevron.right").font(.caption.bold())
          }.padding(12).frame(maxWidth: .infinity, minHeight: 64)
            .foregroundStyle(Color.pineInk)
            .background(.white, in: RoundedRectangle(cornerRadius: 14))
        }.buttonStyle(.plain).accessibilityLabel("\(name) 요리 보기")
      }
    }
  }
}

private struct SeasonalRecipes: View {
  let name: String
  let model: ChatModel
  @Binding var cache: [String: [Card.Recipe]]
  @State private var issue = ""
  @State private var attempt = 0
  @State private var source: RecipeSearch?

  var body: some View {
    ScrollView {
      VStack(alignment: .leading, spacing: 16) {
        if let choices = cache[name] {
          Text("냉장노트와 취향을 반영한 AI 추천").font(.subheadline).foregroundStyle(Color.pineInk)
          ForEach(choices, id: \.title) { recipe in
            NavigationLink {
              ScrollView { RecipeCard(recipe: recipe).padding() }
                .background(Color.paper).navigationTitle("만드는 법")
            } label: {
              HStack {
                VStack(alignment: .leading, spacing: 8) {
                  Text(recipe.title).font(.headline)
                  Label("약 \(recipe.minutes)분", systemImage: "clock").font(.subheadline)
                  if !recipe.extra.isEmpty {
                    Text("추가 재료 · " + recipe.extra.joined(separator: ", "))
                      .font(.footnote).foregroundStyle(.secondary)
                  }
                }
                Spacer()
                Image(systemName: "chevron.right").foregroundStyle(Color.pineInk)
              }.padding().background(.white, in: RoundedRectangle(cornerRadius: 16))
            }.buttonStyle(.plain)
          }
        } else if issue.isEmpty {
          ProgressView("\(name) 요리를 찾고 있어요").frame(maxWidth: .infinity).padding()
        } else {
          Text(issue)
          Button("다시 시도") { issue = ""; attempt += 1 }
        }
        Divider()
        Button { source = .instructions } label: {
          Label("만개의레시피에서 \(name) 검색", systemImage: "book")
        }
        Button { source = .video } label: {
          Label("\(name) 요리 영상 보기", systemImage: "play.rectangle")
        }
      }.padding(20)
    }.background(Color.springLeaf.opacity(0.5)).tint(Color.pineInk)
      .navigationTitle("\(name) 요리").navigationBarTitleDisplayMode(.inline)
      .sheet(item: $source) { site in
        if let url = site.url(for: name) { RecipeBrowser(site: site, title: name, url: url) }
      }
      .task(id: attempt) {
        guard cache[name] == nil else { return }
        do {
          let recipes = try await model.seasonalRecipes(name)
          try Task.checkCancellation()
          if recipes.isEmpty {
            issue = "이 재료를 쓰는 추천을 찾지 못했어요. 아래에서 직접 검색해 보세요."
          } else {
            cache[name] = recipes
          }
        } catch {
          if !Task.isCancelled { issue = error.localizedDescription }
        }
      }
  }
}
