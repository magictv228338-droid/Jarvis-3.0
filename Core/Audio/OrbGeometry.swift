import Foundation

enum OrbState: CaseIterable, Sendable {
  case listening, thinking, speaking, paused

  var tint: Int {
    switch self {
    case .listening: 0x49ECFF
    case .thinking: 0xA1BCFF
    case .speaking: 0x56FFE0
    case .paused: 0x89B4CC
    }
  }
}

enum OrbDetail: Sendable, CaseIterable {
  case minimal, standard, full

  fileprivate var samples: Int {
    switch self {
    case .minimal: 64
    case .standard: 112
    case .full: 160
    }
  }
  fileprivate var stride: Int {
    switch self {
    case .minimal: 4
    case .standard: 2
    case .full: 1
    }
  }
  fileprivate var halo: Int {
    switch self {
    case .minimal: 3
    case .standard: 6
    case .full: 12
    }
  }
}

// A hidden view never needs a frame, including a frozen frame.
enum OrbSchedule: Equatable, Sendable {
  case hidden, still, moving(Int)

  static func resolve(
    visible: Bool, active: Bool, reduceMotion: Bool, state: OrbState, quiet: Bool, fps: Int
  ) -> Self {
    guard visible, active else { return .hidden }
    guard fps > 0, !reduceMotion, state != .paused else { return .still }
    return .moving(min(fps, state == .listening && quiet ? 6 : 30))
  }
}

struct OrbStroke: Sendable {
  let points: [CGPoint]
  let width: Double
  let rgb: Int
  let opacity: Double
}

// SwiftUI creates one Path per unique point sequence, then reuses it for the halo.
// The renderer must consume points synchronously; it never owns the scratch buffer.
protocol OrbPainter {
  mutating func begin(_ points: [CGPoint])
  mutating func stroke(_ width: Double, _ rgb: Int, _ opacity: Double)
}

private struct OrbRecording: OrbPainter {
  var strokes = [OrbStroke]()
  var path = [CGPoint]()
  mutating func begin(_ points: [CGPoint]) { path = points }
  mutating func stroke(_ width: Double, _ rgb: Int, _ opacity: Double) {
    strokes.append(OrbStroke(points: path, width: width, rgb: rgb, opacity: opacity))
  }
}

private let tau = Double.pi * 2

// cos(a+b), sin(a+b) from one fixed direction and one rotation per frame.
private struct Direction {
  let x, y: Double
  init(_ angle: Double) { x = cos(angle); y = sin(angle) }

  func cosine(_ rotation: Self) -> Double { x * rotation.x - y * rotation.y }
  func sine(_ rotation: Self) -> Double { y * rotation.x + x * rotation.y }
  func point(_ r: Double) -> CGPoint { CGPoint(x: 0.5 + x * r, y: 0.5 + y * r) }
}

private struct Sample {
  let radial, third, fifth, second, seventh: Direction
  init(_ angle: Double) {
    radial = Direction(angle)
    third = Direction(3 * angle)
    fifth = Direction(5 * angle)
    second = Direction(2 * angle)
    seventh = Direction(7 * angle)
  }
}

private struct Harmonics {
  let a, b, c, d: Double
}

private struct Strand {
  let index: Int
  let weights: Harmonics
  let spread: Double
  init(_ i: Int) {
    index = i
    let v = Double(i) / 32
    let p = cos(tau * v), q = sin(tau * v)
    weights = Harmonics(a: 0.68 * p + 0.25, b: 0.52 * q - 0.1, c: 0.46 * q + 0.2, d: 0.14 * p)
    spread = (2 * v - 1) * 0.55
  }
}

// The dial never moves. Tint changes only at a session state transition.
struct OrbDial {
  let rim: [CGPoint]
  let major: [CGPoint]
  let minor: [CGPoint]

  fileprivate init(_ detail: OrbDetail) {
    let count = detail == .full ? 180 : detail.samples
    rim = (0...count).map { Direction(tau * Double($0) / Double(count)).point(0.43) }
    var large = [CGPoint](), small = [CGPoint]()
    for i in stride(from: 0, to: 96, by: detail == .minimal ? 4 : 1) {
      let d = Direction(Double(i) * tau / 96)
      if i.isMultiple(of: 8) {
        large.append(d.point(0.442))
        large.append(d.point(0.462))
      } else {
        small.append(d.point(0.442))
        small.append(d.point(0.45))
      }
    }
    major = large
    minor = small
  }
}

private struct OrbBuffers {
  let detail: OrbDetail
  let dial: OrbDial
  let orbit: [Direction]
  let samples: [Sample]
  let strands: [Strand]
  let outer, highlight, inner: [Direction]
  var waves = [Harmonics]()
  var points = [CGPoint]()

  init(_ quality: OrbDetail) {
    detail = quality
    dial = OrbDial(quality)
    let n = quality.samples
    let count = quality == .full ? 180 : n
    orbit = (0...count).map { Direction(tau * Double($0) / Double(count)) }
    samples = (0...n).map { Sample(tau * Double($0) / Double(n)) }
    strands = stride(from: 0, through: 32, by: quality.stride).map(Strand.init)
    func arc(_ extent: Double) -> [Direction] {
      let steps = max(6, Int(Double(count) * extent))
      return (0...steps).map { Direction(tau * extent * Double($0) / Double(steps)) }
    }
    outer = arc(0.185)
    highlight = arc(0.036)
    inner = arc(0.205)
    waves.reserveCapacity(n + 1)
    points.reserveCapacity(count + 1)
  }

  var cacheBytes: Int {
    func bytes<T>(_ values: [T]) -> Int { values.capacity * MemoryLayout<T>.stride }
    let staticBytes = bytes(dial.rim) + bytes(dial.major) + bytes(dial.minor) + bytes(orbit)
    let arcBytes = bytes(outer) + bytes(highlight) + bytes(inner)
    return staticBytes + arcBytes + bytes(samples) + bytes(strands) + bytes(waves) + bytes(points)
  }

  mutating func arc(_ base: [Direction], _ rotation: Direction, _ radius: Double) {
    points.removeAll(keepingCapacity: true)
    for u in base {
      points.append(CGPoint(x: 0.5 + radius * u.cosine(rotation), y: 0.5 + radius * u.sine(rotation)))
    }
  }

  mutating func draw<P: OrbPainter>(
    _ state: OrbState, _ level: Double, _ time: Double, _ paint: inout P
  ) {
    let t = state == .paused || !time.isFinite ? 0 : time.truncatingRemainder(dividingBy: 4000)
    let energy: Double
    switch state {
    case .listening: energy = level.isFinite ? sqrt(min(1, max(0, level))) : 0
    case .thinking: energy = 0.12 + 0.08 * sin(4 * t)
    case .speaking: energy = 0.48 + 0.21 * sin(7 * t) + 0.12 * cos(13 * t)
    case .paused: energy = 0
    }
    let tint = state.tint
    let phase = state == .thinking ? 1.65 * t : t
    let radius = 0.321 + 0.023 * energy
    let drift = (0.023 + 0.019 * energy) * (state == .paused ? 0.45 : 1)

    points.removeAll(keepingCapacity: true)
    for u in orbit { points.append(u.point(radius)) }
    paint.begin(points)
    for i in 1...detail.halo {
      let f = Double(i) / Double(detail.halo)
      paint.stroke(0.294 * f, 0x087AFF, 0.055 * (1 - 0.60 * f) * 12 / Double(detail.halo))
    }
    for i in 0..<3 {
      let angle = tau * (Double(i) / 3 + phase * 0.041)
      let forward = Direction(angle)
      arc(outer, forward, 0.43)
      paint.begin(points)
      paint.stroke(0.0026, tint, 0.55)
      arc(highlight, forward, 0.43)
      paint.begin(points)
      paint.stroke(0.0044, 0xCEFCFF, 0.96)
      arc(inner, Direction(-angle), 0.221)
      paint.begin(points)
      paint.stroke(0.0019, tint, 0.62)
    }

    let a = Direction(phase * 1.72), b = Direction(-phase * 1.38)
    let c = Direction(phase * 0.83), d = Direction(-phase * 2.15)
    waves.removeAll(keepingCapacity: true)
    for u in samples {
      waves.append(Harmonics(a: u.third.sine(a), b: u.fifth.sine(b),
                             c: u.second.cosine(c), d: u.seventh.cosine(d)))
    }
    for strand in strands {
      points.removeAll(keepingCapacity: true)
      let w = strand.weights
      for j in samples.indices {
        let v = waves[j]
        let weave = v.a * w.a + v.b * w.b
        let shape = v.c * w.c + v.d * w.d
        let r = radius + drift * (weave + shape + strand.spread)
        points.append(samples[j].radial.point(r))
      }
      paint.begin(points)
      let i = strand.index
      let color = i < 10 ? 0x287FFF : i < 24 ? tint : 0x61FFED
      if i.isMultiple(of: 8) {
        if detail == .full { paint.stroke(0.038, color, 0.044) }
        if detail != .minimal { paint.stroke(0.018, color, 0.10) }
        paint.stroke(0.007, color, detail == .minimal ? 0.32 : 0.25)
        paint.stroke(0.0027, 0xF0FFFF, 0.94)
      } else {
        paint.stroke(0.00185, color, 0.33 + 0.21 * energy)
      }
    }
    for k in -2...2 {
      let i = Double(k)
      let height: Double
      switch state {
      case .paused: height = 0.0002
      case .thinking: height = 0.002 + 0.023 * max(0, sin(phase * 3.4 - i))
      case .listening, .speaking:
        let envelope = 0.5 + 0.5 * cos(phase * 8 - i * 1.8)
        height = (1 - abs(i) * 0.27) * (0.02 + energy * (0.038 + 0.056 * envelope))
      }
      let x = 0.5 + i * 0.038
      points.removeAll(keepingCapacity: true)
      points.append(CGPoint(x: x, y: 0.5 - height))
      points.append(CGPoint(x: x, y: 0.5 + height))
      paint.begin(points)
      if detail == .full { paint.stroke(0.046, tint, 0.044) }
      if detail != .minimal { paint.stroke(0.029, tint, 0.13) }
      paint.stroke(0.019, k == 0 ? 0xE2FFFF : tint, 0.99)
    }
  }
}

// One bounded working set. Canvas may render outside the main actor.
// The lock protects only checkout/return, never drawing or SwiftUI calls.
private final class OrbCache: @unchecked Sendable {
  private let lock = NSLock()
  private var buffers: OrbBuffers?
  private var generation = 0

  func use<T>(_ detail: OrbDetail, _ body: (inout OrbBuffers) -> T) -> T {
    lock.lock()
    let epoch = generation
    var item = buffers
    buffers = nil
    lock.unlock()
    if item?.detail != detail { item = OrbBuffers(detail) }
    let result = body(&item!)
    lock.withLock {
      if generation == epoch { buffers = item }
    }
    return result
  }
  func clear() {
    lock.withLock {
      generation &+= 1
      buffers = nil
    }
  }
  var bytes: Int { lock.withLock { buffers?.cacheBytes ?? 0 } }
}

enum OrbGeometry {
  private static let cache = OrbCache()
  static var cacheBytes: Int { cache.bytes }
  static func clearCache() { cache.clear() }

  static func dial(_ detail: OrbDetail) -> OrbDial {
    cache.use(detail) { $0.dial }
  }

  static func render<P: OrbPainter>(
    schedule: OrbSchedule, detail: OrbDetail, state: OrbState, level: Double, time: Double,
    into painter: inout P
  ) {
    guard schedule != .hidden else { return }
    cache.use(detail) {
      $0.draw(state, schedule == .still ? 0 : level, schedule == .still ? 0 : time, &painter)
    }
  }

  // Snapshot API for tests, offline previews and comparisons with the 3.0 renderer.
  static func strokes(state: OrbState, level: Double, time: Double) -> [OrbStroke] {
    var painter = OrbRecording()
    let staticPaths = dial(.full)
    painter.begin(staticPaths.rim)
    painter.stroke(0.0014, 0x317DB0, 0.46)
    for i in 0..<96 {
      let major = i.isMultiple(of: 8)
      let points = major ? staticPaths.major : staticPaths.minor
      let index = 2 * (major ? i / 8 : i - 1 - i / 8)
      painter.begin([points[index], points[index + 1]])
      painter.stroke(major ? 0.0034 : 0.0016, major ? state.tint : 0x409EC6, major ? 0.82 : 0.48)
    }
    render(schedule: .moving(30), detail: .full, state: state, level: level, time: time, into: &painter)
    return painter.strokes
  }
}
