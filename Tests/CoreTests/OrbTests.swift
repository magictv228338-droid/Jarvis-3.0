import XCTest

@testable import JarvisCore

final class OrbTests: XCTestCase {
  func testFitsCanvasForEveryPhase() {
    for state in OrbState.allCases {
      for frame in 0..<24 {
        let strokes = OrbGeometry.strokes(state: state, level: 1, time: Double(frame) / 3)
        XCTAssertFalse(strokes.isEmpty)
        XCTAssertTrue(
          strokes.allSatisfy { stroke in
            let edge = stroke.width / 2
            return stroke.width > 0 && (0...1).contains(stroke.opacity) && stroke.points.count >= 2
              && stroke.points.allSatisfy {
                (edge...1 - edge).contains($0.x) && (edge...1 - edge).contains($0.y)
              }
          })
      }
    }
  }

  func testEnergyOnlyDrivesListening() {
    func points(_ state: OrbState, _ level: Double, _ t: Double = 1) -> [CGPoint] {
      OrbGeometry.strokes(state: state, level: level, time: t).flatMap(\.points)
    }
    XCTAssertNotEqual(points(.listening, 0), points(.listening, 1))
    XCTAssertEqual(points(.listening, 1), points(.listening, 3))
    XCTAssertEqual(points(.listening, -1), points(.listening, .nan))
    XCTAssertEqual(points(.speaking, 0), points(.speaking, 1))
    XCTAssertEqual(points(.paused, 0, 0), points(.paused, 1, 1))
    XCTAssertNotEqual(points(.thinking, 1, 0), points(.thinking, 1, 1))
  }
}
