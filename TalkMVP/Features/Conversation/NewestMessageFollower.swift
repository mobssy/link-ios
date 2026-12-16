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

/// The measurements that move the end of a conversation when they change.
nonisolated struct ConversationLayout: Equatable {
    let contentHeight: CGFloat
    let containerHeight: CGFloat
    let bottomInset: CGFloat
}

nonisolated extension ConversationLayout {
    init(_ geometry: ScrollGeometry) {
        self.init(
            contentHeight: geometry.contentSize.height,
            containerHeight: geometry.containerSize.height,
            bottomInset: geometry.contentInsets.bottom
        )
    }

    /// How much of the conversation is still below what shows above the message field;
    /// zero or less at the end.
    func distanceToEnd(atOffset offset: CGFloat) -> CGFloat {
        contentHeight + bottomInset - containerHeight - offset
    }
}
