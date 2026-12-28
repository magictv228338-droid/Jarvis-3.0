import AVFoundation

@MainActor enum VoiceRoute {
  static func current() -> VoiceOutput {
    classify(AVAudioSession.sharedInstance().currentRoute)
  }

  // Inspect the selected route only. Paired device names and identifiers aren't needed.
  static func classify(_ route: AVAudioSessionRouteDescription) -> VoiceOutput {
    let outputs = route.outputs.map(\.portType)
    if outputs.isEmpty {
      // Some input transitions briefly report just a microphone.
      let inputs = route.inputs.map(\.portType)
      if inputs.contains(.headsetMic) { return .headphones }
      if inputs.contains(.bluetoothHFP) { return .bluetooth }
      return .unknown
    }
    // Never treat a mixed route with a public output as headphones.
    if outputs.contains(.builtInSpeaker) || outputs.contains(.builtInReceiver) { return .speaker }
    if outputs.allSatisfy({ $0 == .headphones }) { return .headphones }
    if outputs.allSatisfy({ $0 == .bluetoothHFP || $0 == .bluetoothA2DP || $0 == .bluetoothLE }) {
      return .bluetooth
    }
    if outputs.allSatisfy({ $0 == .usbAudio }) { return .usb }
    return .external
  }
}
