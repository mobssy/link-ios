//
//  ScheduledMessageSender.swift
//  TalkMVP
//
//  Sends scheduled messages when their time comes, whichever screen is open
//  Copyright © 2025–2026 David Song. All rights reserved.
//

import Foundation
import SwiftData
import os

private let scheduleLogger = Logger(subsystem: Bundle.main.bundleIdentifier ?? "TalkMVP", category: "ScheduledMessages")

@MainActor
struct ScheduledMessageSender {
    let messageRepository: MessageRepositoryProtocol
    let chatRoomRepository: ChatRoomRepositoryProtocol
    /// Answers for the other side in a chat whose screen isn't open.
    let autoResponder: AutoResponding
    var openChats: OpenChats = .shared

    static func standard(modelContext: ModelContext) -> ScheduledMessageSender {
        ScheduledMessageSender(
            messageRepository: LocalMessageRepository(modelContext: modelContext),
            chatRoomRepository: LocalChatRoomRepository(modelContext: modelContext),
            autoResponder: AutoResponseService.standard(modelContext: modelContext)
        )
    }

    /// Sends every scheduled message in the user's chats whose time has come, the way a message
    /// typed now is sent: the chat's disappearing timer applies, the chat list preview moves to
    /// it and the other side answers.
    func sendDueMessages(ownedBy userID: String, now: Date = Date()) async {
        do {
            let due = try await messageRepository.fetchDueScheduledMessages(now: now)
            for (roomID, messages) in Dictionary(grouping: due, by: \.chatRoomId) {
                guard let roomID = UUID(uuidString: roomID),
                      let room = try await chatRoomRepository.fetchChatRoom(by: roomID),
                      room.ownerUserId == userID else { continue }
                try await send(messages, in: room, now: now)
            }
        } catch {
            scheduleLogger.error("Failed to send scheduled messages: \(error.localizedDescription, privacy: .public)")
        }
    }

    private func send(_ messages: [Message], in room: ChatRoom, now: Date) async throws {
        // A moment apart, so several due at once keep the order they were scheduled for.
        let inOrder = messages.sorted { ($0.scheduledFor ?? now) < ($1.scheduledFor ?? now) }
        for (index, message) in inOrder.enumerated() {
            message.isPendingScheduled = false
            message.scheduledFor = nil
            message.timestamp = now.addingTimeInterval(Double(index) / 1000)
            message.applyOptions(of: room)
            try await messageRepository.updateMessage(message)
        }
        try await chatRoomRepository.refreshPreview(of: room)

        let open = openChats.chats(for: room.id)
        guard open.isEmpty else {
            open.forEach { $0.showSent(inOrder) }
            return
        }
        // Not waited for: the reply takes seconds and other chats may have messages due.
        let responder = autoResponder
        Task {
            do {
                try await responder.generateResponse(for: room, onTypingChange: { _ in })
            } catch {
                scheduleLogger.error("Auto response failed: \(error.localizedDescription, privacy: .public)")
            }
        }
    }
}
