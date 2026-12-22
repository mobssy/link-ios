//
//  OpenChats.swift
//  TalkMVP
//
//  Which chats have their screen open, so what arrives for a chat reaches it or counts as unread
//  Copyright © 2025–2026 David Song. All rights reserved.
//

import Foundation

/// A chat with its screen open: beside or under another screen, or in front of the user.
@MainActor
protocol OpenChat: AnyObject {
    var roomID: UUID { get }
    /// Whether the user is looking at it; false while another tab covers it.
    var isOnScreen: Bool { get }
    /// Shows a message the other side sent.
    func receive(_ message: Message)
    /// Shows scheduled messages that have just gone out, and has the other side answer them.
    func showSent(_ scheduled: [Message])
}

/// Every open chat. A reply takes a few seconds, and by then the user may have left the chat,
/// or left and come back to it; asking here finds the screen that shows the chat now.
@MainActor
final class OpenChats {
    static let shared = OpenChats()

    private struct Entry {
        weak var chat: (any OpenChat)?
    }

    private var entries: [Entry] = []

    func register(_ chat: any OpenChat) {
        entries.removeAll { $0.chat == nil }
        entries.append(Entry(chat: chat))
    }

    func chats(for roomID: UUID) -> [any OpenChat] {
        entries.compactMap(\.chat).filter { $0.roomID == roomID }
    }

    func isBeingRead(_ roomID: UUID) -> Bool {
        chats(for: roomID).contains(where: \.isOnScreen)
    }
}
