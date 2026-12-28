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
  var body: some View {
    HStack(spacing: 14) {
      IngredientArt(name: "귤", size: 38).offset(y: -1)
        .frame(width: 50, height: 50)
        .background(Color(red: 1, green: 233 / 255, blue: 220 / 255), in: Circle())
      VStack(alignment: .leading, spacing: 3) {
        Text("이달의 제철 식재료").font(.callout.bold())
        Text("냉장노트에 없는 재료로 요리 찾기").font(.footnote)
      }.frame(maxWidth: .infinity, alignment: .leading)
        .fixedSize(horizontal: false, vertical: true)
      Image(systemName: "chevron.right").font(.system(size: 13, weight: .medium))
        .frame(width: 20, height: 20).accessibilityHidden(true)
    }.padding(.leading, 16).padding(.trailing, 13).padding(.vertical, 14)
      .foregroundStyle(.white)
      .background {
        RoundedRectangle(cornerRadius: 12)
          .fill(Color(red: 125 / 255, green: 190 / 255, blue: 1))
          .shadow(color: .apricot.opacity(0.18), radius: 5)
      }
  }
}

struct SeasonalGrid: View {
  let names: [String]
  let model: ChatModel
  @State private var cache: [String: [Card.Recipe]] = [:]
  @Environment(\.dynamicTypeSize) private var type
  var body: some View {
    let count = type.isAccessibilitySize ? 1 : type >= .xxLarge ? 2 : 3
    LazyVGrid(
      columns: Array(repeating: GridItem(.flexible(), spacing: 10), count: count), spacing: 10
    ) {
      ForEach(names, id: \.self) { name in
        NavigationLink {
          SeasonalRecipes(name: name, model: model, cache: $cache)
        } label: {
          VStack(spacing: 5) {
            IngredientArt(name: name)
            Text(name).font(.subheadline.bold()).multilineTextAlignment(.center)
              .fixedSize(horizontal: false, vertical: true)
          }.padding(6).frame(maxWidth: .infinity, minHeight: 94)
            .raised(11)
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
              ScrollView { CookingView(model: model, recipe: recipe).padding() }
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
          Button("다시 시도") {
            issue = ""
            attempt += 1
          }
        }
        Divider()
        Button {
          source = .instructions
        } label: {
          Label("만개의레시피에서 \(name) 검색", systemImage: "book")
        }
        Button {
          source = .video
        } label: {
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
