//
//  AutoResponseService.swift
//  TalkMVP
//  Copyright © 2025–2026 David Song. All rights reserved.
//

import Foundation
import SwiftData

/// Produces the simulated reply from the other side of a conversation.
@MainActor
protocol AutoResponding {
    /// Has the other side answer. The reply is saved, shown in the chat if it is open, and
    /// counted as unread if the user isn't looking at it.
    func generateResponse(for chatRoom: ChatRoom, onTypingChange: @escaping (Bool) -> Void) async throws
}

@MainActor
final class AutoResponseService: AutoResponding {
    /// How long the other side takes, in seconds.
    nonisolated struct Pacing: Sendable {
        /// Before they start typing, as if reading the message.
        var reading: ClosedRange<Double>
        /// The least time "typing…" shows, even when the reply is ready sooner.
        var minimumTyping: ClosedRange<Double>

        static let natural = Pacing(reading: 1.2...2.7, minimumTyping: 0.9...2.1)
        static let immediate = Pacing(reading: 0...0, minimumTyping: 0...0)
    }

    private let messageRepository: MessageRepositoryProtocol
    private let chatRoomRepository: ChatRoomRepositoryProtocol
    /// Tried in order; the first reply written is sent.
    private let writers: [any ReplyWriting]
    private let pacing: Pacing
    /// Picks which member of a group chat answers.
    private let pickMember: ([String]) -> String?
    /// The language a member writes in, when it isn't the chat's.
    private let memberLanguage: (String) -> String?
    /// Whether the chat's owner has blocked someone, by name. Blocked people don't write.
    private let isBlocked: (String, ChatRoom) -> Bool
    private let openChats: OpenChats
    /// How many recent messages the writers see.
    private let historyLimit = 12

    init(
        messageRepository: MessageRepositoryProtocol,
        chatRoomRepository: ChatRoomRepositoryProtocol,
        writers: [any ReplyWriting] = [OnDeviceReplyWriter(), CannedReplyWriter()],
        pacing: Pacing = .natural,
        pickMember: @escaping ([String]) -> String? = { $0.randomElement() },
        memberLanguage: @escaping (String) -> String? = { _ in nil },
        isBlocked: @escaping (String, ChatRoom) -> Bool = { _, _ in false },
        openChats: OpenChats? = nil
    ) {
        self.messageRepository = messageRepository
        self.chatRoomRepository = chatRoomRepository
        self.writers = writers
        self.pacing = pacing
        self.pickMember = pickMember
        self.memberLanguage = memberLanguage
        self.isBlocked = isBlocked
        self.openChats = openChats ?? .shared
    }

    /// The one the app uses, on its own store.
    static func standard(modelContext: ModelContext) -> AutoResponseService {
        let blockList = BlockList(friendships: LocalFriendshipRepository(modelContext: modelContext))
        return AutoResponseService(
            messageRepository: LocalMessageRepository(modelContext: modelContext),
            chatRoomRepository: LocalChatRoomRepository(modelContext: modelContext),
            memberLanguage: TestData.language(of:),
            isBlocked: blockList.isBlocked(_:in:)
        )
    }

    func generateResponse(for chatRoom: ChatRoom, onTypingChange: @escaping (Bool) -> Void) async throws {
        let roomID = chatRoom.id
        try await Task.sleep(for: .seconds(Double.random(in: pacing.reading)))
        // The chat can be deleted while the other side is "reading" or "typing".
        guard try await chatRoomRepository.fetchChatRoom(by: roomID) != nil,
              let sender = chatRoom.otherSideSender(excluding: { isBlocked($0, chatRoom) }, pickingFrom: pickMember) else { return }
        let conversation = SummaryMessage.conversation(
            try await messageRepository.fetchMessages(for: roomID.uuidString, limit: historyLimit, before: nil)
        )

        // "Typing…" covers the time the reply actually takes to write.
        onTypingChange(true)
        let typingStarted = ContinuousClock.now
        let text = await reply(to: conversation, as: sender, language: memberLanguage(sender))
        let typingLeft = Duration.seconds(Double.random(in: pacing.minimumTyping)) - (ContinuousClock.now - typingStarted)
        do {
            if typingLeft > .zero { try await Task.sleep(for: typingLeft) }
        } catch {
            onTypingChange(false)
            throw error
        }
        onTypingChange(false)
        guard try await chatRoomRepository.fetchChatRoom(by: roomID) != nil, !isBlocked(sender, chatRoom) else { return }

        let response = Message(
            text: text,
            isFromCurrentUser: false,
            sender: sender,
            chatRoomId: roomID.uuidString
        )
        response.applyOptions(of: chatRoom)

        try await messageRepository.saveMessage(response)
        try await chatRoomRepository.updateChatRoom(chatRoom, lastMessage: text, timestamp: Date())
        if !openChats.isBeingRead(roomID) {
            try await chatRoomRepository.updateUnreadCount(for: roomID, count: chatRoom.unreadCount + 1)
        }
        openChats.chats(for: roomID).forEach { $0.receive(response) }
    }

    private func reply(to conversation: [SummaryMessage], as partner: String, language: String?) async -> String {
        for writer in writers {
            if let text = await writer.reply(to: conversation, as: partner, language: language) { return text }
        }
        return "👍"
    }
}
