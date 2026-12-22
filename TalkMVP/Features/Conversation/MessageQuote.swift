//
//  MessageQuote.swift
//  TalkMVP
//
//  The message a reply answers, shown inside the reply's bubble and above the message field
//  Copyright © 2025–2026 David Song. All rights reserved.
//

import SwiftUI

/// Who wrote the message being answered, and what it said or, for an attachment, what it is.
nonisolated struct MessageQuote: Equatable {
    let author: String
    let text: String
}

/// The quote at the top of a reply's bubble: a soft bar down its side, the author, and at most
/// two lines of what they wrote. It takes the bubble's own text color.
struct MessageQuoteView: View {
    let quote: MessageQuote

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(quote.author)
                .font(.caption.weight(.semibold))
            Text(quote.text)
                .font(.subheadline)
                .lineLimit(2)
        }
        .multilineTextAlignment(.leading)
        .opacity(0.8)
        .padding(.leading, 11)
        .overlay(alignment: .leading) {
            Capsule()
                .frame(width: 3)
                .opacity(0.7)
        }
    }
}

extension ChatView {
    /// `message` as a reply to it quotes it.
    func quote(of message: Message) -> MessageQuote {
        MessageQuote(
            author: Self.spokenSender(
                isFromCurrentUser: message.isFromCurrentUser, sender: message.sender,
                roomName: chatRoom.name, meLabel: meAsSender
            ),
            text: quotedText(of: message)
        )
    }

    /// What `message` says, in the reader's language where the chat shows it translated.
    private func quotedText(of message: Message) -> String {
        guard message.messageType == .text else { return attachmentLabel(of: message) }
        if translation(for: message) != nil, case .translated(let translated) = translatedTexts[message.id] {
            return translated
        }
        return message.text
    }
}
