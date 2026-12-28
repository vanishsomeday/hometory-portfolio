import SwiftUI

struct StockCard<Art: View, Quantity: View>: View {
  let group: StockGroup
  @ViewBuilder let art: () -> Art
  @ViewBuilder let quantity: () -> Quantity
  private var places: String {
    let values = Set(group.lots.compactMap(\.location).filter { !$0.isEmpty })
    if values.count > 1 { return "\(values.count)곳" }
    let place = values.first ?? ""
    return place == "냉장고" ? "냉장" : place
  }
  var body: some View {
    let item = group.first
    VStack(alignment: .leading, spacing: 9) {
      Color.clear.aspectRatio(159 / 84, contentMode: .fit).overlay { art() }
        .clipShape(RoundedRectangle(cornerRadius: 8))
        .overlay(alignment: .topLeading) {
          if let hint = item.dateHint {
            Text(
              hint.replacingOccurrences(of: " · ", with: " ").replacingOccurrences(
                of: "-", with: ".")
            )
            .font(.system(size: 11, weight: .bold)).foregroundStyle(.white)
            .padding(.horizontal, 9).padding(.vertical, 4)
            .background((item.days_left ?? 1) < 0 ? Color.red : Color.apricot, in: Capsule())
            .padding(5)
          }
        }
      VStack(alignment: .leading, spacing: 5) {
        HStack {
          Text(item.name).font(.subheadline.bold())
          if group.lots.count > 1 {
            Text("\(group.lots.count)건").font(.caption).foregroundStyle(.secondary)
          }
        }
        ViewThatFits(in: .horizontal) {
          HStack(alignment: .lastTextBaseline, spacing: 4) {
            quantity().fixedSize(horizontal: true, vertical: false)
            Spacer(minLength: 0)
            Text(places).font(.caption).fixedSize()
          }
          VStack(alignment: .leading) {
            quantity()
            Text(places).font(.caption)
          }
        }.font(.title3.bold())
      }.padding(.horizontal, 10).padding(.bottom, 8)
    }.padding(6).foregroundStyle(.black)
      .background(
        Color(red: 1, green: 233 / 255, blue: 220 / 255), in: RoundedRectangle(cornerRadius: 10)
      )
      .shadow(color: .apricot.opacity(0.15), radius: 5, y: 2)
  }
}
