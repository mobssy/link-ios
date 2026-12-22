//
//  NewestMessageFollower.swift
//  TalkMVP
//  Copyright © 2025–2026 David Song. All rights reserved.
//

import SwiftUI

/// Decides whether a conversation keeps its newest message in view while its layout changes:
/// a translation arriving, the reply suggestions appearing above the message field.
struct NewestMessageFollower: Equatable {
    /// How far from the end still counts as reading the newest message.
    static let tolerance: CGFloat = 40

    /// True while the newest message is what the user is looking at. A chat opens there.
    private(set) var isFollowing = true

    /// Whether the chat scrolls down now that `new` is its newest message. The user's own message
    /// always shows; one from the other side only when they are at the end already. Older
    /// messages loading above, or the newest one being deleted, moves nothing.
    func shouldShow(_ new: NewestMessage?, after old: NewestMessage?) -> Bool {
        guard let new else { return false }
        guard let old else { return isFollowing }
        guard new.id != old.id, new.timestamp >= old.timestamp else { return false }
        return new.isFromCurrentUser || isFollowing
    }

    /// The user's finger decides: no following during a scroll, and after it only at the end.
    mutating func scrollPhaseChanged(to phase: ScrollPhase, distanceToEnd: CGFloat) {
        switch phase {
        case .tracking, .interacting, .decelerating:
            isFollowing = false
        case .idle:
            isFollowing = distanceToEnd <= Self.tolerance
        case .animating:
            break
        }
    }
}

/// The last message of a chat, as `NewestMessageFollower` compares it with the one before.
struct NewestMessage: Equatable {
    let id: UUID
    let timestamp: Date
    let isFromCurrentUser: Bool
}

/// The measurements that move the end of a conversation when they change.
nonisolated struct ConversationLayout: Equatable {
    let contentHeight: CGFloat
    /// What shows between the bars: the insets are already left out of it.
    let containerHeight: CGFloat
    let topInset: CGFloat
    let bottomInset: CGFloat
}

nonisolated extension ConversationLayout {
    init(_ geometry: ScrollGeometry) {
        self.init(
            contentHeight: geometry.contentSize.height,
            containerHeight: geometry.containerSize.height,
            topInset: geometry.contentInsets.top,
            bottomInset: geometry.contentInsets.bottom
        )
    }

    /// How much of the conversation is still below what shows above the message field;
    /// zero or less at the end. The offset counts from under the top bar, so a chat at its very
    /// top is at minus `topInset`.
    func distanceToEnd(atOffset offset: CGFloat) -> CGFloat {
        contentHeight - containerHeight - topInset - offset
    }
}
