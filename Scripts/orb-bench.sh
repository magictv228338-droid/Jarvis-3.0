#!/bin/bash
# Optional argument is a pristine Jarvis 3.0 source directory.
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p .build
work=$(mktemp -d .build/orb-bench.XXXXXX)
trap 'rm -rf "$work"' EXIT
cat > "$work/main.swift" <<'SWIFT'
import Foundation

let states: [OrbState] = [.listening, .thinking, .speaking]
let frames = 1800
func measure(_ label: String, _ draw: (OrbState, Double, Double) -> (Int, Int, Double)) {
  var checksum = 0.0
  var timings = [Double]()
  var pathCount = 0, pointCount = 0
  for run in 0...7 {
    let start = DispatchTime.now().uptimeNanoseconds
    for i in 0..<frames {
      let (paths, points, sample) = draw(states[i % 3], Double(i % 101) / 100, Double(i) / 24)
      pathCount = paths
      pointCount = points
      checksum += sample
    }
    let elapsed = DispatchTime.now().uptimeNanoseconds - start
    if run > 0 { timings.append(Double(elapsed) / Double(frames) / 1000) }
  }
  print(label, "µs/frame:", timings.sorted()[3], "paths:", pathCount, "points:", pointCount, "checksum:", checksum)
}
measure("strokes") { state, level, time in
  let strokes = OrbGeometry.strokes(state: state, level: level, time: time)
  return (strokes.count, strokes.reduce(0) { $0 + $1.points.count },
          strokes.reduce(0) { $0 + $1.points[$1.points.count / 2].x })
}
SWIFT
if [[ $# -gt 0 ]]; then
  swiftc -O "$1/Core/Audio/OrbGeometry.swift" "$work/main.swift" -o "$work/base"
  "$work/base"
fi
cat >> "$work/main.swift" <<'SWIFT'
struct Counter: OrbPainter {
  var paths = 0, points = 0
  var checksum = 0.0
  mutating func begin(_ path: [CGPoint]) {
    paths += 1
    points += path.count
    checksum += path[path.count / 2].x
  }
  mutating func stroke(_ width: Double, _ rgb: Int, _ opacity: Double) {
    checksum += width * opacity
  }
}
for detail in OrbDetail.allCases {
  measure("dynamic \(detail)") { state, level, time in
    var counter = Counter()
    OrbGeometry.render(schedule: .moving(30), detail: detail, state: state, level: level,
                       time: time, into: &counter)
    return (counter.paths, counter.points, counter.checksum)
  }
  print("buffer bytes:", OrbGeometry.cacheBytes)
}
SWIFT
swiftc -O Core/Audio/OrbGeometry.swift "$work/main.swift" -o "$work/current"
"$work/current"
if [[ $# -gt 0 ]]; then
  # The dial now renders independently, so align layers before checking coordinates.
  sed -e 's/OrbGeometry/OriginalGeometry/g' -e 's/OrbState/OriginalState/g' \
      -e 's/OrbStroke/OriginalStroke/g' "$1/Core/Audio/OrbGeometry.swift" > "$work/original.swift"
  cat > "$work/main.swift" <<'SWIFT'
import Foundation
var frames = 0, points = 0
var maxDelta = 0.0
for (state, baselineState) in zip(OrbState.allCases, OriginalState.allCases) {
  for i in 0..<120 {
    let level = Double(i % 37) / 36
    let time = Double(i) / 30
    let baseline = OriginalGeometry.strokes(state: baselineState, level: level, time: time)
    let migrated = OrbGeometry.strokes(state: state, level: level, time: time)
    precondition(baseline.count == migrated.count)
    frames += 1
    let aligned = migrated[97..<109] + migrated[0..<97] + migrated.dropFirst(109)
    for (a, b) in zip(baseline, aligned) {
      precondition(a.points.count == b.points.count)
      precondition(a.width == b.width && a.rgb == b.rgb && abs(a.opacity-b.opacity) < 1e-14)
      for (p, q) in zip(a.points, b.points) {
        maxDelta = max(maxDelta, abs(p.x-q.x), abs(p.y-q.y))
        points += 1
      }
    }
  }
}
precondition(maxDelta < 1e-12)
print("compared frames:", frames, "points:", points, "max coordinate error:", maxDelta)
SWIFT
  swiftc -O Core/Audio/OrbGeometry.swift "$work/original.swift" "$work/main.swift" -o "$work/compare"
  "$work/compare"
fi
