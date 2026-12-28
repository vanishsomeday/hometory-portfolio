import SwiftUI

struct ReminderList: View {
  @ObservedObject var model: ChatModel
  @Binding var reminder: ChatModel.Reminder?
  let limit: Int?
  var body: some View {
    let sorted = model.reminders.sorted { $0.done != $1.done ? !$0.done : $0.date < $1.date }
    if sorted.isEmpty {
      Button {
        reminder = .init(title: "", category: "루틴", date: Date())
      } label: {
        Label("첫 일정 추가하기", systemImage: "plus.circle").foregroundStyle(.secondary).frame(
          minHeight: 44)
      }
    }
    VStack(spacing: 0) {
      ForEach(Array(sorted.prefix(limit ?? sorted.count))) { item in
        HStack {
          Button {
            if let i = model.reminders.firstIndex(where: { $0.id == item.id }) {
              let current = model.reminders[i]
              if let next = current.recurrence?.next(
                due: current.date, completed: Date(), anchor: current.anchorDay)
              {
                model.reminders[i].completedAt = Date()
                model.reminders[i].date = next
              } else {
                model.reminders[i].done.toggle()
              }
              model.persistJournal()
            }
          } label: {
            Image(systemName: item.done ? "checkmark.circle.fill" : "circle").font(
              .system(size: 30)
            ).foregroundStyle(item.category == "고정지출" ? Color.apricot : .sky).frame(
              width: 40, height: 52)
          }.accessibilityLabel("완료 상태 변경")
          Button {
            reminder = item
          } label: {
            HStack {
              VStack(alignment: .leading, spacing: 4) {
                Text(item.title).bold().strikethrough(item.done)
                Text(
                  [
                    item.category, item.recurrence?.rawValue,
                    item.completedAt.map {
                      "최근 완료 " + $0.formatted(date: .numeric, time: .omitted)
                    },
                  ].compactMap { $0 }.joined(separator: " · ")
                ).font(.caption).foregroundStyle(.secondary)
              }
              Spacer()
              Text(item.date, format: .dateTime.month(.twoDigits).day()).bold()
            }.font(.subheadline).frame(minHeight: 60).contentShape(Rectangle())
          }
        }
        Divider()
      }
    }
  }

}
struct ReminderEditor: View {
  @State var item: ChatModel.Reminder
  @ObservedObject var model: ChatModel
  @Environment(\.dismiss) private var dismiss
  @State private var confirm = false
  var body: some View {
    NavigationStack {
      Form {
        TextField("일정 이름", text: $item.title)
        if item.category == "입주" { Toggle("완료", isOn: $item.done) }
        DatePicker("날짜", selection: $item.date, displayedComponents: .date)
        Picker(
          "반복", selection: Binding(get: { item.recurrence ?? .once }, set: { item.recurrence = $0 })
        ) {
          ForEach(Recurrence.allCases, id: \.self) { Text($0.rawValue).tag($0) }
        }
        Picker("분류", selection: $item.category) {
          ForEach(["루틴", "고정지출", "입주", "기타"], id: \.self) { Text($0) }
        }
        if model.reminders.contains(where: { $0.id == item.id }) {
          Button("일정 삭제", role: .destructive) { confirm = true }.confirmationDialog(
            "이 일정을 삭제할까요?", isPresented: $confirm
          ) {
            Button("삭제", role: .destructive) {
              model.reminders.removeAll { $0.id == item.id }
              model.persistJournal()
              dismiss()
            }
          }
        }
      }.scrollContentBackground(.hidden).background(Color.paper).navigationTitle("생활달력")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
          ToolbarItem(placement: .cancellationAction) { Button("취소") { dismiss() } }
          ToolbarItem(placement: .confirmationAction) {
            Button("저장") {
              if item.anchorDay == nil
                || model.reminders.first(where: { $0.id == item.id })?.date != item.date
              {
                item.anchorDay = Calendar.current.component(.day, from: item.date)
              }
              if let i = model.reminders.firstIndex(where: { $0.id == item.id }) {
                if item.moveTemplate == nil, model.reminders[i].category == "입주" {
                  item.moveTemplate = model.reminders[i].title
                }
                model.reminders[i] = item
              } else {
                model.reminders.append(item)
              }
              model.persistJournal()
              dismiss()
            }.disabled(item.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
          }
        }
    }.presentationDetents([.medium, .large])
  }
}
