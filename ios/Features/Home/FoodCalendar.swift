import SwiftUI

extension LotTiming.Level {
  fileprivate var color: Color {
    switch self {
    case .urgent: Color(red: 189 / 255, green: 49 / 255, blue: 49 / 255)
    case .middle: Color(red: 33 / 255, green: 115 / 255, blue: 67 / 255)
    case .early: .chagokBlack
    case .check: Color(red: 111 / 255, green: 101 / 255, blue: 93 / 255)
    }
  }
}

private struct CalendarLegend: View {
  private func item(_ level: LotTiming.Level, _ title: String, _ colorName: String) -> some View {
    HStack(spacing: 5) {
      Circle().fill(level.color).frame(width: 10, height: 10)
      Text(title)
    }
    .fixedSize()
    .accessibilityElement(children: .ignore)
    .accessibilityLabel("\(colorName), \(title)")
  }

  private var firstPair: some View {
    HStack(spacing: 14) {
      item(.urgent, "임박·경과", "빨강")
      item(.middle, "중간", "초록")
    }
  }

  private var secondPair: some View {
    HStack(spacing: 14) {
      item(.early, "여유", "검정")
      item(.check, "확인일", "회색")
    }
  }

  var body: some View {
    ViewThatFits(in: .horizontal) {
      HStack(spacing: 14) { firstPair; secondPair }
      VStack(alignment: .leading, spacing: 4) { firstPair; secondPair }
      VStack(alignment: .leading, spacing: 4) {
        item(.urgent, "임박·경과", "빨강")
        item(.middle, "중간", "초록")
        item(.early, "여유", "검정")
        item(.check, "확인일", "회색")
      }
    }
    .font(.footnote)
    .foregroundStyle(Color.clickButton)
  }
}

struct FoodCalendar: View {
  let model: ChatModel
  let revision: Int
  let stock: [FoodHome.Stock]
  let photos: [String: IngredientPhoto]
  let edit: (FoodHome.Stock) -> Void
  let ask: (String) -> Void
  @State private var selected = FoodMonth.today
  @State private var totals: [String: Int] = [:]
  @State private var failed = false
  @State private var retry = 0
  @State private var today = FoodMonth.today

  private struct Entry: Identifiable {
    let item: FoodHome.Stock
    let timing: LotTiming
    var id: UUID { item.id }
  }
  private var entries: [String: [Entry]] {
    var result: [String: [Entry]] = [:]
    let formatter = ReceiptLine.day
    guard let now = formatter.date(from: today) else { return [:] }
    for item in stock where item.quantity > 0 {
      guard let day = item.check_date, let due = formatter.date(from: day) else { continue }
      let span = item.purchased_at.flatMap(formatter.date(from:)).map {
        Int(due.timeIntervalSince($0) / 86400)
      }
      let timing = LotTiming(
        days: Int(due.timeIntervalSince(now) / 86400), span: span,
        check: item.expiry_type == "check",
        estimated: item.estimated == true || item.expiry_type == "estimate")
      result[day, default: []].append(Entry(item: item, timing: timing))
    }
    return result.mapValues { $0.sorted { $0.timing.level.rawValue < $1.timing.level.rawValue } }
  }

  private func dayCell(_ day: String, items: [Entry]) -> some View {
    let active = selected == day
    let amount = totals[day] ?? 0
    let number = String(Int(day.suffix(2)) ?? 0)
    return Button {
      selected = day
    } label: {
      VStack(spacing: 4) {
        Text(number).font(.subheadline.weight(active ? .bold : .regular))
          .foregroundStyle(active ? Color.white : .primary)
          .frame(width: 27, height: 27)
          .background(active ? Color.inkOrange : .clear, in: Circle())
          .overlay(Circle().stroke(day == today ? Color.inkOrange : .clear))
        HStack(spacing: 3) {
          ForEach(items.prefix(3)) { entry in
            Circle().fill(entry.timing.level.color).frame(width: 7, height: 7)
          }
        }.frame(height: 8)
        Group {
          if amount > 0 {
            ViewThatFits(in: .horizontal) {
              Text("-" + amount.formatted()).fixedSize()
              Text(
                "-"
                  + amount.formatted(
                    .number.notation(.compactName).precision(.significantDigits(1...2))
                      .locale(Locale(identifier: "ko_KR")))
              ).minimumScaleFactor(0.65)
            }.font(.system(size: 11, weight: .medium)).foregroundStyle(Color.inkOrange).lineLimit(1)
          } else {
            Color.clear
          }
        }.frame(height: 14)
      }.frame(maxWidth: .infinity, minHeight: 64)
        .background(
          active ? Color.apricot.opacity(0.15) : .clear, in: RoundedRectangle(cornerRadius: 10)
        )
        .contentShape(Rectangle())
    }.buttonStyle(.plain)
      .accessibilityLabel("\(day), 재료 \(items.count)건" + (amount > 0 ? ", 지출 \(amount)원" : ""))
      .accessibilityAddTraits(active ? .isSelected : [])
  }
  var body: some View {
    let month = FoodMonth(selected)
    let grouped = entries
    let items = grouped[selected] ?? []
    VStack(alignment: .leading, spacing: 14) {
      HStack {
        Button {
          selected = month.shift(-1)
        } label: {
          Image(systemName: "chevron.left").frame(width: 36, height: 44)
        }.accessibilityLabel("이전 달")
        Text(month.title).font(.headline)
        Button {
          selected = month.shift(1)
        } label: {
          Image(systemName: "chevron.right").frame(width: 36, height: 44)
        }.accessibilityLabel("다음 달")
        Spacer()
        Button("오늘") { selected = FoodMonth.today }.font(.subheadline.bold())
      }.tint(.inkOrange)
      LazyVGrid(
        columns: Array(repeating: GridItem(.flexible(minimum: 0), spacing: 1), count: 7), spacing: 4
      ) {
        ForEach(["일", "월", "화", "수", "목", "금", "토"], id: \.self) { day in
          Text(day).font(.caption.bold()).foregroundStyle(day == "일" ? Color.red : .secondary)
        }
        ForEach(month.cells.indices, id: \.self) { index in
          if let day = month.cells[index] {
            dayCell(day, items: grouped[day] ?? [])
          } else {
            Color.clear.frame(height: 1)
          }
        }
      }
      if failed { Button("지출 조회 실패 · 다시 시도") { retry += 1 }.foregroundStyle(Color.inkOrange) }
      CalendarLegend()
      Divider()
      Text("\(month.month)월 \(month.day)일 · 재료 \(items.count)건").font(.headline)
      if let amount = totals[selected], amount > 0 {
        Label("지출 -\(amount.formatted())원", systemImage: "wallet.pass").font(.subheadline)
      }
      if items.isEmpty {
        Text("이날 확인할 재료가 없어요.").foregroundStyle(.secondary)
      }
      ForEach(items) { entry in
        let item = entry.item
        Button {
          edit(item)
        } label: {
          HStack {
            PantryArt(name: item.name, photo: photos[item.name], size: 42)
              .frame(width: 42, height: 42).clipShape(Circle())
            VStack(alignment: .leading, spacing: 4) {
              Text(item.name).font(.body.bold())
              Text(entry.timing.label).font(.caption).foregroundStyle(entry.timing.level.color)
              if let location = item.location, !location.isEmpty {
                Text(location).font(.caption).foregroundStyle(.secondary)
              }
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
      let names = items.filter { selected >= today && $0.timing.level != .check }.map(\.item.name)
      if !names.isEmpty {
        Button {
          ask(FoodMonth.question(names))
        } label: {
          Text("이 재료로 요리 추천받기").houseAction()
        }
      }
    }.task(id: "\(month.title)-\(today)-\(revision)-\(retry)") {
      totals = [:]
      failed = false
      let days = month.cells.compactMap { $0 }
      guard let first = days.first, let last = days.last, first <= today else { return }
      do {
        let payload = try JSONEncoder().encode(["first_day": first, "last_day": min(last, today)])
        let records: [ExpenseRecord] = try await model.food("expenses/period", payload)
        try Task.checkCancellation()
        totals = records.reduce(into: [:]) { $0[$1.day, default: 0] += $1.total }
      } catch { if !Task.isCancelled { failed = true } }
    }.task(id: revision) {
      today = FoodMonth.today
      var cal = Calendar(identifier: .gregorian)
      cal.timeZone = ReceiptLine.day.timeZone
      while !Task.isCancelled, let end = cal.dateInterval(of: .day, for: Date())?.end {
        do { try await Task.sleep(for: .seconds(max(1, end.timeIntervalSinceNow + 0.1))) } catch {
          return
        }
        today = FoodMonth.today
      }
    }
  }
}
