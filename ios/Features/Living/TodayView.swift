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
        Text("지금 챙길 일이 없어요.").font(.subheadline).foregroundStyle(.secondary).frame(minHeight: 58)
      }
      ForEach(Array(items.prefix(expanded ? items.count : 3))) { item in
        Button {
          select(item)
        } label: {
          HStack(spacing: 12) {
            Image(
              item.isFood ? "DiaryFridge" : item.kind == .wallet ? "DiaryAcorn" : "DiaryCalendar"
            )
            .resizable().scaledToFit().frame(width: 18, height: 18).frame(width: 38, height: 38)
            .background(
              item.isFood
                ? Color(red: 1, green: 0.88, blue: 0.8) : Color(red: 0.88, green: 0.94, blue: 1),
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

struct MoveChecklist: View {
  @ObservedObject var model: ChatModel
  @Binding var reminder: ChatModel.Reminder?
  private let suggestions = [
    "공과금 계량기 사진 남기기", "집 상태와 하자 기록", "전입신고 일정 확인", "인터넷 설치 확인", "분리배출 장소 확인",
  ]
  var body: some View {
    let registered = model.reminders.filter { $0.category == "입주" }
    DisclosureGroup("입주 체크리스트") {
      ForEach(registered) { item in
        Button {
          reminder = item
        } label: {
          HStack {
            Text(item.title).strikethrough(item.done)
            Spacer()
            Text(item.date, format: .dateTime.month().day()).font(.footnote)
            Image(systemName: "pencil")
          }.frame(minHeight: 44).contentShape(Rectangle())
        }.accessibilityHint("이름, 날짜, 완료 상태를 수정하거나 삭제할 수 있어요.")
      }
      ForEach(
        suggestions.filter { name in
          !registered.contains { $0.moveTemplate == name || $0.title == name }
        }, id: \.self
      ) { name in
        Button {
          reminder = .init(title: name, category: "입주", date: Date(), moveTemplate: name)
        } label: {
          Label(name, systemImage: "plus.circle").frame(
            maxWidth: .infinity, minHeight: 44, alignment: .leading)
        }
      }
      Button("내 항목 추가") { reminder = .init(title: "", category: "입주", date: Date()) }
        .frame(minHeight: 44)
    }.padding().raised()
  }
}
