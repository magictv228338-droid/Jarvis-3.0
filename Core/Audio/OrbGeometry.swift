import Foundation

enum OrbState: CaseIterable, Sendable {
  case listening, thinking, speaking, paused
}

// Normalized coordinates keep exactly the same geometry at every screen size.
struct OrbStroke: Sendable {
  let points: [CGPoint]
  let width: Double
  let rgb: Int
  let opacity: Double
}

enum OrbGeometry {
  static func strokes(state: OrbState, level: Double, time: Double) -> [OrbStroke] {
    let t = state == .paused || !time.isFinite ? 0 : time.truncatingRemainder(dividingBy: 4000)
    let tau = Double.pi * 2
    let mic = level.isFinite ? min(1, max(0, level)) : 0
    let energy: Double
    let tint: Int
    switch state {
    case .listening:
      energy = sqrt(mic)
      tint = 0x49ECFF
    case .thinking:
      energy = 0.12 + 0.08 * sin(4 * t)
      tint = 0xA1BCFF
    case .speaking:
      // A playback cue, independent of the microphone monitoring for interruptions.
      energy = 0.48 + 0.21 * sin(7 * t) + 0.12 * cos(13 * t)
      tint = 0x56FFE0
    case .paused:
      energy = 0
      tint = 0x89B4CC
    }
    let phase = state == .thinking ? 1.65 * t : t
    let radius = 0.321 + 0.023 * energy
    let drift = (0.023 + 0.019 * energy) * (state == .paused ? 0.45 : 1)
    var result = [OrbStroke]()
    result.reserveCapacity(175)
    func add(_ path: [CGPoint], _ width: Double, _ color: Int, _ alpha: Double) {
      result.append(OrbStroke(points: path, width: width, rgb: color, opacity: alpha))
    }
    func polar(_ a: Double, _ r: Double) -> CGPoint {
      CGPoint(x: 0.5 + r * cos(a), y: 0.5 + r * sin(a))
    }
    func arc(_ r: Double, _ start: Double = 0, _ extent: Double = 1) -> [CGPoint] {
      let count = max(6, Int(180 * extent))
      return (0...count).map { polar(tau * (start + extent * Double($0) / Double(count)), r) }
    }
    // A diffuse corona behind the light filaments.
    let orbit = arc(radius)
    for i in 1...12 {
      let f = Double(i) / 12
      add(orbit, 0.294 * f, 0x087AFF, 0.055 * (1 - 0.60 * f))
    }
    add(arc(0.43), 0.0014, 0x317DB0, 0.46)
    for i in 0..<96 {
      let a = Double(i) * tau / 96
      let major = i.isMultiple(of: 8)
      add(
        [polar(a, 0.442), polar(a, major ? 0.462 : 0.45)], major ? 0.0034 : 0.0016,
        major ? tint : 0x409EC6, major ? 0.82 : 0.48)
    }
    for i in 0..<3 {
      let offset = Double(i) / 3 + phase * 0.041
      add(arc(0.43, offset, 0.185), 0.0026, tint, 0.55)
      add(arc(0.43, offset, 0.036), 0.0044, 0xCEFCFF, 0.96)
      add(arc(0.221, -offset, 0.205), 0.0019, tint, 0.62)
    }
    let n = 160
    let angle = (0...n).map { tau * Double($0) / Double(n) }
    let cx = angle.map { cos($0) }
    let sy = angle.map { sin($0) }
    // Project the ribbons around a ring. A shared phase makes each strand
    // continuous, while the two curves cross front and back at different angles.
    let a = angle.map { sin(3 * $0 + phase * 1.72) }
    let b = angle.map { sin(5 * $0 - phase * 1.38) }
    let c = angle.map { cos(2 * $0 + phase * 0.83) }
    let d = angle.map { cos(7 * $0 - phase * 2.15) }
    for strand in 0...32 {
      let v = Double(strand) / 32
      let spread = 2 * v - 1
      let turn = tau * v
      let p = cos(turn)
      let q = sin(turn)
      var path = [CGPoint]()
      path.reserveCapacity(n + 1)
      for j in 0...n {
        let weave = a[j] * (0.68 * p + 0.25) + b[j] * (0.52 * q - 0.1)
        let shape = c[j] * (0.46 * q + 0.2) + d[j] * (0.14 * p)
        let r = radius + drift * (weave + shape + spread * 0.55)
        path.append(CGPoint(x: 0.5 + r * cx[j], y: 0.5 + r * sy[j]))
      }
      let color = strand < 10 ? 0x287FFF : strand < 24 ? tint : 0x61FFED
      if strand.isMultiple(of: 8) {
        add(path, 0.038, color, 0.044)
        add(path, 0.018, color, 0.10)
        add(path, 0.007, color, 0.25)
        add(path, 0.0027, 0xF0FFFF, 0.94)
      } else {
        add(path, 0.00185, color, 0.33 + 0.21 * energy)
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
      let bar = [CGPoint(x: x, y: 0.5 - height), CGPoint(x: x, y: 0.5 + height)]
      add(bar, 0.046, tint, 0.044)
      add(bar, 0.029, tint, 0.13)
      add(bar, 0.019, k == 0 ? 0xE2FFFF : tint, 0.99)
    }
    return result
  }
}
