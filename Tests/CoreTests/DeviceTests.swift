import XCTest

@testable import JarvisCore

final class DeviceTests: XCTestCase {
  func testSpokenPhrases() throws {
    let r = Router()
    XCTAssertEqual(
      r.parse("Джарвис, пожалуйста, доложи обстановку!"),
      .device(try XCTUnwrap(DevicePlan([.report]))))
    XCTAssertEqual(r.parse("Отдыхай"), .stop)
    XCTAssertEqual(r.parse("Заряд батареи"), .device(try XCTUnwrap(DevicePlan([.battery]))))
    let expected = try XCTUnwrap(DevicePlan([.torch(true), .battery]))
    XCTAssertEqual(r.parse("Сценарий, включи фонарик, затем заряд"), .device(expected))
    XCTAssertTrue(expected.needsReview)
    XCTAssertEqual(
      r.parse("Цепочка: яркость экрана на 55 процентов, а потом выключи фонарь"),
      .device(try XCTUnwrap(DevicePlan([.brightness(55), .torch(false)]))))
    XCTAssertEqual(r.parse("Запиши включи фонарик"), .note("включи фонарик"))
    XCTAssertEqual(r.parse("Джарвис, таймер на 5 минут"), .timer(300))
  }
  func testWholeScenarioMustBeSupported() {
    let r = Router()
    for bad in [
      "сценарий, включи фонарь, затем открой Twitch", "цепочка: статус, затем удали память",
      "сценарий, заряд, потом заряд, потом заряд, потом заряд, потом заряд, потом заряд",
      "Яркость 101%", "Яркость -1", "включи фонарик и позвони",
    ] {
      guard case .clarify = r.parse(bad) else { return XCTFail(bad) }
    }
    XCTAssertNil(DevicePlan([.brightness(-1)]))
    XCTAssertNil(DevicePlan([]))
  }
  @MainActor func testFailureStopsPlan() async throws {
    let plan = try XCTUnwrap(DevicePlan([.battery, .torch(true), .brightness(80)]))
    var calls: [DeviceStep] = []
    let result = await plan.run { step in
      calls.append(step)
      return step == .battery ? Outcome(.success, "70%") : Outcome(.unsupported, "Нет фонарика")
    }
    XCTAssertEqual(calls, [.battery, .torch(true)])
    XCTAssertEqual(result.status, .unsupported)
    XCTAssertTrue(result.message.contains("70%"))
    XCTAssertTrue(result.message.contains("пропущены"))
  }
}
