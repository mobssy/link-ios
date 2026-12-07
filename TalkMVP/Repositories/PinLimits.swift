//
//  PinLimits.swift
//  TalkMVP
//  Copyright © 2025–2026 David Song. All rights reserved.
//

import Foundation

/// How many chats can be pinned and how many friends can be favorites. Kept small so the top of
/// each list stays a short, stable set the user can find without looking.
nonisolated enum PinLimits {
    static let chats = 3
    static let favoriteFriends = 3
}

/// The outcome of turning on something with a limit: done, or refused because the limit is
/// reached (and nothing was changed). Turning it off always succeeds.
nonisolated enum LimitedChange: Equatable, Sendable {
    case changed
    case limitReached
}

/// The order of the chat list: pinned chats first, in the order they were pinned, so they keep
/// their places as messages arrive; then every other chat, most recent first.
@MainActor
enum ChatListOrder {
    static func sorted(_ rooms: [ChatRoom]) -> [ChatRoom] {
        rooms.sorted { a, b in
            switch (a.pinnedAt, b.pinnedAt) {
            case let (pa?, pb?): return pa < pb
            case (.some, nil): return true
            case (nil, .some): return false
            case (nil, nil): return a.timestamp > b.timestamp
            }
        }
    }
}
