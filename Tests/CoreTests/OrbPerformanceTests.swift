import XCTest

@testable import JarvisCore

final class OrbPerformanceTests: XCTestCase {
  private struct Probe: OrbPainter {
    var paths = 0, points = 0, strokes = 0
    var fits = true
    var fingerprint = 0.0

    mutating func begin(_ path: [CGPoint]) {
      paths += 1
      points += path.count
      for p in path {
        fits = fits && (0...1).contains(p.x) && (0...1).contains(p.y)
        fingerprint += p.x * p.x + p.y * p.y
      }
    }
    mutating func stroke(_ width: Double, _ rgb: Int, _ opacity: Double) {
      strokes += 1
      fits = fits && width > 0 && (0...1).contains(opacity)
    }
  }

  func testHiddenBackgroundAndVoiceOnlyHaveNoWork() {
    OrbGeometry.clearCache()
    var probe = Probe()
    for _ in 0..<100 {
      for (visible, active) in [(false, true), (true, false), (false, false)] {
        let schedule = OrbSchedule.resolve(
          visible: visible && VoiceDisplayMode.circle.usesCircle(on: .speaker), active: active,
          reduceMotion: false, state: .listening, quiet: false, fps: 24)
        XCTAssertEqual(schedule, .hidden)
        OrbGeometry.render(
          schedule: schedule, detail: .full, state: .listening, level: 1, time: 50, into: &probe)
      }
    }
    for output in VoiceOutput.allCases {
      let schedule = OrbSchedule.resolve(
        visible: VoiceDisplayMode.voiceOnly.usesCircle(on: output), active: true,
        reduceMotion: true, state: .listening, quiet: false, fps: 30)
      XCTAssertEqual(schedule, .hidden)
      OrbGeometry.render(
        schedule: schedule, detail: .full, state: .listening, level: 1, time: 50, into: &probe)
    }
    XCTAssertEqual(probe.paths, 0)
    XCTAssertEqual(probe.points, 0)
    XCTAssertEqual(probe.strokes, 0)
    XCTAssertEqual(OrbGeometry.cacheBytes, 0)
  }

  func testSilenceMotionAndResume() {
    func plan(_ fps: Int, state: OrbState = .listening, quiet: Bool = false,
              active: Bool = true, reduced: Bool = false) -> OrbSchedule {
      OrbSchedule.resolve(
        visible: true, active: active, reduceMotion: reduced, state: state, quiet: quiet, fps: fps)
    }
    for fps in [12, 24, 30] {
      XCTAssertEqual(plan(fps, active: false), .hidden)
      XCTAssertEqual(plan(fps), .moving(fps))
      XCTAssertEqual(plan(fps, quiet: true), .moving(6))
      XCTAssertEqual(plan(fps, state: .speaking, quiet: true), .moving(fps))
      XCTAssertEqual(plan(fps, state: .thinking, reduced: true), .still)
      XCTAssertEqual(plan(fps, state: .paused), .still)
    }
    XCTAssertEqual(plan(0), .still)
    for state in OrbState.allCases {
      var a = Probe(), b = Probe()
      OrbGeometry.render(
        schedule: .still, detail: .full, state: state, level: 0, time: 0, into: &a)
      OrbGeometry.render(
        schedule: .still, detail: .full, state: state, level: 1, time: 10, into: &b)
      XCTAssertEqual(a.fingerprint, b.fingerprint)
    }
  }

  func testBoundedCacheAndQuality() {
    var previous = 0
    for detail in OrbDetail.allCases {
      let dial = OrbGeometry.dial(detail)
      XCTAssertEqual(dial.major.count, 24)
      XCTAssertEqual(dial.minor.count, detail == .minimal ? 24 : 168)
      var current = 0
      let warmSize = OrbGeometry.cacheBytes
      XCTAssertGreaterThan(warmSize, 0)
      for i in 0..<80 {
        var probe = Probe()
        OrbGeometry.render(
          schedule: .moving(30), detail: detail, state: OrbState.allCases[i % 4],
          level: Double(i) / 80, time: Double(i) / 24, into: &probe)
        XCTAssertTrue(probe.fits)
        XCTAssertEqual(probe.paths, detail == .full ? 48 : detail == .standard ? 32 : 24)
        XCTAssertGreaterThan(probe.points, previous)
        XCTAssertEqual(OrbGeometry.cacheBytes, warmSize)
        XCTAssertLessThan(OrbGeometry.cacheBytes, 64 * 1024)
        current = probe.points
      }
      previous = current
    }
    OrbGeometry.clearCache()
    XCTAssertEqual(OrbGeometry.cacheBytes, 0)
  }

  func testMemoryWarningDuringRenderingEvictsBuffers() {
    struct PurgingPainter: OrbPainter {
      mutating func begin(_ points: [CGPoint]) { OrbGeometry.clearCache() }
      mutating func stroke(_ width: Double, _ rgb: Int, _ opacity: Double) {}
    }
    var painter = PurgingPainter()
    OrbGeometry.render(
      schedule: .moving(30), detail: .full, state: .thinking, level: 0, time: 0, into: &painter)
    XCTAssertEqual(OrbGeometry.cacheBytes, 0)
  }
}
