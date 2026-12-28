import SwiftUI
import UserNotifications

struct ChatDrawer: View {
  let close: () -> Void
  let select: (HousePage?) -> Void
  var body: some View {
    VStack(alignment: .leading, spacing: 10) {
      Button(action: close) {
        Image(systemName: "xmark").frame(width: 44, height: 44)
      }.accessibilityLabel("메뉴 닫기").frame(maxWidth: .infinity, alignment: .trailing)
      HStack {
        Image("HouseMark").resizable().scaledToFit().frame(width: 58, height: 58)
        Text("차곡").font(.title2.bold())
      }
      Divider()
      ScrollView {
        VStack(spacing: 2) {
          ForEach(HousePage.allCases) { item in
            Button {
              select(item)
            } label: {
              HStack(spacing: 16) {
                Image(item.icon).resizable().scaledToFit().frame(width: 24, height: 24)
                Text(item == .home ? "홈 화면" : item.rawValue)
              }.frame(maxWidth: .infinity, minHeight: 54, alignment: .leading).contentShape(
                Rectangle())
            }
          }
        }
      }
      Divider()
      Button {
        select(nil)
      } label: {
        Label("계정 및 설정", systemImage: "gearshape").frame(minHeight: 48)
      }
    }.font(.body.weight(.medium)).padding(.horizontal, 20).padding(.bottom, 16)
      .frame(maxWidth: 260).background(Color.white.ignoresSafeArea()).shadow(
        color: .black.opacity(0.08), radius: 8)
  }
}

struct HouseNotices: View {
  let stock: [FoodHome.Stock]
  let reminders: [ChatModel.Reminder]
  let remaining: Int?
  let select: (HousePage) -> Void
  @Environment(\.dismiss) private var dismiss
  @State private var filter = "전체"
  @State private var delivered: [Entry] = []
  private struct Entry {
    let category, title, detail: String
    let tab: HousePage
  }
  private var entries: [Entry] {
    var rows = stock.filter { ($0.days_left ?? 4) <= 3 }
      .sorted { ($0.days_left ?? 4) < ($1.days_left ?? 4) }
      .map {
        Entry(category: "냉장고", title: $0.name, detail: $0.dateHint ?? "보관 상태 확인", tab: .stock)
      }
    for item in reminders.filter({ !$0.done }).sorted(by: { $0.date < $1.date }) {
      rows.append(
        Entry(
          category: "생활", title: item.title,
          detail: item.date.formatted(date: .abbreviated, time: .omitted), tab: .calendar))
    }
    if let remaining {
      rows.append(
        Entry(
          category: "지출", title: "이번 주 남은 식비", detail: remaining.formatted() + "원", tab: .wallet))
    }
    return (delivered + rows).filter { filter == "전체" || filter == $0.category }
  }
  var body: some View {
    NavigationStack {
      ScrollView {
        VStack(alignment: .leading, spacing: 18) {
          NavigationLink("재료별 알림 설정") { StockAlerts(items: stock) }
          Text("토리가 챙겨온 소식").font(.title3.bold()).foregroundStyle(Color.inkOrange)
          HStack {
            ForEach(["전체", "냉장고", "생활", "지출"], id: \.self) { name in
              Button {
                filter = name
              } label: {
                Text(name).font(.subheadline.bold()).frame(maxWidth: .infinity, minHeight: 44)
                  .background(filter == name ? Color.apricot : .white, in: Capsule())
              }.accessibilityAddTraits(filter == name ? .isSelected : [])
            }
          }
          let rows = entries
          Text("확인할 항목 \(rows.count)건").font(.headline)
          if rows.isEmpty { Text("지금 확인할 항목이 없어요.").foregroundStyle(Color.noteInk) }
          ForEach(rows.indices, id: \.self) { index in
            let row = rows[index]
            Button {
              select(row.tab)
            } label: {
              HStack {
                VStack(alignment: .leading, spacing: 5) {
                  Text(row.category).font(.footnote.bold()).foregroundStyle(Color.inkOrange)
                  Text(row.title).font(.headline)
                  Text(row.detail).font(.subheadline).foregroundStyle(Color.noteInk)
                }
                Spacer()
                Image(systemName: "chevron.right").font(.footnote)
              }.padding().raised()
            }
          }
        }.frame(maxWidth: .infinity, alignment: .leading).padding(20)
      }.task {
        let list = await UNUserNotificationCenter.current().deliveredNotifications()
        delivered = list.sorted { $0.date > $1.date }.map {
          Entry(
            category: "냉장고", title: $0.request.content.body,
            detail: $0.date.formatted(date: .abbreviated, time: .shortened), tab: .stock)
        }
      }.background(Color.paper).navigationTitle("알림").navigationBarTitleDisplayMode(.inline)
        .toolbar { Button("닫기") { dismiss() } }
    }.buttonStyle(.plain)
  }
}
