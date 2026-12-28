import Foundation

@main
struct VoiceStockSmoke {
  @MainActor static func main() throws {
    for (phrase, name, quantity, unit) in [
      ("우유 한 팩 추가해줘.", "우유", "1", "팩"),
      ("냉장고에 계란 10개 추가해 줘", "계란", "10", "개"),
      ("두부 한 모", "두부", "1", "모"),
      ("냉동실에 돼지고기 1.5kg 넣어 줘", "돼지고기", "1.5", "kg"),
      ("사과 두 개 샀어요", "사과", "2", "개"),
      ("물 500밀리리터", "물", "500", "ml"),
    ] {
      guard let item = VoiceStock.parse(phrase) else { fatalError(phrase) }
      precondition(item.name == name && item.quantity == quantity && item.unit == unit, phrase)
      if name == "돼지고기" { precondition(item.location == "냉동실") }
      let id = UUID()
      let payload = try JSONEncoder().encode(VoiceStock.Batch(request_id: id, items: [item]))
      let object = try JSONSerialization.jsonObject(with: payload) as! [String: Any]
      let rows = object["items"] as! [[String: Any]]
      precondition(object["request_id"] as? String == id.uuidString && rows.count == 1)
      precondition(
        rows[0]["kind"] as? String == "add" && rows[0]["quantity"] as? Double == Double(quantity))
      if name == "계란" { precondition(rows[0]["estimated"] as? Bool == true) }
    }
    for phrase in [
      "우유 한 팩 남았어?", "계란 두 개 썼어", "두부 한 모랑 우유 한 팩", "우유 0팩", "빵 -1개", "물 2.0001L", "배고파", "",
    ] {
      precondition(VoiceStock.parse(phrase) == nil, phrase)
    }
    precondition(IngredientUnit.review("계란", "모") == "개")
    precondition(IngredientUnit.review("우유", "모") == "팩")
    precondition(IngredientUnit.review("우유", "병") == "병")
    precondition(IngredientUnit.review("두부", "모") == "모")
    precondition(IngredientUnit.display("양파", "모") == "개 (추정)")
    precondition(ChatModel.topic("우유 두 팩 샀어", "confirmation") == "냉장고")
    precondition(ChatModel.topic("냉장고 털기", "recipe") == "식사")
    precondition(ChatModel.topic("이번 주 식비 얼마 남았어?", "chat") == "지출")
    precondition(ChatModel.topic("냉장고 청소 어떻게 해?", "chat") == "생활")
    precondition(ChatModel.topic("그럼 다른 거", "chat", previous: "식사") == "식사")
    let model = ChatModel(base: URL(string: "https://test.invalid")!)
    let id = UUID()
    for _ in 0..<2 { model.recordChange(id, title: "우유 한 팩 추가해줘", summary: "우유 +1팩") }
    precondition(
      model.turns.count == 1 && model.turns[0].result == "우유 +1팩"
        && model.turns[0].reply.type == "inventory")
    print("Voice inventory: 6 additions, 8 exclusions, batch encoding and journal replay passed")
  }
}
