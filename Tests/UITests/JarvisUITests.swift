import XCTest

final class JarvisUITests: XCTestCase {
  @MainActor private func answer(_ text: String, in app: XCUIApplication) -> XCUIElement {
    app.staticTexts.matching(
      NSPredicate(format: "identifier == %@ AND label == %@", "reply", text)
    ).firstMatch
  }

  // SwiftUI Form creates rows lazily. Move less than one screen to avoid skipping rows.
  @MainActor private func scrollToRow(_ row: XCUIElement, in app: XCUIApplication) {
    let start = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.73))
    let end = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.40))
    for _ in 0..<8 {
      if row.waitForExistence(timeout: 0.4) { return }
      start.press(forDuration: 0.05, thenDragTo: end)
    }
  }

  @MainActor func testVoiceScreenModesPreviewAndRelaunch() throws {
    let app = XCUIApplication()
    app.launchArguments += ["-AppleLanguages", "(ru)", "-AppleLocale", "ru_RU"]
    app.launch()
    let settings = app.tabBars.buttons["Настройки"]
    XCTAssertTrue(settings.waitForExistence(timeout: 8))
    settings.tap()

    let modes = ["voiceMode.voiceOnly", "voiceMode.circle", "voiceMode.automatic"]
    for id in modes {
      XCTAssertTrue(app.buttons[id].waitForExistence(timeout: 4), id)
    }
    let original = try XCTUnwrap(modes.first { app.buttons[$0].isSelected })
    XCTAssertEqual(modes.filter { app.buttons[$0].isSelected }, [original])
    // Finish on a different choice so resetting to the initial value cannot pass.
    let order = [original] + modes.filter { $0 != original }
    for id in order {
      app.buttons[id].tap()
      XCTAssertEqual(modes.filter { app.buttons[$0].isSelected }, [id])
    }
    let selected = try XCTUnwrap(order.last)

    let preview = app.buttons["previewCircle"]
    scrollToRow(preview, in: app)
    let info = app.staticTexts["circlePreviewInfo"]
    let close = app.buttons["closeCircle"]
    // Reopen the same sheet after dismissal to catch stale presentation state.
    for _ in 0..<2 {
      XCTAssertTrue(preview.waitForExistence(timeout: 3))
      XCTAssertTrue(preview.isHittable)
      preview.tap()
      guard info.waitForExistence(timeout: 4) else {
        return XCTFail("После нажатия не открылся предпросмотр круга")
      }
      XCTAssertEqual(info.label, "Предпросмотр без микрофона и сети.")
      guard close.waitForExistence(timeout: 4) else {
        return XCTFail("Предпросмотр открыт, кнопка закрытия недоступна")
      }
      XCTAssertTrue(close.isHittable)
      XCTAssertFalse(app.alerts.firstMatch.exists)
      close.tap()
      XCTAssertTrue(close.waitForNonExistence(timeout: 4))
      XCTAssertTrue(info.waitForNonExistence(timeout: 4))
      XCTAssertTrue(app.buttons[selected].isSelected)
    }

    app.terminate()
    app.launch()
    XCTAssertTrue(app.tabBars.buttons["Настройки"].waitForExistence(timeout: 8))
    app.tabBars.buttons["Настройки"].tap()
    XCTAssertTrue(app.buttons[selected].waitForExistence(timeout: 4))
    XCTAssertEqual(modes.filter { app.buttons[$0].isSelected }, [selected])
    app.buttons[original].tap()
    XCTAssertEqual(modes.filter { app.buttons[$0].isSelected }, [original])
    XCTAssertFalse(app.alerts.firstMatch.exists)
  }

  // Use a clean simulator. This test never adds, reads or removes a real key.
  @MainActor func testGroqDisabledWithoutKeyAndLocalCommandsStillWork() {
    let app = XCUIApplication()
    app.launchArguments += ["-AppleLanguages", "(ru)", "-AppleLocale", "ru_RU"]
    app.launch()

    let settings = app.tabBars.buttons["Настройки"]
    XCTAssertTrue(settings.waitForExistence(timeout: 8))
    settings.tap()
    XCTAssertTrue(app.buttons["voiceMode.voiceOnly"].waitForExistence(timeout: 8))
    let freePlan = app.staticTexts["groqPlan"]
    scrollToRow(freePlan, in: app)
    XCTAssertTrue(freePlan.waitForExistence(timeout: 4))
    XCTAssertEqual(freePlan.label, "Groq • только Free Plan")
    let warning = app.staticTexts["groqWarning"]
    scrollToRow(warning, in: app)
    XCTAssertTrue(warning.waitForExistence(timeout: 3))
    XCTAssertTrue(warning.label.contains("На платном тарифе Groq может списать деньги"))
    let key = app.secureTextFields["groqKey"]
    scrollToRow(key, in: app)
    XCTAssertTrue(key.waitForExistence(timeout: 3))
    let save = app.buttons["groqSave"]
    scrollToRow(save, in: app)
    XCTAssertTrue(save.waitForExistence(timeout: 3))
    XCTAssertFalse(save.isEnabled)
    let enable = app.switches["groqEnable"].firstMatch
    scrollToRow(enable, in: app)
    XCTAssertTrue(enable.waitForExistence(timeout: 3))
    XCTAssertFalse(enable.isEnabled, "Используйте чистый симулятор без сохранённого ключа.")
    XCTAssertFalse(app.buttons["groqDelete"].exists)

    app.tabBars.buttons["Ассистент"].tap()
    let field = app.descendants(matching: .any)["command"]
    XCTAssertTrue(field.waitForExistence(timeout: 4))
    XCTAssertFalse(app.buttons["dialogue"].exists)
    for (phrase, expected) in [
      ("Вопрос зачем нужен компас", "Для вопросов включите Groq в настройках."),
      ("Джарвис, два плюс два", "4"),
      ("Вычисли (2+3)*4", "20"),
    ] {
      field.tap()
      field.typeText(phrase)
      app.buttons["send"].tap()
      XCTAssertTrue(answer(expected, in: app).waitForExistence(timeout: 4), phrase)
      XCTAssertFalse(app.alerts.firstMatch.exists)
    }

    settings.tap()
    let state = app.staticTexts["groqState"]
    scrollToRow(state, in: app)
    XCTAssertTrue(state.waitForExistence(timeout: 3))
    XCTAssertEqual(state.label, "Запросов ещё не было")
  }

  @MainActor func testOfflineAndRefusal() throws {
    let app = XCUIApplication()
    app.launchArguments += [
      "-AppleLanguages", "(ru)", "-AppleLocale", "ru_RU", "-UIPreferredContentSizeCategoryName",
      "UICTContentSizeCategoryAccessibilityL",
    ]
    app.launch()
    let field = app.descendants(matching: .any)["command"]
    XCTAssertTrue(field.waitForExistence(timeout: 8))
    field.tap()
    field.typeText("2+2")
    app.buttons["send"].tap()
    XCTAssertTrue(answer("4", in: app).waitForExistence(timeout: 3))
    field.tap()
    field.typeText("Заметка проверка")
    app.buttons["send"].tap()
    let cancel = app.alerts.buttons["Отмена"]
    XCTAssertTrue(cancel.waitForExistence(timeout: 3))
    cancel.tap()
    XCTAssertTrue(answer("Отменено.", in: app).waitForExistence(timeout: 3))
  }

  @MainActor func testCatalogDoesNotRunBeforeConfirmation() {
    let app = XCUIApplication()
    app.launchArguments += ["-AppleLanguages", "(ru)", "-AppleLocale", "ru_RU"]
    app.launch()
    let button = app.buttons["examples"]
    XCTAssertTrue(button.waitForExistence(timeout: 8))
    button.tap()
    let phrase = "Сценарий, включи фонарик, затем заряд"
    let scenario = app.buttons[phrase]
    XCTAssertTrue(scenario.waitForExistence(timeout: 4))
    scenario.tap()
    XCTAssertFalse(app.alerts.firstMatch.exists)
    let send = app.buttons["send"]
    XCTAssertTrue(send.waitForExistence(timeout: 4))
    send.tap()
    let cancel = app.alerts.buttons["Отмена"]
    XCTAssertTrue(cancel.waitForExistence(timeout: 4))
    cancel.tap()
    XCTAssertTrue(answer("Отменено.", in: app).waitForExistence(timeout: 4))
  }
}
