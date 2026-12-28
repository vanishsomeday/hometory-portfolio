import SwiftUI

struct TodayView: View {
  let stock: [FoodHome.Stock]
  let reminders: [ChatModel.Reminder]
  let select: (HousePage) -> Void
  var body: some View {
    let foods = stock.filter { ($0.days_left ?? 4) <= 3 }.sorted {
      ($0.days_left ?? 4) < ($1.days_left ?? 4)
    }
    let tasks = reminders.filter {
      !$0.done && $0.date < Calendar.current.startOfDay(for: Date()).addingTimeInterval(86400)
    }.sorted { $0.date < $1.date }
    if !foods.isEmpty || !tasks.isEmpty {
      VStack(alignment: .leading, spacing: 12) {
        Text("오늘 챙길 것 · \(foods.count+tasks.count)건").font(.headline)
        ForEach(foods) { food in
          Button {
            select(.stock)
          } label: {
            LabeledContent(food.name, value: food.dateHint ?? "기한 확인").frame(minHeight: 44)
          }
        }
        ForEach(tasks) { task in
          Button {
            select(.calendar)
          } label: {
            LabeledContent(task.title, value: task.category).frame(minHeight: 44)
          }
        }
      }.padding().raised()
    }
  }
}

struct MoveChecklist: View {
  @ObservedObject var model: ChatModel
  var body: some View {
    DisclosureGroup("입주 체크리스트") {
      ForEach(
        ["공과금 계량기 사진 남기기", "집 상태와 하자 기록", "전입신고 일정 확인", "인터넷 설치 확인", "분리배출 장소 확인"], id: \.self
      ) { name in
        let added = model.reminders.contains { $0.category == "입주" && $0.title == name }
        Button {
          model.reminders.append(.init(title: name, category: "입주", date: Date()))
          model.persistJournal()
        } label: {
          Label(name, systemImage: added ? "checkmark.circle" : "plus.circle").frame(
            maxWidth: .infinity, minHeight: 44, alignment: .leading)
        }.disabled(added)
      }
    }.padding().raised()
  }
}
