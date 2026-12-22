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

/// The outcome of turning on something with a limit: applied (including when it was already
/// so), or refused because the limit is reached and nothing was changed. Turning it off is
/// always applied.
nonisolated enum LimitedChange: Equatable, Sendable {
    case applied
    case limitReached
}
