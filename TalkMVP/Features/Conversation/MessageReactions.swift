//
//  MessageReactions.swift
//  TalkMVP
//
//  The reactions under a message's bubble
//  Copyright © 2025–2026 David Song. All rights reserved.
//

import SwiftUI

/// One emoji on a message: how many people picked it, and whether the reader did.
nonisolated struct MessageReaction: Identifiable, Equatable {
    /// The emoji offered, in the order the picker shows them.
    static let choices = ["👍", "❤️", "😂", "😮", "😢", "😡", "👏", "🎉"]

    let emoji: String
    let count: Int
    let isMine: Bool

    var id: String { emoji }

    /// A message's reactions in the picker's order, so they keep their places as more are added.
    static func list(_ reactions: [String: [String]], readBy userID: String?) -> [MessageReaction] {
        reactions
            .filter { !$0.value.isEmpty }
            .map { emoji, users in
                MessageReaction(emoji: emoji, count: users.count, isMine: userID.map(users.contains) ?? false)
            }
            .sorted { place(of: $0.emoji) < place(of: $1.emoji) }
    }

    private static func place(of emoji: String) -> (Int, String) {
        (choices.firstIndex(of: emoji) ?? choices.count, emoji)
    }
}

/// The reactions as pills, the reader's own in the brand color. Tapping one adds the reader's
/// or takes it back.
struct MessageReactionsView: View {
    let reactions: [MessageReaction]
    /// The edge the bubble above is on.
    var alignment: HorizontalAlignment = .leading
    let onTap: (String) -> Void

    @Environment(LanguageManager.self) private var languageManager
    @Environment(\.prefersHighContrast) private var highContrast

    var body: some View {
        WrappingRow(alignment: alignment) {
            ForEach(reactions) { reaction in
                Button { onTap(reaction.emoji) } label: {
                    HStack(spacing: 4) {
                        Text(reaction.emoji)
                        if reaction.count > 1 {
                            Text(reaction.count, format: .number)
                                .monospacedDigit()
                        }
                    }
                    .font(.subheadline)
                    .foregroundStyle(reaction.isMine ? Color.onOwnBubble(highContrast: highContrast) : .primary)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6)
                    .background(
                        reaction.isMine
                            ? Color.ownBubble(highContrast: highContrast)
                            : Color.incomingBubble(highContrast: highContrast),
                        in: .capsule
                    )
                }
                .buttonStyle(.plain)
                .minimumHitTarget(visibleSize: 32)
                .accessibilityLabel(
                    reaction.isMine
                        ? languageManager.string("Remove reaction \(reaction.emoji)")
                        : languageManager.string("Reaction: \(reaction.emoji)")
                )
            }
        }
    }
}
