//
//  DuoPhotos.swift
//  TalkMVPUITests
//
//  Copyright © 2027 David Song. All rights reserved.
//

import XCTest

/// Takes the iPhone Duo photos in the README, folded and open. Skipped everywhere else, so
/// it costs the other runs nothing. Run this class on an iPhone Duo simulator: the photos are
/// attached to the result, named after the screen they show.
final class DuoPhotos: XCTestCase {

    private var app: XCUIApplication!

    @MainActor
    private func open(folded: Bool, translated: Bool = false) throws {
        continueAfterFailure = false
        guard let hinge = XCUIDevice.shared.hinge else { throw XCTSkip("Only an iPhone Duo has a hinge") }
        hinge.angle = folded ? 0 : .pi
        app = XCUIApplication()
        app.launchArguments += [
            "-UITestingInMemoryStore",
            "-selectedLanguage", "en",
            "-contactsOnboardingShown", "YES",
            "-themeMode", "dark",
            "-translationEnabled", translated ? "YES" : "NO"
        ]
        app.launch()
        XCTAssertTrue(app.buttons["testModeButton"].waitForExistence(timeout: 20))
        // Upright when folded. Open, the same way of holding it makes the inside screen wide.
        XCUIDevice.shared.orientation = .portrait
        // The first launch asks about notifications, over the sign-in screen.
        let allow = XCUIApplication(bundleIdentifier: "com.apple.springboard").buttons["Allow"].firstMatch
        if allow.waitForExistence(timeout: 3) { allow.tap() }
        sleep(2)
    }

    @MainActor
    private func signIn() {
        app.buttons["testModeButton"].tap()
        let start = app.buttons["Start Test"].firstMatch
        XCTAssertTrue(start.waitForExistence(timeout: 5))
        start.tap()
        XCTAssertTrue(app.buttons["Chats"].firstMatch.waitForExistence(timeout: 10))
    }

    @MainActor
    private func keep(_ name: String) {
        sleep(2)
        let photo = XCTAttachment(screenshot: XCUIScreen.main.screenshot(), quality: .original)
        photo.name = name
        photo.lifetime = .keepAlways
        add(photo)
    }

    private func message(containing text: String) -> XCUIElement {
        app.descendants(matching: .any)
            .matching(NSPredicate(format: "identifier BEGINSWITH 'message_' AND label CONTAINS %@", text))
            .firstMatch
    }

    /// A card is read out as one element, so its heading is only part of a label.
    private func anything(saying text: String) -> XCUIElement {
        app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", text)).firstMatch
    }

    @MainActor
    private func openChat(_ name: String) {
        app.buttons["Chats"].firstMatch.tap()
        let chat = app.staticTexts[name].firstMatch
        XCTAssertTrue(chat.waitForExistence(timeout: 10))
        chat.tap()
        XCTAssertTrue(app.textFields.firstMatch.waitForExistence(timeout: 10))
        _ = app.descendants(matching: .any)["Suggested replies"].firstMatch.waitForExistence(timeout: 90)
        let translating = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH 'Translating'")).firstMatch
        _ = translating.waitForNonExistence(timeout: 60)
    }

    @MainActor
    private func choose(_ item: String) {
        app.buttons["More options"].firstMatch.tap()
        let entry = app.buttons[item].firstMatch
        XCTAssertTrue(entry.waitForExistence(timeout: 5))
        sleep(1)
        entry.tap()
    }

    @MainActor
    func testFolded() throws {
        try open(folded: true, translated: true)
        keep("folded-sign-in")
        signIn()
        openChat("Family Group")
        app.buttons["More options"].firstMatch.tap()
        keep("folded-menu")
    }

    @MainActor
    func testFoldedSettings() throws {
        try open(folded: true)
        signIn()
        app.buttons["Settings"].firstMatch.tap()
        keep("folded-settings")
    }

    @MainActor
    func testOpenChat() throws {
        try open(folded: false, translated: true)
        signIn()
        openChat("Study Group")
        keep("open-chat")
        message(containing: "sábado").press(forDuration: 1.2)
        let addReaction = app.buttons["Add Reaction"].firstMatch
        XCTAssertTrue(addReaction.waitForExistence(timeout: 5))
        addReaction.tap()
        let heart = app.buttons["Reaction: ❤️"].firstMatch
        XCTAssertTrue(heart.waitForExistence(timeout: 5))
        heart.tap()
        keep("open-chat-reaction")
        // The same chat on the outside screen, once the phone is closed.
        XCUIDevice.shared.hinge?.angle = 0
        sleep(3)
        keep("folded-chat")
    }

    @MainActor
    func testOpenSummaryAndNotes() throws {
        try open(folded: false, translated: true)
        signIn()
        openChat("Study Group")
        choose("Summarize")
        XCTAssertTrue(anything(saying: "Key Topics").waitForExistence(timeout: 120))
        keep("open-summary")
        app.buttons["Done"].firstMatch.tap()
        sleep(1)
        choose("Meeting Notes")
        XCTAssertTrue(anything(saying: "Decisions").waitForExistence(timeout: 120))
        keep("open-notes")
    }

    @MainActor
    func testOpenLists() throws {
        try open(folded: false)
        signIn()
        app.buttons["Friends"].firstMatch.tap()
        let friend = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "유지훈")).firstMatch
        XCTAssertTrue(friend.waitForExistence(timeout: 5))
        friend.tap()
        XCTAssertTrue(app.buttons["Start Chat"].waitForExistence(timeout: 5))
        keep("open-friend")
        app.buttons["Settings"].firstMatch.tap()
        let features = app.buttons["AI Features"].firstMatch
        XCTAssertTrue(features.waitForExistence(timeout: 5))
        features.tap()
        keep("open-ai-features")
    }
}
