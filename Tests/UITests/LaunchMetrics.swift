import XCTest

final class LaunchMetrics: XCTestCase {
  @MainActor func testLaunchAndPerformanceSettings() {
    let app = XCUIApplication()
    app.launchArguments += ["-AppleLanguages", "(ru)", "-AppleLocale", "ru_RU"]
    let options = XCTMeasureOptions()
    options.iterationCount = 3
    measure(metrics: [XCTApplicationLaunchMetric()], options: options) { app.launch() }
    let settings = app.tabBars.buttons["Настройки"]
    XCTAssertTrue(settings.waitForExistence(timeout: 10))
    settings.tap()
    let link = app.descendants(matching: .any)["performanceSettings"].firstMatch
    for _ in 0..<4 where !link.isHittable { app.swipeUp() }
    XCTAssertTrue(link.isHittable)
    link.tap()
    XCTAssertTrue(app.staticTexts["Экономичный"].waitForExistence(timeout: 5)
      || app.buttons["Экономичный"].exists)
  }
}
