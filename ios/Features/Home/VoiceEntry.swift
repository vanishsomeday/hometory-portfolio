import AVFoundation
import SwiftUI

struct VoiceEntry: View {
  @ObservedObject var model: ChatModel
  var inventoryOnly = false
  var initial = ""
  let send: (String) -> Void
  let saved: () -> Void
  @Environment(\.dismiss) private var dismiss
  @Environment(\.scenePhase) private var phase
  @Environment(\.dynamicTypeSize) private var size
  @StateObject private var speech = ChatSpeech()
  @State private var text = ""
  @State private var review = false
  @State private var editing = false
  @State private var item: VoiceStock?
  @State private var saving = false
  @State private var failure = ""
  @State private var requestID = UUID()
  @State private var payload: Data?
  @State private var started = false

  private func start() {
    review = false
    editing = false
    item = nil
    failure = ""
    text = initial
    speech.start(draft: $text)
  }

  private func check() {
    text = text.trimmingCharacters(in: .whitespacesAndNewlines)
    item = VoiceStock.parse(text)
    if inventoryOnly && item == nil { item = VoiceStock() }
    editing = inventoryOnly && item?.name.isEmpty == true
    review = true
  }

  var body: some View {
    ScrollView {
      VStack(spacing: 0) {
        Capsule().fill(Color(white: 0.76)).frame(width: 34, height: 4).padding(.top, 10)
        HStack {
          Text(review ? item == nil ? "보낼 내용 확인" : "저장할 내용 확인" : "음성으로 추가")
            .font(.title3.bold())
          Spacer()
          Button {
            speech.cancel()
            dismiss()
          } label: {
            Text("×").font(.system(size: 26)).foregroundStyle(.secondary)
              .frame(width: 44, height: 44).contentShape(Rectangle())
          }.padding(.trailing, -9).accessibilityLabel("음성 입력 닫기").disabled(saving)
        }.padding(.top, 12)
        VStack(spacing: 4) {
          if review { Text("내가 한 말").font(.caption).foregroundStyle(.secondary) }
          if editing && item == nil {
            TextField("내용을 입력하세요", text: $text, axis: .vertical).multilineTextAlignment(.center)
          } else {
            Text(text.isEmpty ? "말씀해 주세요" : "“\(text)”").font(.headline)
              .multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
          }
        }.padding(.horizontal, 13).padding(.vertical, 10)
          .frame(maxWidth: .infinity, minHeight: review ? 70 : 47)
          .background(Color(white: 0.96), in: RoundedRectangle(cornerRadius: 8)).padding(.top, 8)
        if review { confirmation } else { listening }
        if let issue = speech.issue {
          Text(issue).font(.footnote).padding(.top, 8)
          if speech.needsSettings, let url = URL(string: UIApplication.openSettingsURLString) {
            Link("설정 열기", destination: url).padding(8)
          }
        }
      }.padding(.horizontal, 22).padding(.bottom, 8)
    }.scrollBounceBehavior(.basedOnSize).background(.white).tint(.black).buttonStyle(.plain)
      .presentationCornerRadius(30).presentationDragIndicator(.hidden)
      .presentationDetents(
        size.isAccessibilitySize || editing
          ? [.large] : [.height(review ? (failure.isEmpty ? 358 : 430) : 270)]
      )
      .interactiveDismissDisabled(saving)
      .onAppear {
        if !started {
          started = true
          start()
        }
      }
      .onChange(of: speech.phase) { before, after in
        if after == .idle && before != .idle { check() }
      }
      .onChange(of: phase) {
        if phase == .background || (phase == .inactive && speech.phase == .listening) {
          speech.cancel()
        }
      }
      .onReceive(NotificationCenter.default.publisher(for: AVAudioSession.interruptionNotification))
    { _ in speech.cancel() }
      .onDisappear { speech.cancel() }
  }

  private var listening: some View {
    VStack(spacing: 0) {
      HStack(spacing: 4) {
        ForEach([7, 12, 18, 28, 20, 10, 24, 16, 9], id: \.self) { h in
          Capsule().fill(Color.apricot).frame(width: 3, height: CGFloat(h))
        }
      }.padding(.top, 23).accessibilityHidden(true)
      Button {
        speech.stop()
      } label: {
        RoundedRectangle(cornerRadius: 2).fill(.white).frame(width: 11, height: 11)
          .frame(width: 50, height: 50).background(Color.apricot, in: Circle())
          .shadow(color: Color.apricot.opacity(0.6), radius: 5)
      }.padding(.top, 14).accessibilityLabel("녹음 끝내기").disabled(speech.phase != .listening)
      Text(
        speech.phase == .listening
          ? "듣고 있어요 · 다시 누르면 멈춰요" : speech.phase == .finishing ? "문장 정리 중…" : "마이크 준비 중…"
      )
      .font(.footnote.weight(.semibold)).padding(.top, 8)
    }
  }

  @ViewBuilder private var confirmation: some View {
    HStack {
      Text(item == nil ? "토리에게 보내기" : "냉장노트에 추가").foregroundStyle(Color.sky).bold()
      Spacer()
      Button {
        editing.toggle()
      } label: {
        Text(editing ? "수정 완료" : "직접 수정").underline()
      }
      .disabled(saving || payload != nil)
    }.font(.subheadline).frame(minHeight: 48)
    Divider()
    if let row = Binding($item) {
      if editing {
        VStack {
          TextField("재료 이름", text: row.name)
          HStack {
            TextField("수량", text: row.quantity).keyboardType(.decimalPad)
            TextField("단위", text: row.unit)
          }
          Picker("보관 장소", selection: row.location) {
            ForEach(["냉장고", "냉동실", "실온"], id: \.self) { Text($0) }
          }.pickerStyle(.segmented)
        }.textFieldStyle(.roundedBorder).padding(.vertical, 12).disabled(saving || payload != nil)
      } else {
        HStack {
          Text(row.wrappedValue.name)
          Spacer()
          Text("+\(row.wrappedValue.quantity)\(row.wrappedValue.unit)").bold()
        }.frame(minHeight: 46)
      }
      HStack(spacing: 9) {
        Image("VoiceInfo").resizable().frame(width: 13, height: 13)
        Text("저장하면 토리로그와 냉장노트에 반영이 돼요.").font(.caption)
        Spacer(minLength: 0)
      }.padding(.top, 24)
    } else if !text.isEmpty {
      Button("재료로 직접 추가") {
        item = VoiceStock()
        editing = true
      }.padding(.top, 12)
    }
    if !failure.isEmpty { Text(failure).font(.footnote).foregroundStyle(.red).padding(.top, 8) }
    HStack(spacing: 10) {
      Button {
        start()
      } label: {
        Text("다시 말하기").houseAction(primary: false)
      }
      .disabled(saving || payload != nil)
      Button {
        if item != nil {
          Task { await save() }
        } else if let parsed = VoiceStock.parse(text) {
          item = parsed
          editing = false
        } else {
          dismiss()
          send(text)
        }
      } label: {
        Text(saving ? "저장 중…" : item == nil ? "보내기" : payload == nil ? "기록 추가" : "저장 재시도")
          .font(.subheadline.bold()).foregroundStyle(.white).frame(
            maxWidth: .infinity, minHeight: 51
          )
          .background(Color.apricot, in: RoundedRectangle(cornerRadius: 9))
      }.disabled(
        saving || model.busy || model.pending != nil
          || !(item?.valid
            ?? (!text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && text.count <= 400))
      )
    }.padding(.top, 14)
  }

  private func save() async {
    guard !saving, let item, item.valid, model.signedIn else { return }
    saving = true
    defer { saving = false }
    do {
      failure = ""
      if payload == nil {
        payload = try JSONEncoder().encode(VoiceStock.Batch(request_id: requestID, items: [item]))
      }
      guard let payload else { return }
      let ok: Bool = try await model.food("food/batch", payload)
      guard ok, model.signedIn else { throw APIError.invalid }
      let summary = "\(item.name) +\(item.quantity)\(item.unit)"
      model.recordChange(requestID, title: text.isEmpty ? summary : text, summary: summary)
      saved()
      dismiss()
    } catch APIError.http(422) {
      payload = nil
      failure = "재료 이름과 수량, 단위를 확인해 주세요."
      editing = true
    } catch {
      failure = "저장 결과를 확인하지 못했어요. 같은 요청으로 다시 시도해 주세요."
    }
  }
}
