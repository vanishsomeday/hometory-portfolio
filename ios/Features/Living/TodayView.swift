import SwiftUI

struct TodayView: View {
  let items: [HomePlan.Task]
  var title = "오늘 챙길 것"
  let select: (HomePlan.Task) -> Void
  @State private var expanded = false
  var body: some View {
    VStack(spacing: 0) {
      HStack {
        Text(title).font(.headline)
        Spacer()
        Button {
          expanded.toggle()
        } label: {
          Text((items.count > 3 ? (expanded ? "접기  " : "전체 보기  ") : "") + "\(items.count)개")
            .font(.footnote).foregroundStyle(.secondary).frame(minHeight: 44)
        }.disabled(items.count <= 3)
      }
      if items.isEmpty {
        Text("3일 안에 확인할 재료가 없어요.").font(.subheadline).foregroundStyle(.secondary).frame(minHeight: 58)
      }
      ForEach(Array(items.prefix(expanded ? items.count : 3))) { item in
        Button {
          select(item)
        } label: {
          HStack(spacing: 12) {
            Image("DiaryFridge")
            .resizable().scaledToFit().frame(width: 18, height: 18).frame(width: 38, height: 38)
            .background(Color(red: 1, green: 0.88, blue: 0.8),
              in: Circle())
            VStack(alignment: .leading, spacing: 3) {
              Text(item.title).font(.subheadline.bold())
              Text(item.subtitle).font(.caption).foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
            Text(item.due).font(.subheadline.bold()).foregroundStyle(
              item.days <= 1 ? Color.inkOrange : Color.primary)
          }.frame(minHeight: 58).contentShape(Rectangle())
        }
        if item.id != items.prefix(expanded ? items.count : 3).last?.id {
          Divider().padding(.leading, 50)
        }
      }
    }
  }
}
