import XCTest

@testable import JarvisCore

final class SpeechPerformanceTests: XCTestCase {
  func testNoLevelWorkWhenHiddenOrAfterStop() {
    let gate = SpeechLevelGate()
    for i in 0..<1000 {
      XCTAssertFalse(gate.reserve(at: UInt64(i) * 100_000_000))
    }
    gate.setRate(12)
    XCTAssertTrue(gate.reserve(at: 0))
    gate.setRate(0)
    XCTAssertFalse(gate.finish())
    XCTAssertFalse(gate.reserve(at: 1_000_000_000))
  }

  func testOnlyOnePendingMainQueueUpdate() {
    let gate = SpeechLevelGate()
    gate.setRate(30)
    XCTAssertTrue(gate.reserve(at: 0))
    for i in 1...1000 {
      XCTAssertFalse(gate.reserve(at: UInt64(i) * 100_000_000))
    }
    XCTAssertTrue(gate.finish())
    XCTAssertFalse(gate.finish())
    XCTAssertTrue(gate.reserve(at: 100_000_000_001))
  }

  func testMeterFrequencyOnSimulatedAudioBuffers() {
    for rate in [-1, 0, 6, 12, 24, 30, Int.max] {
      let gate = SpeechLevelGate()
      gate.setRate(rate)
      var count = 0
      for i in 0..<2813 {
        if gate.reserve(at: UInt64(i) * 1_000_000_000 * 1024 / 48_000) {
          count += 1
          XCTAssertTrue(gate.finish())
        }
      }
      XCTAssertLessThanOrEqual(count, min(15, max(0, rate)) * 60)
      if rate > 0 { XCTAssertGreaterThan(count, 0) }
    }
  }

  func testMeterLifetimeAcrossRepeatedStops() {
    for _ in 0..<100 {
      weak var observed: SpeechLevelGate?
      do {
        let gate = SpeechLevelGate()
        observed = gate
        gate.setRate(12)
        XCTAssertTrue(gate.reserve(at: 0))
        gate.setRate(0)
        XCTAssertFalse(gate.finish())
      }
      XCTAssertNil(observed)
    }
  }

  // The control run reproduces 3.0's RMS loop. Results are descriptive, never
  // a timing threshold on a shared runner. AVFoundation isn't measured here.
  func testMeterWorkComparison() {
    let frames = 1024
    let samples = (0...frames).map { sin(Float($0) * 0.1) / 8 }
    @inline(never) func rms(_ p: UnsafePointer<Float>) -> Double {
      var sum: Float = 0
      for i in 0..<frames { sum += p[i] * p[i] }
      return min(1, 8 * Double(sqrt(sum / Float(frames))))
    }
    let trials = ProcessInfo.processInfo.environment["JARVIS_AUDIO_BENCH"] == "1" ? 51 : 1
    for rate in [-1, 0, 12, 30] {
      var timings: [UInt64] = []
      var checksum = 0.0
      let gate = rate < 0 ? nil : SpeechLevelGate()
      samples.withUnsafeBufferPointer { ptr in
        for trial in 0..<trials {
          gate?.setRate(rate)
          var count = 0
          let start = DispatchTime.now().uptimeNanoseconds
          for i in 0..<2813 {
            let time = UInt64(trial) * 61_000_000_000 + UInt64(i) * 1_000_000_000 * UInt64(frames) / 48_000
            if let gate, !gate.reserve(at: time) { continue }
            checksum += rms(ptr.baseAddress! + i % 2)
            count += 1
            _ = gate?.finish()
          }
          timings.append(DispatchTime.now().uptimeNanoseconds - start)
          XCTAssertEqual(count, rate == -1 ? 2813 : (rate == 0 ? 0 : 704))
        }
      }
      XCTAssertEqual(checksum > 0, rate != 0)
      if trials > 1 {
        print("Meter FPS (−1 = baseline)", rate, "median μs", Double(timings.sorted()[25]) / 1000)
      }
    }
  }
}
