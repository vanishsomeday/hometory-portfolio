import AVFoundation
import Speech
import SwiftUI

@MainActor
final class ChatSpeech: ObservableObject {
  enum Phase { case idle, preparing, listening, finishing }
  @Published private(set) var phase: Phase = .idle
  @Published private(set) var issue: String?
  @Published private(set) var needsSettings = false

  private let recognizer = SFSpeechRecognizer(locale: Locale(identifier: "ko-KR"))
  private let audio = AVAudioSession.sharedInstance()
  private var engine: AVAudioEngine?
  private var request: SFSpeechAudioBufferRecognitionRequest?
  private var task: SFSpeechRecognitionTask?
  private var generation = UUID()

  func start(draft: Binding<String>) {
    guard phase == .idle else { return }
    issue = nil
    needsSettings = false
    phase = .preparing
    let id = UUID()
    generation = id
    Task {
      let microphone = await AVAudioApplication.requestRecordPermission()
      guard id == generation else { return }
      guard microphone else {
        deny("마이크")
        return
      }
      let permission = await withCheckedContinuation { continuation in
        SFSpeechRecognizer.requestAuthorization { continuation.resume(returning: $0) }
      }
      guard id == generation else { return }
      guard permission == .authorized else {
        deny("음성 인식")
        return
      }
      // Permission callbacks can arrive while the system alert is still dismissing.
      for _ in 0..<30 {
        guard id == generation else { return }
        if UIApplication.shared.applicationState != .inactive { break }
        try? await Task.sleep(for: .milliseconds(100))
      }
      guard id == generation else { return }
      guard UIApplication.shared.applicationState == .active else {
        cancel()
        return
      }
      guard let recognizer, recognizer.isAvailable else {
        cancel()
        issue = "한국어 음성 인식을 사용할 수 없어요. 잠시 후 다시 시도해 주세요."
        return
      }
      do {
        try begin(recognizer, id: id, draft: draft)
      } catch {
        cancel()
        issue = "마이크를 시작할 수 없어요. 통화나 다른 녹음을 종료한 뒤 다시 시도해 주세요."
      }
    }
  }

  private func deny(_ name: String) {
    cancel()
    issue = "\(name) 권한이 필요해요."
    needsSettings = true
  }

  private func begin(_ recognizer: SFSpeechRecognizer, id: UUID, draft: Binding<String>) throws {
    try audio.setCategory(.record, mode: .measurement)
    try audio.setActive(true)
    let engine = AVAudioEngine()
    self.engine = engine
    let input = engine.inputNode
    let format = input.outputFormat(forBus: 0)
    guard format.sampleRate > 0, format.channelCount > 0 else {
      throw CocoaError(.featureUnsupported)
    }
    let request = SFSpeechAudioBufferRecognitionRequest()
    request.shouldReportPartialResults = true
    request.requiresOnDeviceRecognition = recognizer.supportsOnDeviceRecognition
    input.installTap(onBus: 0, bufferSize: 1024, format: format) { buffer, _ in
      request.append(buffer)
    }
    self.request = request
    try engine.start()
    phase = .listening
    let original = draft.wrappedValue
    task = recognizer.recognitionTask(with: request) { [weak self] result, error in
      let words = result?.bestTranscription.formattedString
      let final = result?.isFinal == true
      let failed = error != nil
      Task { @MainActor in
        guard let self, self.generation == id else { return }
        if let words, !words.isEmpty {
          draft.wrappedValue = Self.combine(original, words)
        }
        if final || failed {
          let interrupted = failed && self.phase == .listening
          self.cancel()
          if interrupted { self.issue = "음성 인식이 중단됐어요. 다시 말해 주세요." }
        }
      }
    }
  }

  static func combine(_ original: String, _ words: String) -> String {
    let space = original.last?.isWhitespace == false && !words.isEmpty ? " " : ""
    return original + space + words
  }

  private func releaseMicrophone() {
    guard let engine else { return }
    engine.stop()
    if request != nil { engine.inputNode.removeTap(onBus: 0) }
    self.engine = nil
    request?.endAudio()
    request = nil
    try? audio.setActive(false, options: .notifyOthersOnDeactivation)
  }

  func stop() {
    guard phase == .listening else {
      cancel()
      return
    }
    phase = .finishing
    releaseMicrophone()
    let id = generation
    Task {
      try? await Task.sleep(for: .seconds(2))
      if id == generation { cancel() }
    }
  }

  func cancel() {
    generation = UUID()
    releaseMicrophone()
    task?.cancel()
    task = nil
    phase = .idle
  }
}
