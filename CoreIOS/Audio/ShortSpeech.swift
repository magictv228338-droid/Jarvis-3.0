import AVFoundation
import Speech
import UIKit

enum VoiceIssue: Error { case permission, unavailable, audio }
enum AudioAccess {
  static func microphone() async throws {
    try Task.checkCancellation()
    guard await AVAudioApplication.requestRecordPermission() else { throw VoiceIssue.permission }
    try Task.checkCancellation()
  }
  @MainActor static func requireActive() async throws {
    // Permission prompts can leave the scene briefly inactive.
    for _ in 0..<20 {
      try Task.checkCancellation()
      switch UIApplication.shared.applicationState {
      case .active: return
      case .inactive: try await Task.sleep(for: .milliseconds(50))
      default: throw VoiceIssue.audio
      }
    }
    throw VoiceIssue.audio
  }
  static func amplitude(_ b: AVAudioPCMBuffer) -> Double {
    guard let p = b.floatChannelData?[0], b.frameLength > 0 else { return 0 }
    var sum: Float = 0
    for i in 0..<Int(b.frameLength) { sum += p[i] * p[i] }
    return min(1, 8 * Double(sqrt(sum / Float(b.frameLength))))
  }
  // Build the tap outside MainActor. AVAudioEngine invokes it on an audio thread.
  // The buffer stays there. Only the computed level crosses to the UI.
  static func inputTap(
    _ request: SFSpeechAudioBufferRecognitionRequest,
    onLevel: @escaping @MainActor @Sendable (Double) -> Void
  ) -> AVAudioNodeTapBlock {
    { buffer, _ in
      request.append(buffer)
      let level = amplitude(buffer)
      Task { @MainActor in onLevel(level) }
    }
  }
  static func release() {
    try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
  }
}

@MainActor final class ShortSpeech: NSObject, AVSpeechSynthesizerDelegate {
  private lazy var synth = AVSpeechSynthesizer()
  private var active = false
  private var engine: AVAudioEngine?
  private var task: SFSpeechRecognitionTask?
  private var silence: Task<Void, Never>?
  private var timeout: Task<Void, Never>?
  private var recognizer: SFSpeechRecognizer?
  private var token = UUID()
  private var starting = false
  private var onDone: (() -> Void)?
  private var utterance: AVSpeechUtterance?
  private var dialogue = false
  private var watching = false
  private var privateRouteRequired = false
  private static let headsetOptions: AVAudioSession.CategoryOptions = [
    .allowBluetoothHFP, .allowBluetoothA2DP,
  ]
  var outputChanged: ((VoiceOutput) -> Void)?
  var onInactive: (() -> Void)?
  var watchingChanged: ((Bool) -> Void)?

  override init() {
    super.init()
    NotificationCenter.default.addObserver(
      self, selector: #selector(leavingForeground(_:)),
      name: UIApplication.willResignActiveNotification, object: nil)
  }

  @objc private func leavingForeground(_ notification: Notification) {
    // Initial permission prompts can make the app inactive before capture starts.
    if active || engine != nil || utterance != nil || task != nil {
      stop()
      onInactive?()
    }
  }

  func prepareDialogue(_ enabled: Bool) {
    if !enabled { stopWatching() }
    dialogue = enabled
  }

  // Notify before touching input or playback. The controller may synchronously
  // stop this session if the selected output has changed.
  private func checkActivatedRoute(_ id: UUID) throws {
    let output = VoiceRoute.current()
    outputChanged?(output)
    guard token == id, active else { throw CancellationError() }
    try Task.checkCancellation()
    if privateRouteRequired && !output.headphoneRoute { throw VoiceIssue.audio }
    if output.headphoneRoute { privateRouteRequired = true }
  }

  private func russianRecognizer() throws -> SFSpeechRecognizer {
    guard let r = SFSpeechRecognizer(locale: Locale(identifier: "ru-RU")), r.isAvailable,
      r.supportsOnDeviceRecognition
    else { throw VoiceIssue.unavailable }
    return r
  }

  // Capture is shared by the two mutually exclusive speech modes. The interruption
  // detector has no callback capable of forwarding a transcript as a command.
  private func beginInput(
    using r: SFSpeechRecognizer, watchingForCue: Bool,
    onLevel: @escaping (Double) -> Void,
    result: @escaping (String?, Bool, Bool, SFSpeechAudioBufferRecognitionRequest) -> Void
  ) throws {
    try Task.checkCancellation()
    guard engine == nil, task == nil, UIApplication.shared.applicationState == .active else {
      throw VoiceIssue.audio
    }
    let request = SFSpeechAudioBufferRecognitionRequest()
    request.requiresOnDeviceRecognition = true
    request.shouldReportPartialResults = true
    if watchingForCue { request.taskHint = .confirmation }
    let e = AVAudioEngine()
    let input = e.inputNode
    if watchingForCue {
      // Fail closed on a route that cannot run the iOS echo canceller.
      try input.setVoiceProcessingEnabled(true)
      guard input.isVoiceProcessingEnabled else { throw VoiceIssue.audio }
    }
    let format = input.outputFormat(forBus: 0)
    guard format.sampleRate > 0, format.channelCount > 0 else { throw VoiceIssue.audio }
    let id = token
    let tap = AudioAccess.inputTap(request) { [weak self] level in
      if let self, self.token == id, self.engine != nil { onLevel(level) }
    }
    input.installTap(onBus: 0, bufferSize: 1024, format: format, block: tap)
    engine = e
    recognizer = r
    let receive: @MainActor @Sendable (String?, Bool, Bool) -> Void = {
      [weak self] text, final, failed in
      guard let self, self.token == id else { return }
      guard UIApplication.shared.applicationState == .active else {
        self.stop()
        self.onInactive?()
        return
      }
      result(text, final, failed, request)
    }
    task = r.recognitionTask(with: request) { @Sendable response, error in
      let text = response?.bestTranscription.formattedString
      let final = response?.isFinal == true
      let failed = error != nil
      Task { @MainActor in receive(text, final, failed) }
    }
    e.prepare()
    do {
      try Task.checkCancellation()
      try e.start()
    } catch {
      resetRecognition()
      throw error
    }
  }

  func start(
    onLevel: @escaping (Double) -> Void, onText: @escaping (String, Bool) -> Void,
    onFinishing: @escaping () -> Void, onError: @escaping () -> Void
  ) async throws {
    try Task.checkCancellation()
    guard !starting, engine == nil, task == nil, utterance == nil else { throw VoiceIssue.audio }
    let id = token
    starting = true
    defer { if token == id { starting = false } }
    try await AudioAccess.microphone()
    guard token == id else { throw CancellationError() }
    let access = await withCheckedContinuation { c in
      SFSpeechRecognizer.requestAuthorization { @Sendable status in c.resume(returning: status) }
    }
    try Task.checkCancellation()
    guard access == .authorized else { throw VoiceIssue.permission }
    try await AudioAccess.requireActive()
    guard token == id else { throw CancellationError() }
    let r = try russianRecognizer()
    let session = AVAudioSession.sharedInstance()
    try Task.checkCancellation()
    privateRouteRequired = VoiceRoute.current().headphoneRoute
    // .record disables A2DP. Keep both Bluetooth profiles eligible while listening.
    try session.setCategory(.playAndRecord, mode: .measurement, options: Self.headsetOptions)
    try session.setActive(true)
    active = true
    do {
      try checkActivatedRoute(id)
      try beginInput(using: r, watchingForCue: false, onLevel: onLevel) {
        [weak self] text, final, failed, request in
        guard let self else { return }
        if let text {
          if final {
            self.stop()
          } else if !text.isEmpty && self.engine != nil {
            self.silence?.cancel()
            self.silence = Task { @MainActor [weak self] in
              try? await Task.sleep(for: .milliseconds(1150))
              guard !Task.isCancelled, let self, self.token == id, self.engine != nil else {
                return
              }
              self.closeInput()
              request.endAudio()
              self.releaseIfNeeded()
              onFinishing()
            }
          }
          onText(text, final)
        }
        if (!final && failed) || (final && text == nil) {
          self.stop()
          onError()
        }
      }
    } catch {
      resetRecognition()
      releaseIfNeeded()
      throw error
    }
    timeout = Task { @MainActor [weak self] in
      try? await Task.sleep(for: .seconds(25))
      guard let self, self.token == id, !Task.isCancelled else { return }
      self.stop()
      onError()
    }
  }

  func say(_ text: String, voice: String, completion: @escaping () -> Void) -> Bool {
    guard !Task.isCancelled, !starting, !text.isEmpty, utterance == nil, engine == nil, task == nil,
      UIApplication.shared.applicationState == .active
    else { return false }
    let selected = voice.isEmpty ? nil : AVSpeechSynthesisVoice(identifier: voice)
    guard
      let chosen = selected.flatMap({ $0.language.hasPrefix("ru") ? $0 : nil })
        ?? AVSpeechSynthesisVoice(language: "ru-RU")
    else { return false }
    let session = AVAudioSession.sharedInstance()
    let id = token
    let before = VoiceRoute.current()
    if before.headphoneRoute { privateRouteRequired = true }
    do {
      let handsFree = session.currentRoute.outputs.contains { $0.portType == .bluetoothHFP }
      if (dialogue || handsFree) && AVAudioApplication.shared.recordPermission == .granted {
        // Do not install a persistent speaker override. Voice chat restricts
        // available routes, so let iOS negotiate the accessory first.
        try session.setCategory(.playAndRecord, mode: .default, options: Self.headsetOptions)
      } else {
        try session.setCategory(.playback, mode: .spokenAudio)
      }
      try session.setActive(true)
      active = true
      try checkActivatedRoute(id)
      guard !session.currentRoute.outputs.isEmpty else { throw VoiceIssue.audio }
    } catch {
      releaseIfNeeded()
      return false
    }
    let u = AVSpeechUtterance(string: text)
    u.voice = chosen
    utterance = u
    onDone = completion
    synth.delegate = self
    synth.usesApplicationAudioSession = true
    synth.speak(u)
    return true
  }

  // No permission dialogs during playback. If unavailable, the UI interrupt
  // button remains usable and speech continues normally.
  func watchForInterruption(
    onLevel: @escaping (Double) -> Void, onInterrupt: @escaping () -> Void
  ) async throws {
    try Task.checkCancellation()
    guard dialogue, active, let playing = utterance,
      UIApplication.shared.applicationState == .active
    else { throw VoiceIssue.audio }
    guard !watching else { return }
    guard AVAudioApplication.shared.recordPermission == .granted,
      SFSpeechRecognizer.authorizationStatus() == .authorized
    else { throw VoiceIssue.permission }
    // A2DP is output only. Enabling voice processing can force a different
    // route. Keep playback private and leave the manual interrupt available.
    if AVAudioSession.sharedInstance().currentRoute.outputs.contains(where: {
      $0.portType == .bluetoothA2DP
    }) {
      throw VoiceIssue.unavailable
    }
    let r = try russianRecognizer()
    let cue = PlaybackCue(saying: playing.speechString)
    try beginInput(using: r, watchingForCue: true, onLevel: onLevel) {
      [weak self] text, final, failed, _ in
      guard let self, self.watching, self.utterance === playing else { return }
      if failed {
        self.stopWatching()
        return
      }
      if let text, cue.accepts(text) {
        self.stop()
        onInterrupt()
        return
      }
      if final { self.stopWatching() }
    }
    watching = true
    watchingChanged?(true)
  }

  func stopWatching() {
    guard watching else { return }
    watching = false
    resetRecognition()
    watchingChanged?(false)
  }

  nonisolated func speechSynthesizer(
    _ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance
  ) {
    finishPlayback(utterance)
  }

  nonisolated func speechSynthesizer(
    _ synthesizer: AVSpeechSynthesizer, didCancel utterance: AVSpeechUtterance
  ) {
    finishPlayback(utterance)
  }

  private nonisolated func finishPlayback(_ completed: AVSpeechUtterance) {
    Task { @MainActor [weak self] in
      guard let self, self.utterance === completed else { return }
      let done = self.onDone
      self.utterance = nil
      self.onDone = nil
      self.stopWatching()
      self.releaseIfNeeded()
      done?()
    }
  }

  private func releaseIfNeeded() {
    guard active else { return }
    active = false
    AudioAccess.release()
  }
  private func closeInput() {
    engine?.stop()
    engine?.inputNode.removeTap(onBus: 0)
    engine = nil
  }
  private func resetRecognition() {
    token = UUID()
    starting = false
    timeout?.cancel()
    timeout = nil
    silence?.cancel()
    silence = nil
    closeInput()
    task?.cancel()
    task = nil
    recognizer = nil
  }
  func stop() {
    if watching { stopWatching() } else { resetRecognition() }
    onDone = nil
    if utterance != nil { synth.stopSpeaking(at: .immediate) }
    utterance = nil
    releaseIfNeeded()
  }
}
