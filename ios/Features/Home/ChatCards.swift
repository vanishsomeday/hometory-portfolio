import SwiftUI

enum ChatChoice: Hashable, Identifiable {
  case memory, receipt, stock, taste, cook, clearFridge
  case option(UUID, Int, String, Int?)
  var id: Self { self }
  var label: String {
    switch self {
    case .memory: "대화 기억"
    case .receipt: "영수증"
    case .stock: "내 살림"
    case .taste: "내 취향"
    case .cook: "집에서 요리"
    case .clearFridge: "냉장고 털기"
    case .option(_, _, let title, _): title
    }
  }
  static func contextual(_ id: UUID, _ card: Card) -> [Self] {
    card.options.enumerated().map { index, option in
      .option(id, index, option.label, option.recipe?.minutes)
    }
  }
  static let home: [Self] = [.stock, .taste, .memory, .receipt]
  static let meals: [Self] = [.cook, .clearFridge]

  var symbol: String {
    switch self {
    case .memory: "brain"
    case .receipt: "receipt"
    case .stock: "refrigerator"
    case .taste: "slider.horizontal.3"
    case .cook: "frying.pan"
    case .clearFridge: "refrigerator"
    case .option(_, let index, _, let minutes):
      minutes == nil ? "\(index+1).circle" : "fork.knife"
    }
  }
}

struct ChoiceGrid: View {
  let choices: [ChatChoice]
  let space: CGSize
  let select: (ChatChoice) -> Void

  static func side(_ space: CGSize, count: Int) -> CGFloat {
    let rows = CGFloat(max(1, (count + 1) / 2))
    return max(
      44,
      min(
        (space.width - 40 - 12) / 2,
        (space.height - 174 - (rows - 1) * 12) / rows))
  }

  var body: some View {
    let side = Self.side(space, count: choices.count)
    VStack(spacing: 12) {
      ForEach(0..<((choices.count + 1) / 2), id: \.self) { row in
        HStack(spacing: 12) {
          ForEach(0..<min(2, choices.count - row * 2), id: \.self) { column in
            let choice = choices[row * 2 + column]
            let primary = choice == .cook
            Button {
              select(choice)
            } label: {
              VStack(alignment: .leading, spacing: 4) {
                if side >= 88 {
                  HStack {
                    Image(systemName: choice.symbol).font(
                      .system(size: side < 125 ? 21 : 28, weight: .medium))
                    Spacer()
                    Image(systemName: "arrow.up.right").font(.footnote.bold()).opacity(0.55)
                  }
                  Spacer(minLength: 0)
                }
                if case .option(_, _, _, let minutes?) = choice, side >= 110 {
                  Label("약 \(minutes)분", systemImage: "clock").font(.footnote).foregroundStyle(
                    .secondary)
                }
                Text(choice.label).font(.headline).minimumScaleFactor(0.65).lineLimit(2)
              }
              .padding(min(18, side * 0.1))
              .frame(width: side, height: side, alignment: .bottomLeading)
              .foregroundStyle(Color.primary)
              .background(
                primary ? Color(red: 251 / 255, green: 148 / 255, blue: 80 / 255) : Color.white,
                in: RoundedRectangle(cornerRadius: min(13, side * 0.13), style: .continuous)
              )
              .shadow(color: Color.orange.opacity(0.14), radius: 5, y: 2).contentShape(Rectangle())
            }.buttonStyle(.plain).accessibilityLabel(choice.label)
          }
        }
      }
    }.frame(maxWidth: .infinity)
  }
}

enum RecipeSearch: String, Identifiable {
  var id: String { rawValue }
  func accepts(_ url: URL) -> Bool {
    let domain = self == .video ? "youtube.com" : "10000recipe.com"
    guard url.scheme == "https", let host = url.host?.lowercased() else { return false }
    return host == domain || host.hasSuffix("." + domain)
  }
  case instructions, video
  func url(for name: String) -> URL? {
    let title = name.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !title.isEmpty else { return nil }
    var parts = URLComponents()
    parts.scheme = "https"
    parts.host = self == .video ? "www.youtube.com" : "www.10000recipe.com"
    parts.path = self == .video ? "/results" : "/recipe/list.html"
    parts.queryItems = [
      URLQueryItem(
        name: self == .video ? "search_query" : "q",
        value: self == .video ? title + " 만드는 법" : title)
    ]
    parts.percentEncodedQuery = parts.percentEncodedQuery?.replacingOccurrences(
      of: "+", with: "%2B")
    return parts.url
  }
}

struct RecipeCard: View {
  let recipe: Card.Recipe
  @State private var source: RecipeSearch?
  var body: some View {
    VStack(alignment: .leading, spacing: 16) {
      HStack(alignment: .firstTextBaseline) {
        Text(recipe.title).font(.title2.bold()).fixedSize(horizontal: false, vertical: true)
        Spacer()
        Label("약 \(recipe.minutes)분", systemImage: "clock").font(.subheadline).fixedSize()
      }
      HStack(spacing: 12) {
        Button {
          source = .instructions
        } label: {
          Label("다른 레시피", systemImage: "book").frame(maxWidth: .infinity, minHeight: 44)
        }
        Button {
          source = .video
        } label: {
          Label("요리 영상", systemImage: "play.rectangle").frame(maxWidth: .infinity, minHeight: 44)
        }
      }.font(.subheadline.bold()).buttonStyle(.bordered)
      Divider()
      if !recipe.available.isEmpty { ingredients("보유 재료", recipe.available, owned: true) }
      if !recipe.extra.isEmpty { ingredients("추가 재료", recipe.extra, owned: false) }
      Divider()
      if let note = recipe.stock_note { Text(note).font(.subheadline.bold()) }
      Text("만드는 법").font(.headline)
      ForEach(Array(recipe.instructions.enumerated()), id: \.offset) {
        index, step in
        HStack(alignment: .top, spacing: 10) {
          Text("\(index+1)").font(.caption.bold()).foregroundStyle(.white)
            .frame(width: 23, height: 23).background(Color(white: 0.15), in: Circle())
          Text(step).lineSpacing(5).fixedSize(horizontal: false, vertical: true)
        }
      }
    }.frame(maxWidth: .infinity, alignment: .leading).padding(18)
      .background(Color(white: 0.96), in: RoundedRectangle(cornerRadius: 20))
      .textSelection(.enabled)
      #if os(iOS)
        .sheet(item: $source) { site in
          if let url = site.url(for: recipe.title) {
            RecipeBrowser(site: site, title: recipe.title, url: url)
          }
        }
      #endif
  }

  private func ingredients(_ title: String, _ list: [String], owned: Bool) -> some View {
    VStack(alignment: .leading, spacing: 5) {
      Text(title).font(.subheadline.bold()).foregroundStyle(.secondary)
      ForEach(Array(list.enumerated()), id: \.offset) { _, item in
        Text("• " + item)
          .fontWeight(owned ? .bold : .regular)
          .foregroundStyle(owned ? Color.primary : Color.secondary)
          .fixedSize(horizontal: false, vertical: true)
      }
    }
  }
}

struct GuideSources: View {
  let sources: [Card.Source]
  @State private var expanded = false

  var body: some View {
    VStack(alignment: .leading, spacing: 12) {
      Button {
        expanded.toggle()
      } label: {
        HStack {
          Image(systemName: "book.closed")
          Text("근거 문단 \(sources.count)개").font(.subheadline.bold())
          Spacer()
          Image(systemName: expanded ? "chevron.up" : "chevron.down").font(.caption.bold())
        }.frame(minHeight: 44).shadow(color: Color.orange.opacity(0.14), radius: 5, y: 2)
          .contentShape(Rectangle())
      }.buttonStyle(.plain).accessibilityValue(expanded ? "펼쳐짐" : "접힘")
      if expanded {
        ForEach(Array(sources.enumerated()), id: \.element.id) { index, source in
          Divider()
          Text("[\(index + 1)] " + source.publisher).font(.caption.bold()).foregroundStyle(.secondary)
          Text(source.title).font(.subheadline.bold())
          Text(source.excerpt).font(.subheadline).lineSpacing(3)
            .fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
          if let url = source.link {
            Link(destination: url) {
              Label("원문 열기", systemImage: "arrow.up.right.square")
                .font(.subheadline.bold()).frame(minHeight: 44)
            }
          }
        }
      }
    }
    .padding(.horizontal, 16).padding(.vertical, 4)
    .background(Color(white: 0.95), in: RoundedRectangle(cornerRadius: 16))
  }
}
