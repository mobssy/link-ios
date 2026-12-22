//
//  MessageRepository.swift
//  TalkMVP
//
//  Repository pattern for Message data access
//  Copyright © 2025–2026 David Song. All rights reserved.
//

import Foundation
import SwiftData
import os

private let repoLogger = Logger(subsystem: Bundle.main.bundleIdentifier ?? "TalkMVP", category: "MessageRepository")

/// Protocol defining message data operations
/// This abstraction allows easy replacement with Firebase later
protocol MessageRepositoryProtocol {
    /// Fetch a page of messages for a chat room, sorted oldest-first.
    /// - Parameters:
    ///   - chatRoomId: The room to query.
    ///   - limit: Maximum number of messages to return.
    ///   - before: If non-nil, only messages older than this timestamp are returned (enables pagination).
    func fetchMessages(for chatRoomId: String, limit: Int, before: Date?) async throws -> [Message]

    /// Every scheduled message whose time has come, oldest first, in whatever chat it is.
    func fetchDueScheduledMessages(now: Date) async throws -> [Message]

    /// Save a new message
    func saveMessage(_ message: Message) async throws

    /// Update an existing message
    func updateMessage(_ message: Message) async throws

    /// Delete a message, along with its attachment file
    func deleteMessage(_ message: Message) async throws

    /// Delete several messages in one save, along with their attachment files
    func deleteMessages(_ messages: [Message]) async throws

    /// Mark messages as read in a chat room
    func markMessagesAsRead(in chatRoomId: String) async throws

    /// The messages with these ids that still exist, in no particular order
    func fetchMessages(withIDs ids: Set<UUID>) async throws -> [Message]
}

/// SwiftData implementation of MessageRepository
/// This will be replaced with FirebaseMessageRepository later
@MainActor
class LocalMessageRepository: MessageRepositoryProtocol {
    private let modelContext: ModelContext
    private let attachmentFiles: AttachmentFileStoring

    init(modelContext: ModelContext, attachmentFiles: AttachmentFileStoring = DiskAttachmentFileStore()) {
        self.modelContext = modelContext
        self.attachmentFiles = attachmentFiles
    }

    func fetchMessages(for chatRoomId: String, limit: Int, before: Date?) async throws -> [Message] {
        // When `before` is nil we want all messages, so we use distantFuture as the upper bound.
        let cutoff = before ?? Date.distantFuture
        var descriptor = FetchDescriptor<Message>(
            predicate: #Predicate<Message> { message in
                message.chatRoomId == chatRoomId && message.timestamp < cutoff
            },
            // Fetch newest-first so fetchLimit discards the oldest, then we reverse.
            sortBy: [SortDescriptor(\Message.timestamp, order: .reverse)]
        )
        descriptor.fetchLimit = limit

        do {
            let fetched = try modelContext.fetch(descriptor)
            return fetched.reversed() // Return chronological (oldest → newest)
        } catch {
            repoLogger.error("Failed to fetch messages: \(error.localizedDescription, privacy: .public)")
            throw RepositoryError.fetchFailed(error)
        }
    }

    func fetchDueScheduledMessages(now: Date) async throws -> [Message] {
        do {
            let pending = try modelContext.fetch(FetchDescriptor<Message>(
                predicate: #Predicate { $0.isPendingScheduled },
                sortBy: [SortDescriptor(\.timestamp)]
            ))
            return pending.filter { message in message.scheduledFor.map { $0 <= now } ?? false }
        } catch {
            repoLogger.error("Failed to fetch scheduled messages: \(error.localizedDescription, privacy: .public)")
            throw RepositoryError.fetchFailed(error)
        }
    }

    func saveMessage(_ message: Message) async throws {
        do {
            modelContext.insert(message)
            try modelContext.save()
        } catch {
            repoLogger.error("Failed to save message: \(error.localizedDescription, privacy: .public)")
            throw RepositoryError.saveFailed(error)
        }
    }

    func updateMessage(_ message: Message) async throws {
        do {
            try modelContext.save()
        } catch {
            repoLogger.error("Failed to update message: \(error.localizedDescription, privacy: .public)")
            throw RepositoryError.updateFailed(error)
        }
    }

    func deleteMessage(_ message: Message) async throws {
        try await deleteMessages([message])
    }

    func deleteMessages(_ messages: [Message]) async throws {
        guard !messages.isEmpty else { return }
        let filePaths = messages.compactMap(\.fileURL)
        do {
            messages.forEach(modelContext.delete)
            try modelContext.save()
        } catch {
            repoLogger.error("Failed to delete messages: \(error.localizedDescription, privacy: .public)")
            throw RepositoryError.deleteFailed(error)
        }
        // Only once the deletion is saved, so a failed save never leaves a message without its file.
        filePaths.forEach(attachmentFiles.removeFile(atStoredPath:))
    }

    func markMessagesAsRead(in chatRoomId: String) async throws {
        let descriptor = FetchDescriptor<Message>(
            predicate: #Predicate<Message> { message in
                message.chatRoomId == chatRoomId && !message.isFromCurrentUser && !message.isRead
            }
        )
        do {
            let unread = try modelContext.fetch(descriptor)
            guard !unread.isEmpty else { return }
            unread.forEach { $0.isRead = true }
            try modelContext.save()
            repoLogger.info("Marked \(unread.count) messages as read in room \(chatRoomId, privacy: .private)")
        } catch {
            repoLogger.error("Failed to mark messages as read: \(error.localizedDescription, privacy: .public)")
            throw RepositoryError.updateFailed(error)
        }
    }
}

extension LocalMessageRepository {
    func fetchMessages(withIDs ids: Set<UUID>) async throws -> [Message] {
        do {
            return try modelContext.fetch(FetchDescriptor<Message>(predicate: #Predicate { ids.contains($0.id) }))
        } catch {
            repoLogger.error("Failed to fetch messages by id: \(error.localizedDescription, privacy: .public)")
            throw RepositoryError.fetchFailed(error)
        }
    }
}

/// Repository-specific errors
enum RepositoryError: LocalizedError {
    case fetchFailed(Error)
    case saveFailed(Error)
    case updateFailed(Error)
    case deleteFailed(Error)

    var errorDescription: String? {
        switch self {
        case .fetchFailed(let error):
            return "Failed to fetch data: \(error.localizedDescription)"
        case .saveFailed(let error):
            return "Failed to save data: \(error.localizedDescription)"
        case .updateFailed(let error):
            return "Failed to update data: \(error.localizedDescription)"
        case .deleteFailed(let error):
            return "Failed to delete data: \(error.localizedDescription)"
        }
    }
}
