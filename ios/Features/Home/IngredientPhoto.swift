import SwiftUI

struct IngredientPhoto: Decodable, Sendable {
  let url: URL
  let source: URL
  let credit: String

  static let bundled = [
    "계란": "Eggs", "달걀": "Eggs", "두부": "Tofu", "즉석밥": "PantryRice", "간장": "PantrySoy",
  ]
}

struct PantryArt: View {
  let name: String
  let photo: IngredientPhoto?
  let size: CGFloat

  var body: some View {
    if let asset = IngredientPhoto.bundled[name] {
      Image(asset).resizable().scaledToFill()
    } else if let photo {
      AsyncImage(url: photo.url) { phase in
        if let image = phase.image {
          image.resizable().scaledToFill()
        } else {
          IngredientArt(name: name, size: size)
        }
      }
    } else {
      IngredientArt(name: name, size: size)
    }
  }
}
