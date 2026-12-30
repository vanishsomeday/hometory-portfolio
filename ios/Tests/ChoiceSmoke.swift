import SwiftUI

// Run with TeamAPI.swift and ChatCards.swift on macOS. No live API calls.
@main
struct ChoiceSmoke {
  @MainActor static func main() throws {
    precondition(FoodInput.validDay("2024-02-29") && !FoodInput.validDay("2025-02-29"))
    precondition(!FoodInput.validDay("2025-1-01"))
    precondition(FoodInput.validQuantity(1.001) && !FoodInput.validQuantity(0.0001))
    precondition(!FoodInput.validQuantity(.infinity) && !FoodInput.validQuantity(1_000_000))
    for source in [RecipeSearch.instructions, .video] {
      let name = "두부부침 & 간장+고추"
      let url = source.url(for: name)!
      precondition(source.accepts(url))
      precondition(!source.accepts(URL(string: "https://youtube.com.example.org/watch")!))
      precondition(!source.accepts(URL(string: "youtube://watch")!))
      precondition(!source.accepts(URL(string: "https://evil10000recipe.com")!))
      let parts = URLComponents(url: url, resolvingAgainstBaseURL: false)!
      precondition(
        parts.queryItems?.count == 1 && parts.queryItems?.first?.value?.hasPrefix(name) == true)
      precondition(parts.host == (source == .video ? "www.youtube.com" : "www.10000recipe.com"))
    }
    let sample =
      #"{"version":1,"type":"recipe","state":"ready","message":"두부 간장 소면","actions":[],"data":{"recipe":{"title":"두부 간장 소면","minutes":15,"available":["두부 반 모","소면 1인분","간장 1큰술"],"extra":[],"prepare":"두부를 먹기 좋게 썰어 주세요.","cook":"소면을 삶고 찬물에 헹궈 주세요.","finish":"두부를 얹고 간장에 비벼 주세요."}}}"#
    let recipe = try JSONDecoder().decode(Card.self, from: Data(sample.utf8)).data!.recipe!
    precondition(recipe.minutes == 15 && recipe.instructions.count == 3)
    let options = ["찜", "구이", "전", "국"].map { title in
      Card.Option(label: title, recipe: Card.Recipe(
        title: title, minutes: 10, available: ["무순 5g"], extra: ["늙은 호박 200g"],
        prepare: "", cook: "", finish: "", steps: nil), detail: nil)
    }
    let seasonal = Card(version: 1, type: "recipe", state: "ready", message: "추천",
      sources: nil, actions: [], data: .init(recipe: nil, options: options))
    precondition(seasonal.recipes(using: "늙은호박").count == 4)
    precondition(seasonal.recipes(using: "무").isEmpty)
    precondition(seasonal.recipes(using: "무순").count == 4)
    let updated = sample.replacingOccurrences(
      of: #""prepare":"#, with: #""steps":["손질","삶기","헹구기","비비기"],"prepare":"#)
    let fresh = try JSONDecoder().decode(Card.self, from: Data(updated.utf8))
    precondition(fresh.data?.recipe?.instructions == ["손질", "삶기", "헹구기", "비비기"])
    let restored = try JSONDecoder().decode(
      Card.self,
      from: JSONEncoder().encode(try JSONDecoder().decode(Card.self, from: Data(sample.utf8))))
    precondition(restored.data?.recipe?.title == recipe.title)
    let answer =
      #"{"version":1,"type":"comparison","state":"ready","message":"선택","actions":[],"data":{"options":[{"label":"주방","detail":"싱크대 정리"},{"label":"욕실","detail":"타일 닦기"}]}}"#
    let paired = try JSONDecoder().decode(Card.self, from: Data(answer.utf8))
    precondition(ChatChoice.contextual(paired.id, paired).map(\.label) == ["주방", "욕실"])
    precondition(paired.options[1].detail == "타일 닦기")
    let entry = ConversationEntry(question: "청소", reply: paired, index: 1)
    precondition(entry.selected == "욕실 · 타일 닦기" && entry.choices == ["주방", "욕실"])
    let follow = ConversationEntry(
      question: "청소", reply: paired, index: 0, reference: "두 번째는 어떻게 해?")
    precondition(follow.answer.contains("타일 닦기") && follow.selected?.contains("싱크대") == true)
    let single = answer.replacingOccurrences(of: #",{"label":"욕실","detail":"타일 닦기"}"#, with: "")
    let rejected = try JSONDecoder().decode(Card.self, from: Data(single.utf8))
    precondition(rejected.options.isEmpty)
    let old = #"{"version":1,"type":"recipe","state":"ready","message":"이전 답변","actions":[]}"#
    let legacy = try JSONDecoder().decode(Card.self, from: Data(old.utf8))
    precondition(legacy.data == nil && legacy.sources == nil)
    let guide =
      #"{"version":1,"type":"guide","state":"ready","message":"안내","actions":[],"sources":[{"chunk_id":"32205ae5-b632-46ff-b4d9-db17ade24d53","title":"보관","publisher":"식품안전나라","url":"https://www.foodsafetykorea.go.kr/","excerpt":"보관 지침"}]}"#
    let decoded = try JSONDecoder().decode(Card.self, from: Data(guide.utf8))
    precondition(decoded.sources?.first?.link?.host == "www.foodsafetykorea.go.kr")
    let bad = guide.replacingOccurrences(
      of: "www.foodsafetykorea.go.kr", with: "unverified.invalid")
    let unknown = try JSONDecoder().decode(Card.self, from: Data(bad.utf8))
    precondition(unknown.sources?.first?.link == nil)
    precondition(ChatChoice.home.map(\.label) == ["내 살림", "내 취향", "대화 기억", "영수증"])
    precondition(ChatChoice.meals.map(\.label) == ["집에서 요리", "냉장고 털기"] && ChatChoice.home.count == 4)
    let prompt = #"{"version":1,"type":"chat","state":"needs_input","message":"선택","actions":[],"data":{"options":[{"label":"가"},{"label":"나"},{"label":"다"}]}}"#
    let chat = try JSONDecoder().decode(Card.self, from: Data(prompt.utf8))
    precondition(chat.isReplyPrompt && ChatChoice.contextual(chat.id, chat).map(\.label) == ["가", "나", "다"])
    for size in [
      CGSize(width: 320, height: 450), CGSize(width: 393, height: 700),
      CGSize(width: 430, height: 760), CGSize(width: 740, height: 275),
    ] {
      for group in [ChatChoice.meals, ChatChoice.contextual(chat.id, chat), ChatChoice.home] {
        let side = ChoiceGrid.side(size, count: group.count)
        let height = side * CGFloat((group.count + 1) / 2) + (group.count > 2 ? 12 : 0)
        precondition(side * 2 + 12 <= size.width - 40 && height + 150 <= size.height)
        if size.width == 393 { precondition(side * 2 + 12 == 353) }
        print(Int(size.width), group.count, side, height)
      }
    }
    if CommandLine.arguments.count >= 2 {
      var grid = ChatChoice.home
      var sampleRecipe = recipe
      if CommandLine.arguments.count == 3 {
        let card = try JSONDecoder().decode(
          Card.self, from: Data(contentsOf: URL(fileURLWithPath: CommandLine.arguments[2])))
        grid = ChatChoice.contextual(card.id, card)
        precondition(grid.count == 4 && Set(grid.map(\.label)).count == 4)
        sampleRecipe = card.options[1].recipe!
        precondition(sampleRecipe.title == grid[1].label)
      }
      _ = NSApplication.shared
      let screen = CGSize(width: 393, height: 700)
      let preview = HStack(alignment: .top, spacing: 0) {
        ChoiceGrid(choices: grid, space: screen) { _ in }.frame(width: 393)
        ChoiceGrid(choices: ChatChoice.contextual(chat.id, chat), space: screen) { _ in }.frame(width: 393)
        ChoiceGrid(choices: Array(grid.prefix(2)), space: screen) { _ in }.frame(width: 393)
        RecipeCard(recipe: sampleRecipe).frame(width: 349).padding(.horizontal, 22)
      }.padding(.vertical, 16).background(Color.white).environment(\.colorScheme, .light)
      let renderer = ImageRenderer(content: preview)
      guard let image = renderer.cgImage,
        let png = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])
      else { throw APIError.invalid }
      try png.write(to: URL(fileURLWithPath: CommandLine.arguments[1]))
    }
  }
}
