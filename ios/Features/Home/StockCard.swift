import SwiftUI

struct StockCard<Art: View, Quantity: View>: View {
  let name: String
  let days: Int?
  let deadline: String
  @ViewBuilder let art: () -> Art
  @ViewBuilder let quantity: () -> Quantity

  private var urgent: Bool { (days ?? Int.max) <= 3 }
  private var due: String {
    guard let days else { return "" }
    if days < 0 { return deadline + " 경과" }
    return deadline + (days == 0 ? " 오늘" : " D-\(days)")
  }
  var body: some View {
    VStack(alignment: .leading, spacing: 0) {
      Color.clear.aspectRatio(1.54, contentMode: .fit)
        .overlay { art() }
        .clipShape(UnevenRoundedRectangle(topLeadingRadius: 8, topTrailingRadius: 8))
        .padding([.horizontal, .top], 6)
      VStack(alignment: .leading, spacing: 4) {
        Text(name).font(.subheadline.bold()).fixedSize(horizontal: false, vertical: true)
        ViewThatFits(in: .horizontal) {
          HStack(alignment: .lastTextBaseline, spacing: 3) {
            quantity().fixedSize(horizontal: true, vertical: false)
            Spacer(minLength: 0)
            hint.fixedSize(horizontal: true, vertical: false)
          }
          VStack(alignment: .leading, spacing: 3) {
            quantity()
            hint
          }
        }.font(.title3.bold())
      }.padding(.horizontal, 12).padding(.vertical, 10)
    }
    .foregroundStyle(.black)
    .background(urgent ? Color.apricot : Color.white, in: RoundedRectangle(cornerRadius: 10))
  }
  @ViewBuilder private var hint: some View {
    if days != nil {
      Text(due).font(.caption.weight(.semibold)).foregroundStyle(urgent ? Color.white : Color.black)
    }
  }
}
