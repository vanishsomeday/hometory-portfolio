import SwiftUI

struct FoodCalendar: View {
  let stock: [FoodHome.Stock]
  let photos: [String: IngredientPhoto]
  let edit: (FoodHome.Stock) -> Void
  let ask: (String) -> Void
  @State private var selected = FoodMonth.today
  private var rows: [FoodHome.Stock] {
    stock.filter { $0.quantity > 0 && $0.check_date != nil }
  }
  private func kind(_ x: FoodHome.Stock) -> String {
    if x.expiry_type == "check" { return "확인일" }
    return x.estimated == true ? "추정 소비기한" : "소비기한"
  }
  private func tone(_ x: FoodHome.Stock) -> Color {
    if x.expiry_type == "check" { return .secondary }
    let days = x.days_left ?? 4
    return days < 0 ? .red : days <= 3 ? .inkOrange : .green
  }
  private func dayCell(_ day: String, items: [FoodHome.Stock]) -> some View {
    let active = selected == day
    let number = String(Int(day.suffix(2)) ?? 0)
    return Button {
      selected = day
    } label: {
      VStack(spacing: 4) {
        Text(number).font(.subheadline.weight(active ? .bold : .regular))
          .foregroundStyle(active ? Color.white : .primary)
          .frame(width: 27, height: 27)
          .background(active ? Color.inkOrange : .clear, in: Circle())
          .overlay(Circle().stroke(day == FoodMonth.today ? Color.inkOrange : .clear))
        HStack(spacing: 1) {
          if let item = items.first {
            PantryArt(name: item.name, photo: photos[item.name], size: 17)
              .frame(width: 17, height: 17).clipShape(Circle())
              .overlay(Circle().stroke(tone(item), style: StrokeStyle(
                lineWidth: 1.6, dash: item.estimated == true && item.expiry_type != "check" ? [3,2] : [])))
            if items.count > 1 {
              Text("+\(items.count - 1)").font(.caption2.bold()).lineLimit(1).minimumScaleFactor(0.5)
            }
          }
        }.frame(height: 19)
      }.frame(maxWidth: .infinity, minHeight: 58)
        .background(active ? Color.apricot.opacity(0.15) : .clear, in: RoundedRectangle(cornerRadius: 10))
        .contentShape(Rectangle())
    }.buttonStyle(.plain)
      .accessibilityLabel("\(day), 재료 \(items.count)건")
      .accessibilityAddTraits(active ? .isSelected : [])
  }
  var body: some View {
    let month = FoodMonth(selected)
    let grouped = Dictionary(grouping: rows) { $0.check_date ?? "" }
    let items = grouped[selected] ?? []
    VStack(alignment: .leading, spacing: 14) {
      HStack {
        Button { selected = month.shift(-1) } label: {
          Image(systemName: "chevron.left").frame(width: 36, height: 44)
        }.accessibilityLabel("이전 달")
        Text(month.title).font(.headline)
        Button { selected = month.shift(1) } label: {
          Image(systemName: "chevron.right").frame(width: 36, height: 44)
        }.accessibilityLabel("다음 달")
        Spacer()
        Button("오늘") { selected = FoodMonth.today }.font(.subheadline.bold())
      }.tint(.inkOrange)
      LazyVGrid(columns: Array(repeating: GridItem(.flexible(minimum: 0), spacing: 1), count: 7), spacing: 4) {
        ForEach(["일","월","화","수","목","금","토"], id: \.self) { day in
          Text(day).font(.caption.bold()).foregroundStyle(day == "일" ? Color.red : .secondary)
        }
        ForEach(month.cells.indices, id: \.self) { index in
          if let day = month.cells[index] {
            dayCell(day, items: grouped[day] ?? [])
          } else { Color.clear.frame(height: 1) }
        }
      }
      Text("빨강 경과 · 주황 3일 이내 · 초록 4일 이상\n점선은 추정 소비기한, 회색은 상태 확인일이에요.")
        .font(.caption).foregroundStyle(.secondary)
      Divider()
      Text("\(month.month)월 \(month.day)일 · \(items.count)건").font(.headline)
      if items.isEmpty {
        Text("이날 확인할 재료가 없어요.").foregroundStyle(.secondary)
      }
      ForEach(items) { item in
        Button { edit(item) } label: {
          HStack {
            PantryArt(name: item.name, photo: photos[item.name], size: 42)
              .frame(width: 42, height: 42).clipShape(Circle())
            VStack(alignment: .leading, spacing: 4) {
              Text(item.name).font(.body.bold())
              Text(kind(item) + ((item.days_left ?? 0) < 0 ? " 경과 · 상태 확인" : ""))
                .font(.caption).foregroundStyle(tone(item))
            }
            Spacer()
            Text(item.unit == "보유분" ? "보유" : item.quantity.formatted() + item.displayUnit)
              .font(.subheadline)
            Image(systemName: "chevron.right").font(.caption)
          }.contentShape(Rectangle())
        }.buttonStyle(.plain)
        if let photo = photos[item.name] {
          Link("사진 · " + photo.credit, destination: photo.source).font(.caption)
        }
      }
      let names = items.filter { ($0.days_left ?? -1) >= 0 && $0.expiry_type != "check" }.map(\.name)
      if !names.isEmpty {
        Button { ask(FoodMonth.question(names)) } label: {
          Text("이 재료로 요리 추천받기").houseAction()
        }
      }
    }
  }
}
