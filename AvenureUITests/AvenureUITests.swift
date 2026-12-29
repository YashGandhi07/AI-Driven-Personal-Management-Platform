import XCTest

/// Presses the real buttons. The account tests need scripts/test-ui.sh, which starts the server.
class Journey: XCTestCase {
    let app = XCUIApplication()
    var server: String { ProcessInfo.processInfo.environment["AVENURE_LIVE"] ?? "" }
    override func setUp() { continueAfterFailure = false }

    func launch(_ arguments: String...) { app.launchArguments = ["-uitest", "-server", server] + arguments; app.launch() }
    @discardableResult func find(_ label: String, _ seconds: Double = 8, file: StaticString = #filePath, line: UInt = #line) -> XCUIElement {
        let e = app.descendants(matching: .any).matching(NSPredicate(format: "label == %@ OR identifier == %@", label, label)).firstMatch
        XCTAssertTrue(e.waitForExistence(timeout: seconds), "Can't find \"\(label)\"", file: file, line: line)
        return e
    }
    func tap(_ label: String, file: StaticString = #filePath, line: UInt = #line) {
        let b = app.buttons.matching(NSPredicate(format: "label == %@ OR identifier == %@ OR label BEGINSWITH %@", label, label, label + ","))
        XCTAssertTrue(b.firstMatch.waitForExistence(timeout: 8), "Can't find the button \"\(label)\"", file: file, line: line)
        // A sheet keeps the screen below it in the tree: the last match is on top.
        var e = b.allElementsBoundByIndex.last { $0.isHittable } ?? b.firstMatch
        for _ in 0..<6 where !e.isHittable || e.frame.maxY > app.frame.maxY - 90 && app.buttons["tab-today"].isHittable && !e.identifier.hasPrefix("tab-") { app.swipeUp(velocity: .slow); e = b.allElementsBoundByIndex.last { $0.isHittable } ?? b.firstMatch }
        e.tap()
    }
    func type(_ text: String, into field: String, file: StaticString = #filePath, line: UInt = #line) {
        let f = app.descendants(matching: .any).matching(NSPredicate(format: "(elementType == 49 OR elementType == 50 OR elementType == 52) AND (placeholderValue == %@ OR label == %@ OR identifier == %@)", field, field, field)).firstMatch
        XCTAssertTrue(f.waitForExistence(timeout: 8), "Can't find the field \"\(field)\"", file: file, line: line)
        f.tap(); f.typeText(text)
    }
    func code() throws -> String {
        sleep(1)
        let log = try String(contentsOfFile: ProcessInfo.processInfo.environment["AVENURE_LOG"] ?? "", encoding: .utf8)
        return String(try XCTUnwrap(log.matches(of: /code (\d{6})/).last).1)
    }
    /// iOS offers to save a password as soon as the hidden field goes away.
    func declineSaving() {
        for a in [app, XCUIApplication(bundleIdentifier: "com.apple.springboard")] where a.buttons["Not Now"].waitForExistence(timeout: 4) { a.buttons["Not Now"].tap(); break }
    }
    func needsServer() throws { try XCTSkipIf(server.isEmpty, "Run scripts/test-ui.sh") }
}

final class AccountJourney: Journey {
    func testCreateAccountSyncAndGetItBackOnAFreshDevice() throws {
        try needsServer()
        let who = "u\(UUID().uuidString.prefix(8).lowercased())@example.com"
        launch()
        tap("Create account"); tap("Email"); type(who, into: "Email"); tap("Send code")
        find("Check your email"); type("000000", into: "code"); tap("Verify"); find("problem")
        type(try code(), into: "code"); tap("Verify")
        find("Sync your plans?"); tap("Turn on sync")
        find("About you", 15)
        for _ in 0..<5 { tap("Skip") }
        tap("Start with an empty day"); find("tab-today")
        // Something to find again later.
        app.terminate(); launch("-keep", "-route", "task"); type("Bring the red folder", into: "Task"); tap("Save")
        app.terminate(); launch("-keep", "-route", "sync"); find("Your devices are up to date.", 15); find("Waiting to send, 0", 15)

        // A new device: nothing local, same account.
        app.terminate(); launch()
        tap("Create account"); tap("Email"); type(who, into: "Email"); tap("Send code")
        type(try code(), into: "code"); tap("Verify"); tap("Turn on sync")
        find("tab-today", 20)
        app.terminate(); launch("-keep", "-route", "tasks"); find("Bring the red folder")
        app.terminate(); launch("-keep", "-route", "devices"); find("Sign out all other devices")

        app.terminate(); launch("-keep", "-route", "delete"); find("Delete account?"); tap("Verify and delete")
        find("Create account", 15)
    }

}
final class SignInJourney: Journey {
    func testTwoFactorSetupAndPasswordSignIn() throws {
        try needsServer()
        let who = "v\(UUID().uuidString.prefix(8).lowercased())@example.com"
        launch("-sample", "-route", "create")
        tap("Email"); type(who, into: "Email"); tap("Send code"); type(try code(), into: "code"); tap("Verify"); tap("Turn on sync")
        app.terminate(); launch("-keep", "-route", "two-factor"); tap("Set up"); find("Or type this key"); find("Setup code picture")
        app.terminate(); launch("-keep", "-route", "password"); type("a long enough phrase", into: "New password"); tap("Save password")
        app.terminate(); launch("-keep", "-route", "settings"); tap("Sign out"); tap("Sign out"); tap("Sign in to sync")
        type(who, into: "Email"); type("not the right phrase", into: "Password"); tap("Sign in"); find("problem")
        app.buttons["Show password"].tap(); declineSaving()
        let f = app.textFields["Password"]
        for _ in 0..<3 where !app.keyboards.firstMatch.exists { f.tap(); _ = app.keyboards.firstMatch.waitForExistence(timeout: 2) }    // a tap is lost while the dialog closes
        f.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: "not the right phrase".count)); f.typeText("a long enough phrase"); tap("Sign in")
        declineSaving()
        find("Sync your plans?", 15)
    }

}
final class OfflineJourney: Journey {
    func testWithoutAServerEverythingSaysSo() {
        launch(); app.terminate(); app.launchArguments = ["-uitest", "-server", ""]; app.launch()
        tap("Create account"); tap("Continue with Apple"); find("problem"); tap("Close"); find("Continue on this device")
    }

    func testOfflineIsExplainedAndPlansStay() throws {
        try needsServer()
        launch("-sample", "-route", "create")
        tap("Email"); type("w\(UUID().uuidString.prefix(8).lowercased())@example.com", into: "Email"); tap("Send code"); type(try code(), into: "code"); tap("Verify"); tap("Turn on sync"); find("tab-today", 15)
        app.terminate(); app.launchArguments = ["-uitest", "-keep", "-server", "http://127.0.0.1:9", "-route", "sync"]; app.launch()
        find("You're offline", 15); tap("View saved plans"); find("tab-today")
    }
}

final class LocalJourney: Journey {
    func testFirstRunWithoutAnAccount() {
        launch(); tap("Continue on this device"); find("About you")
        for _ in 0..<5 { tap("Continue") }
        find("Your first day"); tap("Start with an empty day"); find("Your day is open", 10)
    }
}
final class SettingsJourney: Journey {
    func testEveryTabAndSettingOpens() {
        launch("-sample")
        for t in ["today", "focus", "talk", "health", "wallet"] { tap("tab-" + t) }
        app.terminate(); launch("-sample", "-route", "settings")
        for (row, title) in [("Appearance", "Appearance"), ("Notifications", "Notifications"), ("Accessibility", "Accessibility"), ("Language", "Language"), ("Security & privacy", "Security & privacy"), ("AI & privacy", "AI & privacy"),
                             ("App permissions", "App permissions"), ("Subscription", "Subscription"), ("Help & support", "Help & support")] {
            tap(row); find(title); tap("Back")
        }
    }
}
final class SavingJourney: Journey {
    func testAnEventIsAddedAndSurvivesARestart() {
        launch("-sample", "-route", "new-event"); type("Dentist visit", into: "Title"); tap("Save")
        app.terminate(); launch("-keep", "-route", "schedule"); find("Dentist visit")
    }
    func testAFailedSaveKeepsTheDraft() {
        launch("-sample", "-failsave", "-route", "new-event"); type("Dentist visit", into: "Title"); tap("Save")
        find("Couldn't save changes"); tap("Retry")
        app.terminate(); launch("-keep", "-route", "schedule"); find("Dentist visit")
    }
    func testTalkChangesNothingBeforeYesAndCanUndo() {
        launch("-sample", "-route", "tasks", "-say", "remind me to water the plants tomorrow at 9")
        XCTAssertFalse(app.staticTexts["Water the plants"].waitForExistence(timeout: 3), "saved before the answer")
        tap("Talk")
        tap("Yes"); tap("Undo"); find("Done, that's taken back.")
        tap("Today"); find("Send the reading list"); XCTAssertFalse(app.staticTexts["Water the plants"].exists, "still there after undo")
    }
    func testDeletingLocalData() {
        launch("-sample", "-route", "delete"); tap("Verify and delete"); find("Continue on this device", 10)
        app.terminate(); launch("-keep"); find("Continue on this device")
    }
}
