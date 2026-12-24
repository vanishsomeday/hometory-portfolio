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
  var body: some View {
    LazyVGrid(columns: [GridItem(.adaptive(minimum: 130), spacing: 12)], spacing: 12) {
      ForEach(names, id: \.self) { name in
        HStack(spacing: 8) {
          Image(systemName: "leaf").font(.subheadline).foregroundStyle(Color.pineInk)
          Text(name).font(.body.bold()).fixedSize(horizontal: false, vertical: true)
        }.padding(12).frame(maxWidth: .infinity, minHeight: 64, alignment: .leading)
          .background(.white, in: RoundedRectangle(cornerRadius: 14))
      }
    }
  }
}
