import XCTest

final class SimulatorTests: XCTestCase {
    private let app = XCUIApplication()

    override func setUp() {
        continueAfterFailure = false
    }

    private func start(outcomes: String = "") throws {
        let path = try XCTUnwrap(Bundle(for: Self.self).url(forResource: "replay", withExtension: "txt"))
        app.launchEnvironment["BRIDGE_REPLAY"] = try String(contentsOf: path, encoding: .utf8)
        app.launchEnvironment["BRIDGE_OUTCOMES"] = outcomes
        app.launch()
    }

    private func screenshot(_ name: String) {
        let attachment = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    private func reveal(_ element: XCUIElement) {
        for _ in 0..<4 where !element.isHittable { app.swipeUp() }
    }

    private func status(_ text: String, timeout: TimeInterval = 15) {
        let element = app.staticTexts["sync-status"]
        reveal(element)
        let match = XCTNSPredicateExpectation(predicate: NSPredicate(format: "label CONTAINS %@", text),
                                              object: element)
        XCTAssertEqual(XCTWaiter.wait(for: [match], timeout: timeout), .completed, element.label)
    }

    private func setAutomatic(_ toggle: XCUIElement, enabled: Bool) {
        reveal(toggle)
        XCTAssertTrue(toggle.isEnabled)
        // SwiftUI may expose both the row and its nested switch to accessibility.
        let control = toggle.switches.firstMatch
        if control.exists && control.isHittable {
            control.tap()
        } else {
            toggle.coordinate(withNormalizedOffset: CGVector(dx: 0.91, dy: 0.5)).tap()
        }
        let value = enabled ? "1" : "0"
        let changed = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value == %@", value),
                                                object: toggle)
        XCTAssertEqual(XCTWaiter.wait(for: [changed], timeout: 5), .completed, toggle.debugDescription)
    }

    private func authorizeHealth() {
        if app.staticTexts["Запись сна разрешена"].exists { return }
        app.buttons["Разрешить запись сна"].tap()
        let allow = app.buttons["UIA.Health.Allow.Button"]
        XCTAssertTrue(allow.waitForExistence(timeout: 20), "Health Access sheet did not appear")
        screenshot("health-authorization")
        if !allow.isEnabled {
            let all = app.cells["UIA.Health.AuthSheet.AllCategoryButton"]
            if all.exists {
                all.tap()
            } else {
                for identifier in ["UIA.Health.Write.Sleep.SwitchCell", "UIA.Health.Read.Sleep.SwitchCell"] {
                    let toggle = app.cells[identifier].switches.firstMatch
                    XCTAssertTrue(toggle.exists)
                    if toggle.value as? String == "0" { toggle.tap() }
                }
            }
        }
        XCTAssertTrue(allow.isEnabled, "Health Access requires selecting the sleep categories")
        allow.tap()
        XCTAssertTrue(app.staticTexts["Запись сна разрешена"].waitForExistence(timeout: 20),
                      "HealthKit did not authorize sleep writes")
    }

    func testVisibleControlsAndExample() throws {
        app.launch()
        XCTAssertTrue(app.navigationBars["G‑Shock Sleep Bridge"].exists)
        XCTAssertTrue(app.buttons["Найти часы"].isEnabled)
        XCTAssertFalse(app.buttons["Синхронизировать сон"].isEnabled)
        XCTAssertFalse(app.switches["Фоновая синхронизация"].isEnabled)
        screenshot("home")
        app.buttons["Пример фаз сна"].tap()
        XCTAssertTrue(app.navigationBars["Синтетический пример"].exists)
        for label in ["Awake · 5 мин", "Core · 30 мин", "Deep · 20 мин", "REM · 15 мин"] {
            XCTAssertTrue(app.staticTexts[label].exists)
        }
        screenshot("stage-example")
        app.navigationBars.buttons.firstMatch.tap()
        XCTAssertTrue(app.navigationBars["G‑Shock Sleep Bridge"].exists)
    }

    func testWatchSyncRecoveryAndHealthKit() throws {
        try start(outcomes: "disconnect,timeout,success,success")
        authorizeHealth()
        app.buttons["Найти часы"].tap()
        let watch = app.buttons["DW-H5600 Replay"]
        XCTAssertTrue(watch.waitForExistence(timeout: 5))
        screenshot("watch-selection")
        watch.tap()
        status("Bluetooth‑соединение с часами прервалось")
        screenshot("disconnection")
        let sync = app.buttons["Синхронизировать сон"]
        reveal(sync)
        sync.tap()
        status("Часы не завершили Bluetooth‑сеанс")
        screenshot("timeout")
        reveal(sync)
        sync.tap()
        status("Интервалов получено: 56")
        let audit = app.staticTexts["health-audit"]
        reveal(audit)
        XCTAssertEqual(audit.label, "HealthKit: 56/56, unique 56, phases 4, exact true")
        screenshot("completed-healthkit")
        reveal(sync)
        sync.tap()
        status("Интервалов получено: 56")
        reveal(audit)
        XCTAssertEqual(audit.label, "HealthKit: 56/56, unique 56, phases 4, exact true")
        screenshot("repeated-healthkit")
        let automatic = app.switches["Фоновая синхронизация"]
        setAutomatic(automatic, enabled: true)
        app.terminate()
        app.launchEnvironment["BRIDGE_OUTCOMES"] = "success"
        app.launchEnvironment["BRIDGE_AUTOMATIC_ARRIVAL"] = "1"
        app.launch()
        status("Интервалов получено: 56")
        reveal(audit)
        XCTAssertEqual(audit.label, "HealthKit: 56/56, unique 56, phases 4, exact true")
        screenshot("automatic-reconnect")
        reveal(automatic)
        XCTAssertEqual(automatic.value as? String, "1")
        XCTAssertTrue(app.staticTexts["DW-H5600 Replay"].firstMatch.exists)
        setAutomatic(automatic, enabled: false)
    }
}
