//
//  TalkMVPUITests.swift
//  TalkMVPUITests
//
//  Created by David Song on 9/26/25.
//  Copyright © 2025–2026 David Song. All rights reserved.
//

import XCTest

final class TalkMVPUITests: XCTestCase {

    private var app: XCUIApplication!

    override func setUpWithError() throws {
        continueAfterFailure = false
        app = XCUIApplication()
        // Fresh in-memory store, English UI, and no contacts onboarding sheet in the way.
        app.launchArguments += [
            "-UITestingInMemoryStore",
            "-selectedLanguage", "en",
            "-contactsOnboardingShown", "YES"
        ]
    }

    /// A tab button, found by its label: the tab bar sits at the bottom on iPhone but at the
    /// top on iPad, where it is not exposed as `app.tabBars`.
    private func tab(_ name: String) -> XCUIElement {
        app.buttons[name].firstMatch
    }

    /// Enters test mode from the sign-in screen and waits for the tabs.
    private func signInWithTestMode() {
        let testModeButton = app.buttons["testModeButton"]
        XCTAssertTrue(testModeButton.waitForExistence(timeout: 10))
        testModeButton.tap()
        let startButton = app.buttons["Start Test"].firstMatch
        XCTAssertTrue(startButton.waitForExistence(timeout: 5))
        startButton.tap()
        XCTAssertTrue(tab("Friends").waitForExistence(timeout: 10))
    }

    @MainActor
    func testTestModeSignsInAndSignOutReturnsToSignIn() throws {
        app.launch()

        // Signed out: the sign-in screen offers test mode. Signed in: the tabs replace it.
        signInWithTestMode()
        // Test mode doesn't put a bar on every screen; Settings' profile card says it.
        XCTAssertFalse(app.staticTexts["Test Mode"].exists)

        // Sign out from Settings.
        tab("Settings").tap()
        let signOutButton = app.buttons["Sign Out"].firstMatch
        XCTAssertTrue(signOutButton.waitForExistence(timeout: 5))
        signOutButton.tap()
        let confirmSignOut = app.alerts.buttons["Sign Out"]
        XCTAssertTrue(confirmSignOut.waitForExistence(timeout: 5))
        confirmSignOut.tap()

        // Back on the sign-in screen.
        XCTAssertTrue(app.buttons["testModeButton"].waitForExistence(timeout: 10))
        XCTAssertFalse(tab("Chats").exists)
    }

    /// Taps the field and types once it has the keyboard: right after a chat opens on a busy
    /// machine, the tap can return before it does.
    private func type(_ text: String, into field: XCUIElement) {
        field.tap()
        let focused = XCTNSPredicateExpectation(predicate: NSPredicate(format: "hasKeyboardFocus == true"), object: field)
        XCTAssertEqual(XCTWaiter.wait(for: [focused], timeout: 5), .completed, "the field takes the keyboard")
        field.typeText(text)
    }

    /// Sends `text` in the open chat and waits until the other side's answer is in and the
    /// translations have filled in, so nothing moves under a gesture that follows.
    private func sendAndWaitForTheAnswer(_ text: String) {
        let messages = app.descendants(matching: .any).matching(NSPredicate(format: "identifier BEGINSWITH 'message_'"))
        let before = messages.count
        let input = app.textFields.firstMatch
        XCTAssertTrue(input.waitForExistence(timeout: 10))
        type(text + "\n", into: input)
        let answered = XCTNSPredicateExpectation(predicate: NSPredicate(format: "count >= %d", before + 2), object: messages)
        XCTAssertEqual(XCTWaiter.wait(for: [answered], timeout: 90), .completed, "the other side answers")
        let translating = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH 'Translating'")).firstMatch
        _ = translating.waitForNonExistence(timeout: 60)
        sleep(1)
    }

    /// Opens the chat's menu and picks `item` once it is on screen. The menu opens with an
    /// animation, and an item further down isn't hittable until it has finished.
    private func chooseFromChatMenu(_ item: String) {
        app.buttons["More options"].firstMatch.tap()
        let entry = app.buttons[item].firstMatch
        XCTAssertTrue(entry.waitForExistence(timeout: 5), "the menu offers \(item)")
        let hittable = XCTNSPredicateExpectation(predicate: NSPredicate(format: "isHittable == true"), object: entry)
        _ = XCTWaiter.wait(for: [hittable], timeout: 3)
        entry.tap()
    }

    /// Opens 강민재's profile from the Friends tab and starts the chat from it.
    private func startChatWithKang() {
        tab("Friends").tap()
        // The row is one button whose label combines the name and status; tapping it
        // hits the middle of the row, which must open the profile too.
        let friend = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "강민재")).firstMatch
        XCTAssertTrue(friend.waitForExistence(timeout: 5))
        friend.tap()
        let startChat = app.buttons["Start Chat"]
        XCTAssertTrue(startChat.waitForExistence(timeout: 5))
        startChat.tap()
    }

    @MainActor
    func testStartingChatFromFriendProfileSavesTheRoom() throws {
        XCUIDevice.shared.orientation = .portrait
        app.launch()
        signInWithTestMode()

        // Twice, to check the second time reuses the first room instead of adding another.
        for _ in 0..<2 {
            startChatWithKang()

            // The chat opens in the Chats tab, not in a sheet over the profile.
            XCTAssertTrue(app.navigationBars.staticTexts["강민재"].waitForExistence(timeout: 10), "the conversation opens")
            XCTAssertFalse(app.buttons["Close"].exists, "the profile is gone")

            // Back to the chat list, as a person would before going to Friends again. In a
            // regular-width window the list is already beside the chat. On a phone the tab bar
            // hides in a chat, so the tab is checked once the list is back.
            if app.windows.firstMatch.frame.width < 600 {
                app.navigationBars.buttons.firstMatch.tap()
                XCTAssertTrue(app.navigationBars["Chats"].waitForExistence(timeout: 5))
            }
            XCTAssertTrue(tab("Chats").isSelected)
        }

        // The conversation is a real room in the chat list, listed once (the open chat's
        // title, beside the list on iPad, isn't a row).
        let rooms = app.cells.staticTexts.matching(NSPredicate(format: "label == %@", "강민재"))
        XCTAssertTrue(rooms.firstMatch.waitForExistence(timeout: 5))
        XCTAssertEqual(rooms.count, 1)
    }

    @MainActor
    func testStartChatInsideThatChatOnlyClosesTheProfile() throws {
        XCUIDevice.shared.orientation = .portrait
        app.launch()
        signInWithTestMode()
        startChatWithKang()

        let input = app.textFields.firstMatch
        XCTAssertTrue(input.waitForExistence(timeout: 10))
        type("hi\n", into: input)
        let avatar = app.buttons["Profile of 강민재"].firstMatch
        XCTAssertTrue(avatar.waitForExistence(timeout: 60), "강민재 answers")
        avatar.tap()

        let startChat = app.buttons["Start Chat"]
        XCTAssertTrue(startChat.waitForExistence(timeout: 5))
        startChat.tap()
        XCTAssertTrue(startChat.waitForNonExistence(timeout: 5), "the profile closes")
        XCTAssertTrue(app.navigationBars.staticTexts["강민재"].exists, "the same chat is still open")
        XCTAssertTrue(input.exists)
    }

    @MainActor
    func testMessageMenuStartsAReply() throws {
        XCUIDevice.shared.orientation = .portrait
        app.launch()
        signInWithTestMode()

        tab("Chats").tap()
        let firstRoom = app.cells.firstMatch
        XCTAssertTrue(firstRoom.waitForExistence(timeout: 5))
        firstRoom.tap()

        sendAndWaitForTheAnswer("hold me")

        let message = app.descendants(matching: .any)
            .matching(NSPredicate(format: "identifier BEGINSWITH 'message_' AND label CONTAINS 'hold me'"))
            .firstMatch
        XCTAssertTrue(message.waitForExistence(timeout: 5))
        // On the bubble: the row spans the screen, and its middle is the empty side of the
        // user's own message.
        message.staticTexts["hold me"].press(forDuration: 1.2)

        let reply = app.buttons["Reply"]
        XCTAssertTrue(reply.waitForExistence(timeout: 3), "holding a message opens its menu")
        reply.tap()
        XCTAssertTrue(app.buttons["Cancel"].waitForExistence(timeout: 3), "the reply banner opens")
    }

    @MainActor
    func testSwipingAMessageStartsAReply() throws {
        XCUIDevice.shared.orientation = .portrait
        app.launch()
        signInWithTestMode()

        tab("Chats").tap()
        let firstRoom = app.cells.firstMatch
        XCTAssertTrue(firstRoom.waitForExistence(timeout: 5))
        firstRoom.tap()

        sendAndWaitForTheAnswer("swipe me")

        // Messages live in a ScrollView rather than a List; swiping one must still
        // reveal its actions.
        let message = app.descendants(matching: .any)
            .matching(NSPredicate(format: "identifier BEGINSWITH 'message_' AND label CONTAINS 'swipe me'"))
            .firstMatch
        XCTAssertTrue(message.waitForExistence(timeout: 5))

        // From the bubble itself: the row spans the screen, and a swipe from its middle, the
        // empty side of the user's own message, sometimes did nothing. The action allows a
        // full swipe, so the reply may already have started and Reply slid away; only a
        // shorter swipe needs it tapped.
        let bubble = message.staticTexts["swipe me"]
        // From its left edge and not too far: the user's own bubble sits against the right
        // edge, and a drag that ran off the screen was sometimes dropped.
        let start = bubble.coordinate(withNormalizedOffset: CGVector(dx: 0.05, dy: 0.5))
        // At a finger's pace, resting before it lifts. The default drag is over in 0.2 s, and as
        // the first swipe after launch it sometimes left the bubble 16 points along, Reply shut.
        start.press(
            forDuration: 0.05,
            thenDragTo: start.withOffset(CGVector(dx: 90, dy: 0)),
            withVelocity: 150,
            thenHoldForDuration: 0.2
        )
        let cancel = app.buttons["Cancel"]
        let reply = app.buttons["Reply"]
        let deadline = Date().addingTimeInterval(3)
        while !cancel.exists && !(reply.exists && reply.isHittable) && Date() < deadline {
            usleep(200_000)
        }
        if !cancel.exists {
            XCTAssertTrue(reply.exists && reply.isHittable, "swiping a message reveals Reply or starts the reply")
            reply.tap()
        }
        XCTAssertTrue(app.buttons["Cancel"].waitForExistence(timeout: 3), "the reply banner opens")
    }

    @MainActor
    func testSenderAvatarIsAButtonThatOpensTheProfile() throws {
        XCUIDevice.shared.orientation = .portrait
        app.launch()
        signInWithTestMode()

        tab("Chats").tap()
        app.staticTexts["Family Group"].firstMatch.tap()
        let input = app.textFields.firstMatch
        XCTAssertTrue(input.waitForExistence(timeout: 10))
        type("hi\n", into: input)

        // A button, so VoiceOver, Switch Control and keyboards can reach it, not just a tap.
        // In a group chat a member answers, so the avatar is theirs, not the group's.
        let avatar = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Profile of '")).firstMatch
        XCTAssertTrue(avatar.waitForExistence(timeout: 60), "the other side's bubble shows its avatar as a button")
        let member = String(avatar.label.dropFirst("Profile of ".count))
        XCTAssertNotEqual(member, "Family Group")
        avatar.tap()
        XCTAssertTrue(app.buttons["Close"].waitForExistence(timeout: 5), "the profile opens")
        XCTAssertTrue(app.staticTexts[member].exists, "it is the member's profile")
    }

    @MainActor
    func testOneToOneChatWithAStrangerOffersAddFriendOnce() throws {
        XCUIDevice.shared.orientation = .portrait
        app.launch()
        signInWithTestMode()

        // The sample chat with 김민지 is with someone who isn't a friend yet.
        tab("Chats").tap()
        app.staticTexts["김민지"].firstMatch.tap()
        let input = app.textFields.firstMatch
        XCTAssertTrue(input.waitForExistence(timeout: 10))
        type("hi\n", into: input)
        let reply = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Profile of '")).firstMatch
        XCTAssertTrue(reply.waitForExistence(timeout: 60), "the other side answers")

        // One Add Friend for the person, not one per message they sent.
        let addFriend = app.buttons.matching(NSPredicate(format: "label == 'Add Friend'"))
        XCTAssertEqual(addFriend.count, 1)
        addFriend.firstMatch.tap()
        let confirm = app.alerts.buttons["Add"]
        XCTAssertTrue(confirm.waitForExistence(timeout: 5))
        confirm.tap()
        XCTAssertTrue(app.staticTexts["Request Sent"].waitForExistence(timeout: 5))
        XCTAssertEqual(addFriend.count, 0)
    }

    @MainActor
    func testOpeningAChatShowsNoConnectionBanner() throws {
        // There is no server, so there is no connection to show being made.
        XCUIDevice.shared.orientation = .portrait
        app.launch()
        signInWithTestMode()

        tab("Chats").tap()
        app.staticTexts["Family Group"].firstMatch.tap()
        XCTAssertTrue(app.textFields.firstMatch.waitForExistence(timeout: 10))
        XCTAssertFalse(app.descendants(matching: .any)["connectionStatus"].exists)
        XCTAssertFalse(app.staticTexts["Connecting..."].exists)
    }

    @MainActor
    func testSearchOpensFromTheChatMenu() throws {
        XCUIDevice.shared.orientation = .portrait
        app.launch()
        signInWithTestMode()

        tab("Chats").tap()
        app.staticTexts["Family Group"].firstMatch.tap()
        XCTAssertTrue(app.textFields.firstMatch.waitForExistence(timeout: 10))
        let search = app.searchFields.matching(NSPredicate(format: "placeholderValue == %@ OR label == %@", "Search conversation", "Search conversation")).firstMatch
        XCTAssertFalse(search.exists, "the conversation has the screen until search is asked for")

        chooseFromChatMenu("Search")
        XCTAssertTrue(search.waitForExistence(timeout: 5))
        search.typeText("Saturday")
        // iPhone closes search with an X; on iPad the field takes the title's place with no
        // Close, and leaving it empty puts it away.
        let close = app.buttons["Close"].firstMatch
        if close.exists {
            close.tap()
        } else {
            app.buttons["Clear text"].firstMatch.tap()
            // Clearing may already end the editing, and the keyboard goes with it.
            sleep(1)
            let hide = app.keyboards.buttons["Hide keyboard"]
            if hide.exists && hide.isHittable { hide.tap() }
        }
        XCTAssertTrue(search.waitForNonExistence(timeout: 5), "closing puts it away")
        XCTAssertTrue(app.buttons["More options"].firstMatch.waitForExistence(timeout: 5), "the title and its menu are back")
    }

    @MainActor
    func testGroupTitleShowsItsMembers() throws {
        XCUIDevice.shared.orientation = .portrait
        app.launch()
        signInWithTestMode()

        tab("Chats").tap()
        app.staticTexts["Family Group"].firstMatch.tap()
        XCTAssertTrue(app.textFields.firstMatch.waitForExistence(timeout: 10))

        app.navigationBars.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Family Group")).firstMatch.tap()
        let members = app.descendants(matching: .any)["groupMembers"]
        XCTAssertTrue(members.waitForExistence(timeout: 5), "the title opens the group's details")
        XCTAssertTrue(members.staticTexts["강민재"].exists)
        XCTAssertTrue(members.staticTexts["한서연"].exists)
        XCTAssertFalse(app.staticTexts["Profile information is unavailable"].exists)
    }

    /// Pins a chat by swiping its row to the right, tapping Pin when the swipe only reveals it.
    private func pin(_ chat: String) {
        let row = app.cells.containing(NSPredicate(format: "label CONTAINS %@", chat)).firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 5), "the list has \(chat)")
        row.swipeRight()
        let pinButton = app.buttons["Pin"].firstMatch
        if pinButton.waitForExistence(timeout: 2) && pinButton.isHittable { pinButton.tap() }
        sleep(2)
    }

    /// How far down the chat list a chat's name sits.
    private func rowTop(_ chat: String) -> CGFloat {
        app.cells.staticTexts[chat].firstMatch.frame.minY
    }

    @MainActor
    func testPinnedChatsStayOnTopUpToThree() throws {
        XCUIDevice.shared.orientation = .portrait
        app.launch()
        signInWithTestMode()
        tab("Chats").tap()

        // The oldest chats first, so pinning visibly moves them up.
        pin("Family Trip")
        pin("Work Colleagues")
        pin("김민지")
        XCTAssertTrue(app.images["Pinned"].firstMatch.waitForExistence(timeout: 5), "pinned rows are marked")
        XCTAssertLessThan(rowTop("Family Trip"), rowTop("Work Colleagues"), "pinned chats keep the order they were pinned in")
        XCTAssertLessThan(rowTop("Work Colleagues"), rowTop("김민지"))
        XCTAssertLessThan(rowTop("김민지"), rowTop("Study Group"), "the newest unpinned chat comes after them")

        // A fourth pin is refused with a note, and the list stays as it was.
        pin("Study Group")
        let limit = app.alerts["You can pin up to 3 chats"]
        XCTAssertTrue(limit.waitForExistence(timeout: 5), "the limit is explained")
        limit.buttons["OK"].tap()
        XCTAssertLessThan(rowTop("김민지"), rowTop("Study Group"), "Study Group stays unpinned")
    }

    @MainActor
    func testOpenChatOnAPhoneHasNoTabBar() throws {
        // As in Messages: on a phone an open conversation has the screen to itself, so its
        // bottom edge is the input field, not the input field over the tab bar.
        XCUIDevice.shared.orientation = .portrait
        app.launch()
        try XCTSkipIf(app.windows.firstMatch.frame.width >= 600, "a regular-width window keeps its tabs")
        signInWithTestMode()

        tab("Chats").tap()
        app.staticTexts["김민지"].firstMatch.tap()
        XCTAssertTrue(app.textFields.firstMatch.waitForExistence(timeout: 10))
        XCTAssertTrue(tab("Friends").waitForNonExistence(timeout: 5), "the tab bar hides in a chat")

        app.navigationBars.buttons.firstMatch.tap()
        XCTAssertTrue(tab("Friends").waitForExistence(timeout: 5), "and comes back with the chat list")
    }

    @MainActor
    func testATranslationIsPartOfItsMessage() throws {
        XCUIDevice.shared.orientation = .portrait
        app.launchArguments += ["-translationEnabled", "YES"]
        app.launch()
        signInWithTestMode()

        // Written in Korean, so the answer comes back in Korean and the English reader gets
        // it translated.
        tab("Chats").tap()
        app.staticTexts["김민지"].firstMatch.tap()
        let input = app.textFields.firstMatch
        XCTAssertTrue(input.waitForExistence(timeout: 10))
        type("안녕하세요, 오늘 저녁 같이 먹을래요?\n", into: input)

        let reply = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Profile of '")).firstMatch
        XCTAssertTrue(reply.waitForExistence(timeout: 90), "the other side answers")

        // The translation is read with its message, not as a separate line after it. Both the
        // answer and its translation come from the on-device model, so each gets its own wait.
        let translated = app.descendants(matching: .any)
            .matching(NSPredicate(format: "identifier BEGINSWITH 'message_' AND label CONTAINS 'Translated'"))
            .firstMatch
        XCTAssertTrue(translated.waitForExistence(timeout: 60), "the answer carries its translation")
    }

    @MainActor
    func testAReplyQuotesTheTranslation() throws {
        XCUIDevice.shared.orientation = .portrait
        app.launchArguments += ["-translationEnabled", "YES"]
        app.launch()
        signInWithTestMode()
        tab("Chats").tap()
        app.staticTexts["김민지"].firstMatch.tap()
        let question = "다음 모임에도 오실 거예요?"
        let translated = app.descendants(matching: .any).matching(NSPredicate(
            format: "identifier BEGINSWITH 'message_' AND label CONTAINS %@ AND label CONTAINS 'Translated'", question
        )).firstMatch
        XCTAssertTrue(translated.waitForExistence(timeout: 60))

        translated.staticTexts[question].press(forDuration: 1.2)
        let reply = app.buttons["Reply"].firstMatch
        XCTAssertTrue(reply.waitForExistence(timeout: 5))
        reply.tap()
        XCTAssertTrue(app.staticTexts["Replying to 김민지"].waitForExistence(timeout: 5))
        type("count me in\n", into: app.textFields.firstMatch)

        let answer = message(containing: "count me in")
        XCTAssertTrue(answer.waitForExistence(timeout: 10))
        XCTAssertTrue(answer.label.contains("Replying to 김민지"), answer.label)
        XCTAssertFalse(answer.label.contains(question), "quoted in the reader's language: \(answer.label)")
    }

    @MainActor
    func testTranslationTurnsOffForOneChat() throws {
        XCUIDevice.shared.orientation = .portrait
        app.launchArguments += ["-translationEnabled", "YES"]
        app.launch()
        signInWithTestMode()

        // 김민지 writes in Korean, so her messages come translated.
        tab("Chats").tap()
        app.staticTexts["김민지"].firstMatch.tap()
        let translated = app.descendants(matching: .any)
            .matching(NSPredicate(format: "identifier BEGINSWITH 'message_' AND label CONTAINS 'Translated'"))
        XCTAssertTrue(translated.firstMatch.waitForExistence(timeout: 60), "translated to begin with")

        chooseFromChatMenu("Translate Messages")
        XCTAssertTrue(translated.firstMatch.waitForNonExistence(timeout: 5), "this chat shows the originals")
        XCTAssertTrue(app.staticTexts["Korean · Original"].waitForExistence(timeout: 5), "and says so under its name")

        // Kept for the chat: still off after leaving and coming back.
        if app.windows.firstMatch.frame.width < 600 {
            app.navigationBars.buttons.firstMatch.tap()
        }
        app.staticTexts["김민지"].firstMatch.tap()
        XCTAssertTrue(app.staticTexts["Korean · Original"].waitForExistence(timeout: 5))
        XCTAssertFalse(translated.firstMatch.exists)
    }

    @MainActor
    func testReplySuggestionsHideWhileSearching() throws {
        XCUIDevice.shared.orientation = .portrait
        app.launch()
        signInWithTestMode()

        tab("Chats").tap()
        app.staticTexts["Family Group"].firstMatch.tap()
        let input = app.textFields.firstMatch
        XCTAssertTrue(input.waitForExistence(timeout: 10))
        type("Dinner at 7?\n", into: input)

        let suggestions = app.descendants(matching: .any)["Suggested replies"].firstMatch
        guard suggestions.waitForExistence(timeout: 90) else {
            throw XCTSkip("No reply suggestions: they need Apple Intelligence")
        }
        // The results may not include the message the suggestions answer. On iPad the chat
        // list's search field is on screen too.
        chooseFromChatMenu("Search")
        let search = app.searchFields.matching(NSPredicate(format: "placeholderValue == %@ OR label == %@", "Search conversation", "Search conversation")).firstMatch
        XCTAssertTrue(search.waitForExistence(timeout: 5))
        search.tap()
        search.typeText("dinner")
        XCTAssertTrue(suggestions.waitForNonExistence(timeout: 5), "searching hides the suggestions")
    }

    /// Opens the translated group chat, whose bubbles grow as each translation arrives.
    private func openTranslatedGroupChat(_ orientation: UIDeviceOrientation) {
        XCUIDevice.shared.orientation = orientation
        app.launchArguments += ["-translationEnabled", "YES"]
        app.launch()
        signInWithTestMode()
        tab("Chats").tap()
        app.staticTexts["Study Group"].firstMatch.tap()
    }

    private func message(containing text: String) -> XCUIElement {
        app.descendants(matching: .any)
            .matching(NSPredicate(format: "identifier BEGINSWITH 'message_' AND label CONTAINS %@", text))
            .firstMatch
    }

    /// The reply suggestions, once they have arrived and the chat has settled around them.
    private func waitForReplySuggestions() throws -> XCUIElement {
        let suggestions = app.descendants(matching: .any)["Suggested replies"].firstMatch
        guard suggestions.waitForExistence(timeout: 90) else {
            throw XCTSkip("No reply suggestions: they need Apple Intelligence")
        }
        sleep(2)
        return suggestions
    }

    @MainActor
    func testNewestMessageStaysInViewAsTranslationsAndSuggestionsArrive() throws {
        // Upright the chat first fits the screen and then outgrows it; sideways it never fits.
        for orientation in [UIDeviceOrientation.portrait, .landscapeLeft] {
            openTranslatedGroupChat(orientation)
            let suggestions = try waitForReplySuggestions()
            let last = message(containing: "café para todos")
            XCTAssertTrue(last.exists)
            XCTAssertLessThanOrEqual(last.frame.maxY, suggestions.frame.minY + 1, "the newest message ends above the suggestions")
            app.terminate()
        }
        XCUIDevice.shared.orientation = .portrait
    }

    @MainActor
    func testNewestMessageStaysInViewAfterScrollingToTheEnd() throws {
        // Long enough to scroll first, however quickly the model answers.
        app.launchArguments += ["-UITestingReplySuggestionDelay", "10"]
        openTranslatedGroupChat(.landscapeLeft)
        let last = message(containing: "café para todos")
        XCTAssertTrue(last.waitForExistence(timeout: 5))
        // A reader who scrolls and stops at the end is still reading the newest message.
        app.scrollViews["messagesScrollView"].firstMatch.swipeUp()
        XCTAssertFalse(app.descendants(matching: .any)["Suggested replies"].firstMatch.exists, "the user scrolls before the suggestions arrive")

        let suggestions = try waitForReplySuggestions()
        XCTAssertLessThanOrEqual(last.frame.maxY, suggestions.frame.minY + 1, "the newest message ends above the suggestions")
        XCUIDevice.shared.orientation = .portrait
    }

    @MainActor
    func testReadingOlderMessagesIsNotInterruptedBySuggestions() throws {
        // Long enough to scroll up first, however quickly the model answers.
        // Large text, so the chat is longer than an iPad's screen too: one that fits has no older
        // messages to scroll up to.
        app.launchArguments += ["-UITestingReplySuggestionDelay", "10", "-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryXXXL"]
        openTranslatedGroupChat(.landscapeLeft)
        let first = message(containing: "来週の勉強会")
        let list = app.scrollViews["messagesScrollView"].firstMatch
        XCTAssertTrue(list.waitForExistence(timeout: 5))
        list.swipeDown(velocity: .fast)
        let suggestions = app.descendants(matching: .any)["Suggested replies"].firstMatch
        XCTAssertFalse(suggestions.exists, "the user scrolls up before the suggestions arrive")
        let last = message(containing: "café para todos")
        let field = app.textFields["messageField"].firstMatch
        XCTAssertTrue(!last.exists || last.frame.maxY > field.frame.maxY, "the newest message is out of sight by then")

        let arrived = try waitForReplySuggestions()
        XCTAssertTrue(first.exists)
        XCTAssertGreaterThan(first.frame.maxY, 0, "the chat stays at the older messages")
        XCTAssertLessThan(first.frame.minY, arrived.frame.minY)
        XCTAssertTrue(!last.exists || last.frame.maxY > arrived.frame.minY, "the chat did not jump to the end")
        XCUIDevice.shared.orientation = .portrait
    }

    @MainActor
    func testWideWindowShowsChatListBesideConversation() throws {
        // A regular-width window (iPad, iPhone Duo's inner display) keeps the chat list on
        // screen next to the open conversation; compact windows push instead, which the
        // other tests cover.
        // Judged by the window, not the device: an unfolded iPhone Duo counts, a phone doesn't.
        XCUIDevice.shared.orientation = .portrait
        app.launch()
        try XCTSkipUnless(app.windows.firstMatch.frame.width >= 600, "needs a regular-width window")
        signInWithTestMode()

        tab("Chats").tap()
        XCTAssertTrue(app.staticTexts["Select a Chat"].waitForExistence(timeout: 5), "no conversation is open yet")

        app.staticTexts["Family Group"].firstMatch.tap()
        XCTAssertTrue(app.navigationBars.staticTexts["Family Group"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.textFields.firstMatch.exists, "the conversation is open")
        let otherRoom = app.staticTexts["Study Group"].firstMatch
        XCTAssertTrue(otherRoom.isHittable, "the list stays on screen beside it")

        otherRoom.tap()
        XCTAssertTrue(app.navigationBars.staticTexts["Study Group"].waitForExistence(timeout: 5), "picking another room switches the conversation")
        XCTAssertFalse(app.staticTexts["Select a Chat"].exists)
    }

    @MainActor
    func testWideWindowShowsFriendsAndSettingsInTwoColumns() throws {
        // Like the Chats tab: in a regular-width window the list stays beside what it opened.
        XCUIDevice.shared.orientation = .portrait
        app.launch()
        try XCTSkipUnless(app.windows.firstMatch.frame.width >= 600, "needs a regular-width window")
        signInWithTestMode()

        tab("Friends").tap()
        XCTAssertTrue(app.staticTexts["Select a Friend"].waitForExistence(timeout: 5), "no profile is open yet")
        app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "강민재")).firstMatch.tap()
        XCTAssertTrue(app.buttons["Start Chat"].waitForExistence(timeout: 5), "the profile opens beside the list")
        XCTAssertTrue(app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "권도윤")).firstMatch.isHittable,
                      "the list stays on screen")
        // Blocked from the open profile, the friend leaves the list and the column empties.
        app.buttons["Block"].firstMatch.tap()
        let confirmBlock = app.alerts.buttons["Block"]
        XCTAssertTrue(confirmBlock.waitForExistence(timeout: 5))
        confirmBlock.tap()
        XCTAssertTrue(app.staticTexts["Select a Friend"].waitForExistence(timeout: 5), "no stale profile is left open")

        tab("Settings").tap()
        XCTAssertTrue(app.staticTexts["Select a Setting"].waitForExistence(timeout: 5), "no page is open yet")
        app.buttons["Language"].firstMatch.tap()
        XCTAssertTrue(app.navigationBars["Language"].waitForExistence(timeout: 5), "the page opens beside the list")
        XCTAssertTrue(app.buttons["Help"].firstMatch.isHittable, "the list stays on screen")
    }

    @MainActor
    func testMeetingNotesShowProgressUntilTheNotesAreWritten() throws {
        XCUIDevice.shared.orientation = .portrait
        app.launch()
        signInWithTestMode()

        tab("Chats").tap()
        app.staticTexts["Family Group"].firstMatch.tap()
        let input = app.textFields.firstMatch
        XCTAssertTrue(input.waitForExistence(timeout: 10))
        input.tap()
        // A task with a date: the notes have something in them with or without Apple Intelligence.
        input.typeText("I'll bring the cake on Saturday at 6 PM.\n")
        // Wait for the other side's answer, so nothing else redraws the chat while the notes open.
        // The sample chat already has messages; the answer is the one after the user's.
        let messages = app.descendants(matching: .any).matching(NSPredicate(format: "identifier BEGINSWITH 'message_'"))
        let sent = XCTNSPredicateExpectation(predicate: NSPredicate(format: "count >= 5"), object: messages)
        XCTAssertEqual(XCTWaiter.wait(for: [sent], timeout: 10), .completed, "the message is sent")
        let answered = XCTNSPredicateExpectation(predicate: NSPredicate(format: "count >= 6"), object: messages)
        XCTAssertEqual(XCTWaiter.wait(for: [answered], timeout: 90), .completed, "the other side answers")

        app.buttons["More options"].firstMatch.tap()
        let menuItem = app.buttons["Meeting Notes"].firstMatch
        XCTAssertTrue(menuItem.waitForExistence(timeout: 5))
        menuItem.tap()

        // From the moment the sheet opens it says the notes are being written; it used to open
        // on "Nothing to note yet" and keep that until something else redrew the chat.
        let writing = app.staticTexts["Writing meeting notes..."]
        let nothingToNote = app.staticTexts["Nothing to note yet"]
        let actionItems = app.staticTexts["Action Items"]
        XCTAssertTrue(writing.waitForExistence(timeout: 2) || actionItems.exists, "the sheet shows the notes are on their way")
        XCTAssertFalse(nothingToNote.exists)
        XCTAssertTrue(actionItems.waitForExistence(timeout: 120), "the notes replace the progress")
        XCTAssertFalse(nothingToNote.exists)
    }

    // MARK: - Accounts, sharing and blocking

    /// Fills the sign-up form and waits for the tabs of the new account.
    private func signUp(_ username: String) {
        app.buttons.matching(NSPredicate(format: "label CONTAINS 'Sign Up'")).firstMatch.tap()
        let fields = [("Username", username), ("Display Name", username), ("Email", "\(username)@example.com")]
        for (field, text) in fields {
            let element = app.textFields[field].firstMatch
            XCTAssertTrue(element.waitForExistence(timeout: 5), "the form asks for \(field)")
            element.tap()
            element.typeText(text)
        }
        for field in ["Password", "Confirm Password"] {
            let element = app.secureTextFields[field].firstMatch
            let password = "secret-pass-1"
            // Moving on while the keyboard still changes to the secure one drops what is left to
            // type, so the field is checked first. Typing into it again replaces what it has.
            for _ in 0..<3 where (element.value as? String)?.count != password.count {
                element.tap()
                // The system may offer a strong password in place of the keyboard.
                let offer = app.buttons["Fill Strong Password"].firstMatch
                if offer.waitForExistence(timeout: 2) { app.buttons["Close"].firstMatch.tap() }
                XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 5))
                element.typeText(password)
                let filled = NSPredicate(format: "value.length == %d", password.count)
                _ = XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: filled, object: element)], timeout: 3)
            }
            XCTAssertEqual((element.value as? String)?.count, password.count, "\(field) is filled in")
        }
        app.typeText("\n")
        tapAwayFromText(app.buttons["Sign Up"].firstMatch)
        XCTAssertTrue(tab("Friends").waitForExistence(timeout: 20), "the account is made and signed in")
    }

    /// Taps a wide button near its left end, clear of its title.
    private func tapAwayFromText(_ button: XCUIElement) {
        XCTAssertGreaterThan(button.frame.width, 200, "the whole shape is the button, not only its title")
        button.coordinate(withNormalizedOffset: CGVector(dx: 0.1, dy: 0.5)).tap()
    }

    @MainActor
    func testAnotherAccountDoesNotSeeTheFirstOnesChats() throws {
        XCUIDevice.shared.orientation = .portrait
        app.launch()
        signInWithTestMode()
        startChatWithKang()
        XCTAssertTrue(app.navigationBars.staticTexts["강민재"].waitForExistence(timeout: 10))
        if app.windows.firstMatch.frame.width < 600 { app.navigationBars.buttons.firstMatch.tap() }
        XCTAssertTrue(app.cells.staticTexts["강민재"].firstMatch.waitForExistence(timeout: 5))

        tab("Settings").tap()
        app.buttons["Sign Out"].firstMatch.tap()
        app.alerts.buttons["Sign Out"].tap()
        XCTAssertTrue(app.buttons["testModeButton"].waitForExistence(timeout: 10))
        signUp("jordan")

        tab("Chats").tap()
        XCTAssertTrue(app.cells.staticTexts["Family Group"].firstMatch.waitForExistence(timeout: 5), "with sample chats of its own")
        XCTAssertFalse(app.cells.staticTexts["강민재"].exists, "the first account's chat stays with it")
    }

    @MainActor
    func testSharingAProfileOpensTheShareSheet() throws {
        XCUIDevice.shared.orientation = .portrait
        app.launch()
        signInWithTestMode()
        tab("Friends").tap()
        app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "강민재")).firstMatch.tap()
        XCTAssertTrue(app.buttons["Start Chat"].waitForExistence(timeout: 5))

        // Beside the list on a wide screen, whose own menu has the same name and comes first.
        let menus = app.buttons.matching(NSPredicate(format: "label == 'More options'"))
        menus.element(boundBy: menus.count - 1).tap()
        let share = app.buttons["Share Profile"].firstMatch
        XCTAssertTrue(share.waitForExistence(timeout: 5))
        share.tap()

        XCTAssertTrue(app.otherElements["ActivityListView"].firstMatch.waitForExistence(timeout: 10), "the share sheet opens")
        XCTAssertEqual(app.state, .runningForeground)
    }

    @MainActor
    func testABlockedPersonDoesNotAnswer() throws {
        XCUIDevice.shared.orientation = .portrait
        app.launch()
        signInWithTestMode()
        tab("Chats").tap()
        app.staticTexts["김민지"].firstMatch.tap()
        let theirs = app.descendants(matching: .any)
            .matching(NSPredicate(format: "identifier BEGINSWITH 'message_' AND NOT label BEGINSWITH 'Me'"))
            .firstMatch
        XCTAssertTrue(theirs.waitForExistence(timeout: 10))
        theirs.staticTexts.element(boundBy: 1).press(forDuration: 1.2)
        let block = app.buttons["Block"].firstMatch
        XCTAssertTrue(block.waitForExistence(timeout: 5))
        block.tap()
        let alert = app.alerts["Block"]
        XCTAssertTrue(alert.staticTexts["Block 김민지? Blocked friends can no longer send you messages."].waitForExistence(timeout: 5), "it asks first")
        alert.buttons["Block"].tap()

        let messages = app.descendants(matching: .any).matching(NSPredicate(format: "identifier BEGINSWITH 'message_'"))
        let before = messages.count
        let input = app.textFields.firstMatch
        type("hello?\n", into: input)
        // Longer than an answer takes to write.
        sleep(12)
        XCTAssertEqual(messages.count, before + 1, "only the user's own message was added")

        chooseFromChatMenu("Unblock")
        app.buttons["More options"].firstMatch.tap()
        XCTAssertTrue(app.buttons["Bookmarks"].firstMatch.waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["Unblock"].exists)
    }

    @MainActor
    func testAnAnswerAfterLeavingTheChatIsUnread() throws {
        XCUIDevice.shared.orientation = .portrait
        app.launch()
        signInWithTestMode()
        startChatWithKang()
        let input = app.textFields.firstMatch
        XCTAssertTrue(input.waitForExistence(timeout: 10))
        type("hi\n", into: input)
        // A regular-width window shows the list beside the chat; there, another tab covers both.
        if app.windows.firstMatch.frame.width < 600 { app.navigationBars.buttons.firstMatch.tap() }
        tab("Friends").tap()
        sleep(20)
        tab("Chats").tap()
        let unread = app.cells.containing(NSPredicate(format: "label CONTAINS '강민재' AND label CONTAINS '1 unread'")).firstMatch
        if app.windows.firstMatch.frame.width < 600 {
            XCTAssertTrue(unread.waitForExistence(timeout: 10), "the chat list counts the answer")
        }
    }

    @MainActor
    func testReactionsAndRepliesShowOnTheirMessages() throws {
        XCUIDevice.shared.orientation = .portrait
        app.launch()
        // Without a client ID, signing in with Google could only fail.
        XCTAssertTrue(app.buttons["Sign in with Apple"].waitForExistence(timeout: 10))
        XCTAssertFalse(app.buttons["Sign in with Google"].exists)
        signInWithTestMode()
        tab("Chats").tap()
        app.staticTexts["Family Group"].firstMatch.tap()
        sendAndWaitForTheAnswer("dinner at seven")
        let mine = message(containing: "dinner at seven")

        // A reaction shows under the bubble and is read out with the message.
        mine.staticTexts["dinner at seven"].press(forDuration: 1.2)
        let addReaction = app.buttons["Add Reaction"].firstMatch
        XCTAssertTrue(addReaction.waitForExistence(timeout: 5))
        addReaction.tap()
        let heart = app.buttons["Reaction: ❤️"].firstMatch
        XCTAssertTrue(heart.waitForExistence(timeout: 5))
        heart.tap()
        let chip = app.buttons["Remove reaction ❤️"].firstMatch
        XCTAssertTrue(chip.waitForExistence(timeout: 5), "the reaction shows on the message")
        XCTAssertTrue(message(containing: "Reaction: ❤️").exists)

        // A reply carries what it answers.
        mine.staticTexts["dinner at seven"].press(forDuration: 1.2)
        let reply = app.buttons["Reply"].firstMatch
        XCTAssertTrue(reply.waitForExistence(timeout: 5))
        reply.tap()
        XCTAssertTrue(app.staticTexts["Replying to Me"].waitForExistence(timeout: 5))
        sendAndWaitForTheAnswer("make it eight")
        let answer = message(containing: "make it eight")
        XCTAssertTrue(answer.label.contains("Replying to Me, dinner at seven"), answer.label)
        XCTAssertTrue(answer.staticTexts["dinner at seven"].exists, "the bubble quotes the message")

        // Tapping the reader's own reaction takes it back.
        chip.tap()
        XCTAssertTrue(chip.waitForNonExistence(timeout: 5))
    }

    @MainActor
    func testLaunchPerformance() throws {
        // This measures how long it takes to launch your application.
        measure(metrics: [XCTApplicationLaunchMetric()]) {
            app.launch()
        }
    }
}
