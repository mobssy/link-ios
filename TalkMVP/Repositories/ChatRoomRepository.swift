//
//  ChatRoomRepository.swift
//  TalkMVP
//
//  Repository pattern for ChatRoom data access
//  Copyright © 2025–2026 David Song. All rights reserved.
//

import Foundation
import SwiftData
import os

private let roomRepoLogger = Logger(subsystem: Bundle.main.bundleIdentifier ?? "TalkMVP", category: "ChatRoomRepository")

/// Protocol defining chat room data operations
protocol ChatRoomRepositoryProtocol {
    /// Fetch an account's chat rooms, in the order the chat list shows them (`ChatRoom.listOrder`)
    func fetchChatRooms(ownedBy userId: String) async throws -> [ChatRoom]

    /// Fetch a specific chat room by ID
    func fetchChatRoom(by id: UUID) async throws -> ChatRoom?

    /// Save a new chat room
    func saveChatRoom(_ chatRoom: ChatRoom) async throws

    /// Update chat room's last message and timestamp
    func updateChatRoom(_ chatRoom: ChatRoom, lastMessage: String, timestamp: Date) async throws

    /// Update unread count for a chat room
    func updateUnreadCount(for chatRoomId: UUID, count: Int) async throws

    /// Makes the chat list preview the newest message sent in the room, after one was edited or
    /// deleted; empty when none is left. Messages still scheduled don't count.
    func refreshPreview(of chatRoom: ChatRoom) async throws

    /// `ownerId`'s one-to-one room with `userId`, created and saved the first time it is asked
    /// for, so every way of starting a chat with someone lands in the same conversation.
    func directChatRoom(ownedBy ownerId: String, withUserId userId: String, name: String, email: String?) async throws -> ChatRoom

    /// Delete a chat room together with every message in it
    func deleteChatRoom(_ chatRoom: ChatRoom) async throws

    /// Pins the chat to the top of the list, or unpins it. Pinning beyond `PinLimits.chats`
    /// is refused and changes nothing; pinning a pinned chat keeps its place.
    func setPinned(_ pinned: Bool, of chatRoom: ChatRoom) async throws -> LimitedChange
}

/// SwiftData implementation of ChatRoomRepository
@MainActor
class LocalChatRoomRepository: ChatRoomRepositoryProtocol {
    private let modelContext: ModelContext
    private let attachmentFiles: AttachmentFileStoring

    init(modelContext: ModelContext, attachmentFiles: AttachmentFileStoring = DiskAttachmentFileStore()) {
        self.modelContext = modelContext
        self.attachmentFiles = attachmentFiles
    }

    func fetchChatRooms(ownedBy userId: String) async throws -> [ChatRoom] {
        do {
            return ChatRoom.listOrder(try modelContext.fetch(FetchDescriptor<ChatRoom>(predicate: #Predicate { $0.ownerUserId == userId })))
        } catch {
            roomRepoLogger.error("Failed to fetch chat rooms: \(error.localizedDescription, privacy: .public)")
            throw RepositoryError.fetchFailed(error)
        }
    }

    func fetchChatRoom(by id: UUID) async throws -> ChatRoom? {
        let descriptor = FetchDescriptor<ChatRoom>(
            predicate: #Predicate { $0.id == id }
        )

        do {
            return try modelContext.fetch(descriptor).first
        } catch {
            roomRepoLogger.error("Failed to fetch chat room: \(error.localizedDescription, privacy: .public)")
            throw RepositoryError.fetchFailed(error)
        }
    }

    func saveChatRoom(_ chatRoom: ChatRoom) async throws {
        modelContext.insert(chatRoom)
        try save("save chat room")
    }

    func updateChatRoom(_ chatRoom: ChatRoom, lastMessage: String, timestamp: Date) async throws {
        do {
            chatRoom.lastMessage = lastMessage
            chatRoom.timestamp = timestamp
            try modelContext.save()
        } catch {
            roomRepoLogger.error("Failed to update chat room: \(error.localizedDescription, privacy: .public)")
            throw RepositoryError.updateFailed(error)
        }
    }

    func updateUnreadCount(for chatRoomId: UUID, count: Int) async throws {
        guard let chatRoom = try await fetchChatRoom(by: chatRoomId) else {
            throw RepositoryError.updateFailed(NSError(domain: "ChatRoom not found", code: 404))
        }

        do {
            chatRoom.unreadCount = count
            try modelContext.save()
        } catch {
            roomRepoLogger.error("Failed to update unread count: \(error.localizedDescription, privacy: .public)")
            throw RepositoryError.updateFailed(error)
        }
    }

    func refreshPreview(of chatRoom: ChatRoom) async throws {
        let roomId = chatRoom.id.uuidString
        var newest = FetchDescriptor<Message>(
            predicate: #Predicate { $0.chatRoomId == roomId && !$0.isPendingScheduled },
            sortBy: [SortDescriptor(\.timestamp, order: .reverse)]
        )
        newest.fetchLimit = 1
        let message: Message?
        do {
            message = try modelContext.fetch(newest).first
        } catch {
            roomRepoLogger.error("Failed to look up the newest message: \(error.localizedDescription, privacy: .public)")
            throw RepositoryError.fetchFailed(error)
        }
        try await updateChatRoom(chatRoom, lastMessage: message?.previewText ?? "", timestamp: message?.timestamp ?? chatRoom.timestamp)
    }

    func directChatRoom(ownedBy ownerId: String, withUserId userId: String, name: String, email: String?) async throws -> ChatRoom {
        let otherUserId: String? = userId
        var descriptor = FetchDescriptor<ChatRoom>(
            predicate: #Predicate { $0.ownerUserId == ownerId && $0.otherUserId == otherUserId && !$0.isOrganizationRoom }
        )
        descriptor.fetchLimit = 1
        do {
            if let existing = try modelContext.fetch(descriptor).first {
                return existing
            }
        } catch {
            roomRepoLogger.error("Failed to look up direct chat room: \(error.localizedDescription, privacy: .public)")
            throw RepositoryError.fetchFailed(error)
        }

        let room = ChatRoom(name: name, ownerUserId: ownerId)
        room.otherUserId = userId
        room.otherUserEmail = email
        try await saveChatRoom(room)
        return room
    }

    func setPinned(_ pinned: Bool, of chatRoom: ChatRoom) async throws -> LimitedChange {
        guard pinned != chatRoom.isPinned else { return .applied }
        if pinned {
            let ownerId = chatRoom.ownerUserId
            let pinnedCount = try modelContext.fetchCount(FetchDescriptor<ChatRoom>(predicate: #Predicate { $0.pinnedAt != nil && $0.ownerUserId == ownerId }))
            guard pinnedCount < PinLimits.chats else { return .limitReached }
        }
        chatRoom.pinnedAt = pinned ? Date() : nil
        try save("pin chat room")
        return .applied
    }

    func deleteChatRoom(_ chatRoom: ChatRoom) async throws {
        // Messages belong to a room through `chatRoomId`, not a SwiftData relationship,
        // so they have to be deleted explicitly or they outlive the room.
        let roomId = chatRoom.id.uuidString
        let filePaths: [String]
        do {
            let withFiles = FetchDescriptor<Message>(
                predicate: #Predicate { $0.chatRoomId == roomId && $0.fileURL != nil }
            )
            filePaths = try modelContext.fetch(withFiles).compactMap(\.fileURL)
            try modelContext.delete(model: Message.self, where: #Predicate { $0.chatRoomId == roomId })
            modelContext.delete(chatRoom)
            try modelContext.save()
        } catch {
            roomRepoLogger.error("Failed to delete chat room: \(error.localizedDescription, privacy: .public)")
            throw RepositoryError.deleteFailed(error)
        }
        filePaths.forEach(attachmentFiles.removeFile(atStoredPath:))
    }

    private func save(_ action: String) throws {
        do {
            try modelContext.save()
        } catch {
            roomRepoLogger.error("Failed to \(action, privacy: .public): \(error.localizedDescription, privacy: .public)")
            throw RepositoryError.saveFailed(error)
        }
    }
}
