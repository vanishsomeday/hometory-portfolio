import SwiftUI

struct HomeDashboard: View {
  let plan: HomePlan
  let name: String
  let budget: Int?
  let spent: Int
  let settings, notices: () -> Void
  let select: (HomePlan.Task) -> Void
  let navigate: (HousePage) -> Void
  let send: (String) -> Void
  let voice: () -> Void
  @State private var text = ""
  @FocusState private var focused: Bool
  @Environment(\.dynamicTypeSize) private var type
  private var message: String { text.trimmingCharacters(in: .whitespacesAndNewlines) }
  private func submit() {
    guard !message.isEmpty, message.count <= 400 else { return }
    send(message)
    text = ""
    focused = false
  }
  var body: some View {
    VStack(spacing: 0) {
      VStack(spacing: 12) {
        HStack(spacing: 0) {
          Image("HouseMark").resizable().scaledToFit().frame(width: 66, height: 66).frame(
            width: 42, height: 44
          ).clipped()
          Text("차곡").font(.system(size: 24, weight: .heavy, design: .rounded)).padding(.leading, 5)
          Spacer()
          Button(action: notices) { Image(systemName: "bell").frame(width: 44, height: 44) }
            .accessibilityLabel("알림")
          Button(action: settings) {
            Image(systemName: "person.crop.circle").frame(width: 44, height: 44)
          }.accessibilityLabel("이름 및 계정 설정")
        }.font(.title2).foregroundStyle(.white).padding(.leading, 18).padding(.trailing, 11)
        HStack(alignment: .bottom, spacing: 0) {
          VStack(alignment: .leading, spacing: 10) {
            Text((name.isEmpty ? "오늘은" : name + "님, 오늘은") + "\n" + plan.headline)
              .font(.system(size: 26, weight: .bold)).lineSpacing(2).fixedSize(
                horizontal: false, vertical: true)
            Text(plan.detail).font(.subheadline).fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 12)
          }.padding(.top, 8).frame(maxWidth: .infinity, alignment: .leading)
          if !type.isAccessibilitySize {
            Color.clear.frame(maxWidth: 166).aspectRatio(166 / 160, contentMode: .fit)
              .overlay { Image("Tori").resizable().scaledToFill().scaleEffect(1.34) }.clipped()
              .accessibilityHidden(
                true)
          }
        }.padding(.leading, 20).padding(.trailing, 5).frame(minHeight: 160)
      }.padding(.bottom, 30).padding(.top, 4)
        .background(
          Color.apricot,
          in: UnevenRoundedRectangle(bottomLeadingRadius: 32, bottomTrailingRadius: 32))
      HStack(spacing: 6) {
        TextField("", text: $text)
          .background(alignment: .leading) {
            if text.isEmpty {
              Text(plan.suggestion).foregroundStyle(.secondary).lineLimit(1).allowsHitTesting(false)
            }
          }
          .accessibilityHint(plan.suggestion)
          .focused($focused).submitLabel(.send).onSubmit(submit).accessibilityLabel("토리에게 질문")
        Button {
          if message.isEmpty {
            focused = false
            voice()
          } else {
            submit()
          }
        } label: {
          Image(systemName: message.isEmpty ? "mic" : "arrow.up").font(.title3.bold())
            .foregroundStyle(.white)
            .frame(width: 44, height: 44).background(Color.apricot, in: Circle())
        }.disabled(message.count > 400).accessibilityLabel(message.isEmpty ? "음성 입력" : "질문 보내기")
      }.padding(.leading, 22).padding(.trailing, 8).frame(minHeight: 60).background(
        .white, in: Capsule()
      )
      .padding(.horizontal, 20).padding(.top, -32)
      if focused && message.isEmpty {
        Button {
          text = plan.suggestion
          focused = true
        } label: {
          Label(plan.suggestion, systemImage: "arrow.up.left").font(.subheadline).padding(
            .horizontal, 16
          ).frame(minHeight: 44)
        }.accessibilityHint("추천 질문을 입력창에 채웁니다")
      }
      if message.count > 400 { Text("400자 이내로 입력해 주세요.").font(.footnote).foregroundStyle(.red) }
      TodayView(items: plan.tasks, select: select).padding(.horizontal, 20).padding(.top, 16)
      let layout =
        type.isAccessibilitySize
        ? AnyLayout(VStackLayout(spacing: 12)) : AnyLayout(HStackLayout(spacing: 12))
      layout {
        summary(.stock, "냉장고", "재료 \(plan.names.count)종") {
          HStack(spacing: 9) {
            ForEach(Array(plan.names.prefix(2)), id: \.self) { food in
              Color.clear.aspectRatio(1, contentMode: .fit).frame(maxWidth: 64, maxHeight: 64)
                .overlay {
                  if ["두부", "계란", "달걀"].contains(food) {
                    Image(food == "두부" ? "Tofu" : "Eggs").resizable().scaledToFill()
                  } else {
                    IngredientArt(name: food, size: 42)
                  }
                }.clipShape(RoundedRectangle(cornerRadius: 10)).accessibilityLabel(food)
            }
            if plan.names.isEmpty { Text("재료 추가하기").font(.caption) }
          }
        }
        summary(.wallet, "이번 주 남은 식비", budget.map { ($0 - spent).formatted() + "원" } ?? "예산 설정") {
          VStack(alignment: .leading, spacing: 12) {
            if let budget, budget > 0 {
              GeometryReader { g in
                Capsule().fill(Color(red: 1, green: 0.88, blue: 0.8)).overlay(alignment: .leading) {
                  Capsule().fill(Color.apricot).frame(
                    width: g.size.width * min(1, max(0, CGFloat(spent) / CGFloat(budget))))
                }
              }.frame(height: 10)
              Text("예산 \(budget.formatted())원 중 \(spent.formatted())원 사용").font(.caption2)
                .lineLimit(2).minimumScaleFactor(0.85)
                .foregroundStyle(.secondary)
            } else {
              Text("이번 주 \(spent.formatted())원 사용").font(.caption)
            }
          }
        }
      }.padding(.horizontal, 20).padding(.top, 16)
    }
  }

  private func summary<Body: View>(
    _ page: HousePage, _ title: String, _ value: String, @ViewBuilder content: () -> Body
  ) -> some View {
    Button {
      navigate(page)
    } label: {
      VStack(alignment: .leading, spacing: 4) {
        Text(title).font(.footnote).foregroundStyle(.secondary)
        Text(value).font(.title3.bold()).minimumScaleFactor(0.75).lineLimit(2)
        Spacer(minLength: 10)
        content()
      }.frame(maxWidth: .infinity, minHeight: 132, alignment: .leading).padding(16).background(
        .white, in: RoundedRectangle(cornerRadius: 20))
    }
  }
}
