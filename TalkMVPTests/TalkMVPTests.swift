//
//  TalkMVPTests.swift
//  TalkMVPTests
//
//  Created by David Song on 9/26/25.
//  Copyright © 2025–2026 David Song. All rights reserved.
//

import CoreLocation
import Testing
import AppIntents
import AVFoundation
import Foundation
import ImageIO
import NaturalLanguage
import SwiftData
import SwiftUI
import UserNotifications
@testable import TalkMVP

/// A throwaway Documents folder, so file-store tests never touch the app's real one.
private func makeTemporaryDocuments() throws -> URL {
    let url = FileManager.default.temporaryDirectory
        .appendingPathComponent("TalkMVPTests-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    return url
}

// MARK: - AttachmentHandler

@Suite("AttachmentHandler")
struct AttachmentHandlerTests {

    @Test("Known extensions map to their expected SF Symbol", arguments: [
        ("pdf", "doc.text.fill"),
        ("doc", "doc.fill"),
        ("docx", "doc.fill"),
        ("txt", "text.justify"),
        ("zip", "doc.zipper"),
        ("rar", "doc.zipper"),
        ("mp3", "music.note"),
        ("wav", "music.note"),
        ("mp4", "video.fill"),
        ("mov", "video.fill")
    ])
    func fileIconKnownExtensions(ext: String, expectedSymbol: String) {
        #expect(AttachmentHandler.fileIcon(for: ext) == expectedSymbol)
    }

    @Test("Unknown extension falls back to the generic document icon")
    func fileIconUnknownExtension() {
        #expect(AttachmentHandler.fileIcon(for: "xyz") == "doc.fill")
        #expect(AttachmentHandler.fileIcon(for: "") == "doc.fill")
    }

    @Test("Extension matching is case-insensitive")
    func fileIconCaseInsensitive() {
        #expect(AttachmentHandler.fileIcon(for: "PDF") == "doc.text.fill")
        #expect(AttachmentHandler.fileIcon(for: "Mp4") == "video.fill")
    }

    @Test("File size formatting never crashes and produces non-empty output")
    func formatFileSizeProducesOutput() {
        #expect(!AttachmentHandler.formatFileSize(0).isEmpty)
        #expect(!AttachmentHandler.formatFileSize(1024).isEmpty)
        #expect(!AttachmentHandler.formatFileSize(5 * 1024 * 1024).isEmpty)
    }

    @Test("Gigabyte-scale sizes are formatted using the GB unit")
    func formatFileSizeGigabyteScale() {
        let result = AttachmentHandler.formatFileSize(2 * 1024 * 1024 * 1024)
        #expect(result.contains("GB"))
    }
}

// MARK: - MessageRepository

@MainActor
@Suite("MessageRepository")
struct MessageRepositoryTests {

    private func makeContext() throws -> ModelContext {
        let container = try ModelContainer(
            for: Message.self, ChatRoom.self,
            configurations: ModelConfiguration(isStoredInMemoryOnly: true)
        )
        return ModelContext(container)
    }

    @Test("Saved messages can be fetched back for their chat room")
    func saveAndFetchMessages() async throws {
        let repo = LocalMessageRepository(modelContext: try makeContext())
        let message = Message(text: "hello", isFromCurrentUser: true, chatRoomId: "room-1")

        try await repo.saveMessage(message)
        let fetched = try await repo.fetchMessages(for: "room-1", limit: 10, before: nil)

        #expect(fetched.count == 1)
        #expect(fetched.first?.text == "hello")
    }

    @Test("Fetch only returns messages for the requested chat room")
    func fetchMessagesScopedToChatRoom() async throws {
        let repo = LocalMessageRepository(modelContext: try makeContext())
        try await repo.saveMessage(Message(text: "in room 1", isFromCurrentUser: true, chatRoomId: "room-1"))
        try await repo.saveMessage(Message(text: "in room 2", isFromCurrentUser: true, chatRoomId: "room-2"))

        let fetched = try await repo.fetchMessages(for: "room-1", limit: 10, before: nil)

        #expect(fetched.count == 1)
        #expect(fetched.first?.text == "in room 1")
    }

    @Test("Fetch returns messages oldest-first and respects the limit")
    func fetchMessagesOrderingAndLimit() async throws {
        let repo = LocalMessageRepository(modelContext: try makeContext())
        let base = Date()
        for i in 0..<5 {
            let message = Message(text: "msg-\(i)", isFromCurrentUser: true, chatRoomId: "room-1")
            message.timestamp = base.addingTimeInterval(TimeInterval(i))
            try await repo.saveMessage(message)
        }

        // Limit to the 3 newest, which should come back oldest-first: msg-2, msg-3, msg-4.
        let fetched = try await repo.fetchMessages(for: "room-1", limit: 3, before: nil)

        #expect(fetched.map(\.text) == ["msg-2", "msg-3", "msg-4"])
    }

    @Test("markMessagesAsRead only marks incoming, unread messages")
    func markMessagesAsReadOnlyAffectsIncomingUnread() async throws {
        let repo = LocalMessageRepository(modelContext: try makeContext())

        let ownMessage = Message(text: "mine", isFromCurrentUser: true, chatRoomId: "room-1")
        let incomingUnread = Message(text: "incoming unread", isFromCurrentUser: false, chatRoomId: "room-1")
        let incomingAlreadyRead = Message(text: "incoming read", isFromCurrentUser: false, chatRoomId: "room-1")
        incomingAlreadyRead.isRead = true

        try await repo.saveMessage(ownMessage)
        try await repo.saveMessage(incomingUnread)
        try await repo.saveMessage(incomingAlreadyRead)

        try await repo.markMessagesAsRead(in: "room-1")

        #expect(ownMessage.isRead == false)
        #expect(incomingUnread.isRead == true)
        #expect(incomingAlreadyRead.isRead == true)
    }

    @Test("Deleting a message removes it from subsequent fetches")
    func deleteMessageRemovesIt() async throws {
        let repo = LocalMessageRepository(modelContext: try makeContext())
        let message = Message(text: "to delete", isFromCurrentUser: true, chatRoomId: "room-1")
        try await repo.saveMessage(message)

        try await repo.deleteMessage(message)
        let fetched = try await repo.fetchMessages(for: "room-1", limit: 10, before: nil)

        #expect(fetched.isEmpty)
    }

    @Test("Deleting a file message also deletes its file on disk")
    func deleteMessageRemovesAttachmentFile() async throws {
        let files = DiskAttachmentFileStore(documentsDirectory: try makeTemporaryDocuments())
        let repo = LocalMessageRepository(modelContext: try makeContext(), attachmentFiles: files)
        let path = try files.save(Data("report".utf8), fileExtension: "pdf")
        let message = Message(fileName: "report", fileExtension: "pdf", fileSize: 6, isFromCurrentUser: true, chatRoomId: "room-1")
        message.fileURL = path
        try await repo.saveMessage(message)

        try await repo.deleteMessage(message)

        #expect(!FileManager.default.fileExists(atPath: path))
    }
}

// MARK: - ChatRoomRepository

@MainActor
@Suite("ChatRoomRepository")
struct ChatRoomRepositoryTests {

    private func makeContext() throws -> ModelContext {
        let container = try ModelContainer(
            for: Message.self, ChatRoom.self,
            configurations: ModelConfiguration(isStoredInMemoryOnly: true)
        )
        return ModelContext(container)
    }

    @Test("An account's chat rooms are fetched newest-first by timestamp")
    func fetchChatRoomsSortedNewestFirst() async throws {
        let repo = LocalChatRoomRepository(modelContext: try makeContext())

        let older = ChatRoom(name: "Older", ownerUserId: "me")
        older.timestamp = Date().addingTimeInterval(-100)
        let newer = ChatRoom(name: "Newer", ownerUserId: "me")
        newer.timestamp = Date()

        try await repo.saveChatRoom(older)
        try await repo.saveChatRoom(newer)
        try await repo.saveChatRoom(ChatRoom(name: "Someone else's", ownerUserId: "other"))

        let rooms = try await repo.fetchChatRooms(ownedBy: "me")

        #expect(rooms.map(\.name) == ["Newer", "Older"])
    }

    @Test("Fetching a chat room by an unknown id returns nil")
    func fetchChatRoomByMissingIdReturnsNil() async throws {
        let repo = LocalChatRoomRepository(modelContext: try makeContext())
        let result = try await repo.fetchChatRoom(by: UUID())
        #expect(result == nil)
    }

    @Test("Updating unread count persists the new value")
    func updateUnreadCountPersists() async throws {
        let repo = LocalChatRoomRepository(modelContext: try makeContext())
        let room = ChatRoom(name: "Test Room")
        try await repo.saveChatRoom(room)

        try await repo.updateUnreadCount(for: room.id, count: 7)

        let fetched = try await repo.fetchChatRoom(by: room.id)
        #expect(fetched?.unreadCount == 7)
    }

    @Test("Updating unread count for a missing room throws")
    func updateUnreadCountMissingRoomThrows() async throws {
        let repo = LocalChatRoomRepository(modelContext: try makeContext())
        await #expect(throws: (any Error).self) {
            try await repo.updateUnreadCount(for: UUID(), count: 1)
        }
    }

    @Test("Updating last message and timestamp persists both fields")
    func updateChatRoomLastMessage() async throws {
        let repo = LocalChatRoomRepository(modelContext: try makeContext())
        let room = ChatRoom(name: "Test Room")
        try await repo.saveChatRoom(room)

        let newTimestamp = Date().addingTimeInterval(60)
        try await repo.updateChatRoom(room, lastMessage: "updated!", timestamp: newTimestamp)

        #expect(room.lastMessage == "updated!")
        #expect(room.timestamp == newTimestamp)
    }

    @Test("Deleting a chat room removes it from subsequent fetches")
    func deleteChatRoomRemovesIt() async throws {
        let repo = LocalChatRoomRepository(modelContext: try makeContext())
        let room = ChatRoom(name: "To Delete", ownerUserId: "me")
        try await repo.saveChatRoom(room)

        try await repo.deleteChatRoom(room)
        let rooms = try await repo.fetchChatRooms(ownedBy: "me")

        #expect(rooms.isEmpty)
    }

    @Test("Starting a chat with someone saves the room once and reuses it afterwards")
    func directChatRoomIsCreatedOnceAndReused() async throws {
        let context = try makeContext()
        let repo = LocalChatRoomRepository(modelContext: context)

        let first = try await repo.directChatRoom(ownedBy: "me", withUserId: "friend-1", name: "Mina", email: "mina@example.com")
        let again = try await repo.directChatRoom(ownedBy: "me", withUserId: "friend-1", name: "Mina", email: "mina@example.com")
        let other = try await repo.directChatRoom(ownedBy: "me", withUserId: "friend-2", name: "Joon", email: nil)

        #expect(first.id == again.id)
        #expect(first.id != other.id)
        #expect(first.name == "Mina")
        #expect(first.otherUserId == "friend-1")
        #expect(first.otherUserEmail == "mina@example.com")
        #expect(try await repo.fetchChatRooms(ownedBy: "me").count == 2)

        let theirs = try await repo.directChatRoom(ownedBy: "other", withUserId: "friend-1", name: "Mina", email: "mina@example.com")
        #expect(theirs.id != first.id, "another account on the device has its own chat with the same person")
    }

    @Test("The preview moves to the newest message that was sent, by kind, and empties with the chat")
    func previewFollowsTheNewestMessage() async throws {
        let context = try makeContext()
        let repo = LocalChatRoomRepository(modelContext: context)
        let room = ChatRoom(name: "Mina")
        try await repo.saveChatRoom(room)
        let photo = Message(imageData: Data([0x01]), isFromCurrentUser: true, chatRoomId: room.id.uuidString)
        photo.timestamp = Date(timeIntervalSince1970: 1_000)
        let scheduled = Message(text: "later", isFromCurrentUser: true, chatRoomId: room.id.uuidString)
        scheduled.isPendingScheduled = true
        context.insert(photo)
        context.insert(scheduled)
        try context.save()

        try await repo.refreshPreview(of: room)
        #expect(room.lastMessage == photo.previewText)
        #expect(room.lastMessage != photo.text, "words, not the camera emoji the message carries")
        #expect(room.timestamp == photo.timestamp)

        context.delete(photo)
        try context.save()
        try await repo.refreshPreview(of: room)
        #expect(room.lastMessage.isEmpty)
        #expect(room.timestamp == Date(timeIntervalSince1970: 1_000), "an emptied chat keeps its place")
    }

    @Test("Deleting a chat room also deletes its messages, and only its messages")
    func deleteChatRoomDeletesItsMessages() async throws {
        let context = try makeContext()
        let repo = LocalChatRoomRepository(modelContext: context)
        let doomed = ChatRoom(name: "To Delete")
        let kept = ChatRoom(name: "Kept")
        try await repo.saveChatRoom(doomed)
        try await repo.saveChatRoom(kept)
        context.insert(Message(text: "a", isFromCurrentUser: true, chatRoomId: doomed.id.uuidString))
        context.insert(Message(text: "b", isFromCurrentUser: false, chatRoomId: doomed.id.uuidString))
        context.insert(Message(text: "keep me", isFromCurrentUser: true, chatRoomId: kept.id.uuidString))
        try context.save()

        try await repo.deleteChatRoom(doomed)

        let remaining = try context.fetch(FetchDescriptor<Message>())
        #expect(remaining.map(\.text) == ["keep me"])
    }

    @Test("Deleting a chat room deletes its messages' files and leaves other rooms' files")
    func deleteChatRoomRemovesItsAttachmentFiles() async throws {
        let context = try makeContext()
        let files = DiskAttachmentFileStore(documentsDirectory: try makeTemporaryDocuments())
        let repo = LocalChatRoomRepository(modelContext: context, attachmentFiles: files)
        let doomed = ChatRoom(name: "To Delete")
        let kept = ChatRoom(name: "Kept")
        try await repo.saveChatRoom(doomed)
        try await repo.saveChatRoom(kept)
        let doomedPath = try files.save(Data("a".utf8), fileExtension: "txt")
        let keptPath = try files.save(Data("b".utf8), fileExtension: "txt")
        for (room, path) in [(doomed, doomedPath), (kept, keptPath)] {
            let message = Message(fileName: "f", fileExtension: "txt", fileSize: 1, isFromCurrentUser: true, chatRoomId: room.id.uuidString)
            message.fileURL = path
            context.insert(message)
        }
        try context.save()

        try await repo.deleteChatRoom(doomed)

        #expect(!FileManager.default.fileExists(atPath: doomedPath))
        #expect(FileManager.default.fileExists(atPath: keptPath))
    }
}

// MARK: - Friendship

@MainActor
@Suite("Friendship")
struct FriendshipTests {
    @Test("The other person is found whichever side sent the request")
    func otherUserIdFromEitherSide() {
        let sent = Friendship(userId: "me", friendId: "them", friendName: "Them", friendEmail: "t@example.com")
        let received = Friendship(userId: "them", friendId: "me", friendName: "Them", friendEmail: "t@example.com")

        received.ownerUserId = "me"

        #expect(sent.isSentRequest && !sent.isReceivedRequest)
        #expect(received.isReceivedRequest && !received.isSentRequest)
        #expect(sent.otherUserId(currentUserId: "me") == "them")
        #expect(received.otherUserId(currentUserId: "me") == "them")
    }
}

// MARK: - DiskAttachmentFileStore

@MainActor
@Suite("DiskAttachmentFileStore")
struct DiskAttachmentFileStoreTests {

    @Test("Saved data is written under Attachments and removed by its stored path")
    func saveThenRemove() throws {
        let documents = try makeTemporaryDocuments()
        let store = DiskAttachmentFileStore(documentsDirectory: documents)

        let path = try store.save(Data("hello".utf8), fileExtension: "txt")

        #expect(path.hasPrefix(documents.appendingPathComponent("Attachments").path))
        #expect(FileManager.default.contents(atPath: path) == Data("hello".utf8))
        store.removeFile(atStoredPath: path)
        #expect(!FileManager.default.fileExists(atPath: path))
    }

    @Test("A path saved under an old app container still finds the file by name")
    func removeFileWithStaleContainerPath() throws {
        let store = DiskAttachmentFileStore(documentsDirectory: try makeTemporaryDocuments())
        let path = try store.save(Data("x".utf8), fileExtension: "txt")
        let name = (path as NSString).lastPathComponent
        let stale = "/var/mobile/Containers/Data/Application/OLD-CONTAINER/Documents/Attachments/\(name)"

        store.removeFile(atStoredPath: stale)

        #expect(!FileManager.default.fileExists(atPath: path))
    }

    @Test("A stored path resolves to the file wherever it lives, or nil once it is gone")
    func urlForStoredPath() throws {
        let documents = try makeTemporaryDocuments()
        let store = DiskAttachmentFileStore(documentsDirectory: documents)
        let current = try store.save(Data("x".utf8), fileExtension: "txt")
        let legacy = documents.appendingPathComponent("\(UUID().uuidString).pdf")
        try Data("old".utf8).write(to: legacy)

        #expect(store.url(forStoredPath: "/old/container/\((current as NSString).lastPathComponent)")?.path == current)
        #expect(store.url(forStoredPath: legacy.path)?.path == legacy.path)
        #expect(store.url(forStoredPath: "/nowhere/\(UUID().uuidString).txt") == nil)
    }

    @Test("Files earlier builds wrote straight into Documents are removed too")
    func removeLegacyFile() throws {
        let documents = try makeTemporaryDocuments()
        let store = DiskAttachmentFileStore(documentsDirectory: documents)
        let legacy = documents.appendingPathComponent("\(UUID().uuidString).pdf")
        try Data("old".utf8).write(to: legacy)

        store.removeFile(atStoredPath: legacy.path)

        #expect(!FileManager.default.fileExists(atPath: legacy.path))
    }

    @Test("Sweeping keeps referenced files and unrelated Documents files, removes the rest")
    func removeUnreferencedFiles() throws {
        let documents = try makeTemporaryDocuments()
        let store = DiskAttachmentFileStore(documentsDirectory: documents)
        let referenced = try store.save(Data("keep".utf8), fileExtension: "txt")
        let unreferenced = try store.save(Data("drop".utf8), fileExtension: "txt")
        let legacyUnreferenced = documents.appendingPathComponent("\(UUID().uuidString).pdf")
        try Data("old".utf8).write(to: legacyUnreferenced)
        let unrelated = documents.appendingPathComponent("notes.txt")
        try Data("not an attachment".utf8).write(to: unrelated)

        let removed = store.removeFiles(keeping: [referenced])

        #expect(removed == 2)
        #expect(FileManager.default.fileExists(atPath: referenced))
        #expect(!FileManager.default.fileExists(atPath: unreferenced))
        #expect(!FileManager.default.fileExists(atPath: legacyUnreferenced.path))
        #expect(FileManager.default.fileExists(atPath: unrelated.path))
    }
}

// MARK: - AttachmentPreviewer

@MainActor
@Suite("AttachmentPreviewer")
struct AttachmentPreviewerTests {
    private let files: DiskAttachmentFileStore
    private let previewer: AttachmentPreviewer

    init() throws {
        files = DiskAttachmentFileStore(documentsDirectory: try makeTemporaryDocuments())
        previewer = AttachmentPreviewer(
            attachmentFiles: files,
            directory: try makeTemporaryDocuments().appendingPathComponent("Previews")
        )
    }

    private func fileMessage(name: String, fileExtension: String, storedPath: String?) -> Message {
        let message = Message(fileName: name, fileExtension: fileExtension, fileSize: 1, isFromCurrentUser: true, chatRoomId: "room")
        message.fileURL = storedPath
        return message
    }

    @Test("A file attachment previews under its original name with its contents")
    func filePreviewUsesOriginalName() throws {
        let path = try files.save(Data("quarterly".utf8), fileExtension: "pdf")

        let url = try #require(try previewer.previewURL(for: fileMessage(name: "report", fileExtension: "pdf", storedPath: path)))

        #expect(url.lastPathComponent == "report.pdf")
        #expect(FileManager.default.contents(atPath: url.path) == Data("quarterly".utf8))
        #expect(FileManager.default.fileExists(atPath: path), "the stored attachment itself is left in place")
    }

    @Test("A file whose attachment is gone has nothing to preview")
    func missingFileHasNoPreview() throws {
        let message = fileMessage(name: "report", fileExtension: "pdf", storedPath: "/gone/\(UUID().uuidString).pdf")
        #expect(try previewer.previewURL(for: message) == nil)
        #expect(try previewer.previewURL(for: fileMessage(name: "report", fileExtension: "pdf", storedPath: nil)) == nil)
    }

    @Test("A name with path separators stays inside the preview folder")
    func unsafeNameIsSanitized() throws {
        let path = try files.save(Data("x".utf8), fileExtension: "txt")

        let url = try #require(try previewer.previewURL(for: fileMessage(name: "../../etc/passwd", fileExtension: "txt", storedPath: path)))

        #expect(url.lastPathComponent == ".._.._etc_passwd.txt")
    }

    @Test("A video previews with its recorded extension, or as a movie when none was recorded", arguments: [
        ("mp4", "mp4"),
        (nil, "mov")
    ] as [(String?, String)])
    func videoPreviewExtension(recorded: String?, expected: String) throws {
        let message = Message(text: "video", isFromCurrentUser: true, chatRoomId: "room", messageType: .video)
        message.videoData = Data([0x00, 0x01])
        message.fileExtension = recorded

        let url = try #require(try previewer.previewURL(for: message))

        #expect(url.pathExtension == expected)
        #expect(FileManager.default.contents(atPath: url.path) == Data([0x00, 0x01]))
    }

    @Test("Opening a new preview discards the previous one")
    func previousPreviewIsDiscarded() throws {
        let first = try files.save(Data("1".utf8), fileExtension: "txt")
        let second = try files.save(Data("2".utf8), fileExtension: "txt")
        let firstURL = try #require(try previewer.previewURL(for: fileMessage(name: "a", fileExtension: "txt", storedPath: first)))

        _ = try previewer.previewURL(for: fileMessage(name: "a", fileExtension: "txt", storedPath: second))

        #expect(!FileManager.default.fileExists(atPath: firstURL.path))
    }

    @Test("Text messages have nothing to preview")
    func textHasNoPreview() throws {
        #expect(try previewer.previewURL(for: Message(text: "hi", isFromCurrentUser: true)) == nil)
    }
}

// MARK: - OrphanedDataCleaner

@MainActor
@Suite("OrphanedDataCleaner")
struct OrphanedDataCleanerTests {

    private func makeContext() throws -> ModelContext {
        let container = try ModelContainer(
            for: Message.self, ChatRoom.self, User.self, Friendship.self,
            configurations: ModelConfiguration(isStoredInMemoryOnly: true)
        )
        return ModelContext(container)
    }

    @Test("Leftover tester accounts are removed at launch, keeping the signed-in one")
    func removesLeftoverTesters() throws {
        let context = try makeContext()
        let signedIn = User(username: "tester", displayName: "Now", email: "test@example.com", isCurrentUser: true)
        signedIn.lastActiveAt = .distantPast
        let newer = User(username: "tester", displayName: "Newer", email: "test@example.com")
        let real = User(username: "jordan", displayName: "Jordan", email: "jordan@example.com")
        for user in [signedIn, newer, real] {
            context.insert(user)
            context.insert(Friendship(userId: user.id.uuidString, friendId: UUID().uuidString, friendName: "A", friendEmail: "a@example.com", status: .accepted))
            context.insert(ChatRoom(name: user.displayName, ownerUserId: user.id.uuidString))
        }
        try context.save()
        let files = DiskAttachmentFileStore(documentsDirectory: try makeTemporaryDocuments())

        let result = try OrphanedDataCleaner(modelContext: context, attachmentFiles: files).run()

        #expect(result.deletedTestAccounts == 1)
        #expect(Set(try context.fetch(FetchDescriptor<User>()).map(\.id)) == [signedIn.id, real.id])
        #expect(Set(try context.fetch(FetchDescriptor<Friendship>()).map(\.ownerUserId)) == [signedIn.id.uuidString, real.id.uuidString])
        #expect(Set(try context.fetch(FetchDescriptor<ChatRoom>()).map(\.name)) == ["Now", "Jordan"])
    }

    @Test("Messages of deleted rooms and their files are removed; live rooms keep theirs")
    func removesOrphansOnly() throws {
        let context = try makeContext()
        let files = DiskAttachmentFileStore(documentsDirectory: try makeTemporaryDocuments())
        let room = ChatRoom(name: "Live")
        context.insert(room)
        let livePath = try files.save(Data("a".utf8), fileExtension: "txt")
        let orphanPath = try files.save(Data("b".utf8), fileExtension: "txt")
        let live = Message(fileName: "a", fileExtension: "txt", fileSize: 1, isFromCurrentUser: true, chatRoomId: room.id.uuidString)
        live.fileURL = livePath
        let orphan = Message(fileName: "b", fileExtension: "txt", fileSize: 1, isFromCurrentUser: true, chatRoomId: UUID().uuidString)
        orphan.fileURL = orphanPath
        context.insert(live)
        context.insert(orphan)
        context.insert(Message(text: "orphan text", isFromCurrentUser: false, chatRoomId: UUID().uuidString))
        try context.save()

        let result = try OrphanedDataCleaner(modelContext: context, attachmentFiles: files).run()

        #expect(result == OrphanedDataCleaner.Result(deletedMessages: 2, deletedFiles: 1))
        #expect(try context.fetch(FetchDescriptor<Message>()).map(\.id) == [live.id])
        #expect(FileManager.default.fileExists(atPath: livePath))
        #expect(!FileManager.default.fileExists(atPath: orphanPath))
    }

    @Test("A store with nothing orphaned is left alone")
    func nothingToClean() throws {
        let context = try makeContext()
        let room = ChatRoom(name: "Live")
        context.insert(room)
        context.insert(Message(text: "hi", isFromCurrentUser: true, chatRoomId: room.id.uuidString))
        try context.save()
        let files = DiskAttachmentFileStore(documentsDirectory: try makeTemporaryDocuments())

        let result = try OrphanedDataCleaner(modelContext: context, attachmentFiles: files).run()

        #expect(result == OrphanedDataCleaner.Result())
        #expect(try context.fetchCount(FetchDescriptor<Message>()) == 1)
    }

    @Test("Never runs against an in-memory store, whose empty message list would wipe real files")
    func skipsInMemoryStore() throws {
        let inMemory = try ModelContainer(
            for: Message.self, ChatRoom.self,
            configurations: ModelConfiguration(isStoredInMemoryOnly: true)
        )
        let onDisk = try ModelContainer(
            for: Message.self, ChatRoom.self,
            configurations: ModelConfiguration(url: try makeTemporaryDocuments().appendingPathComponent("test.store"))
        )

        #expect(OrphanedDataCleaner.shouldRun(for: inMemory) == false)
        #expect(OrphanedDataCleaner.shouldRun(for: onDisk) == true)
    }
}

// MARK: - FriendSearchService

@MainActor
@Suite("FriendSearchService")
struct FriendSearchServiceTests {

    @Test("Email validation accepts well-formed addresses and rejects malformed ones", arguments: [
        ("user@example.com", true),
        ("first.last+tag@sub.example.co", true),
        ("no-at-sign.com", false),
        ("missing-domain@", false),
        ("@missing-local.com", false),
        ("spaces in@email.com", false),
        ("", false)
    ])
    func emailValidation(email: String, expectedValid: Bool) {
        #expect(isValidEmail(email) == expectedValid)
    }

    @Test("Searching with an invalid email returns no results")
    func searchUsersWithInvalidEmailReturnsEmpty() async throws {
        let results = try await FriendSearchService.searchUsers(by: "not-an-email")
        #expect(results.isEmpty)
    }

    @Test("Searching with a valid email returns a result derived from it")
    func searchUsersWithValidEmailReturnsResult() async throws {
        let results = try await FriendSearchService.searchUsers(by: "  Jordan@Example.com  ")

        #expect(results.count == 1)
        #expect(results.first?.email == "Jordan@Example.com")
        #expect(results.first?.username == "Jordan")
    }

    @Test("Sending a friend request reports success")
    func sendFriendRequestSucceeds() async throws {
        let sent = try await FriendSearchService.sendFriendRequest(from: "user-1", to: "user-2")
        #expect(sent == true)
    }
}

// MARK: - ContactsSyncService

@Suite("ContactsSyncService")
struct ContactsSyncServiceTests {

    @Test("Phone normalization keeps a leading plus and strips other non-digits", arguments: [
        ("+1 (555) 123-4567", "+15551234567"),
        ("010-1234-5678", "01012345678"),
        ("(02) 1234.5678", "0212345678"),
        ("+82 10 1234 5678", "+821012345678"),
        ("", "")
    ])
    func normalizePhone(input: String, expected: String) {
        #expect(ContactsSyncService.normalizePhone(input) == expected)
    }

    @Test("Phone normalization only keeps a plus sign when it leads the string")
    func normalizePhoneIgnoresEmbeddedPlus() {
        #expect(ContactsSyncService.normalizePhone("555+123") == "555123")
    }

    @Test("SHA-256 hashing is deterministic and matches a known digest")
    func sha256IsDeterministic() {
        let first = ContactsSyncService.sha256("test@example.com")
        let second = ContactsSyncService.sha256("test@example.com")
        #expect(first == second)
        #expect(first.count == 64) // SHA-256 hex digest length
    }

    @Test("SHA-256 hashing produces different digests for different input")
    func sha256DiffersForDifferentInput() {
        #expect(ContactsSyncService.sha256("a") != ContactsSyncService.sha256("b"))
    }
}

// MARK: - AuthManager

@MainActor
@Suite("AuthManager")
struct AuthManagerTests {

    /// Each test gets its own in-memory store. A context created from the container keeps
    /// the container alive; `container.mainContext` would not once the container goes out of scope.
    private func makeContext() throws -> ModelContext {
        let container = try ModelContainer(
            for: Message.self, ChatRoom.self, User.self, Friendship.self,
            configurations: ModelConfiguration(isStoredInMemoryOnly: true)
        )
        return ModelContext(container)
    }

    private let attachmentFiles: DiskAttachmentFileStore
    /// Shared by every manager a test makes, like the Keychain is across launches.
    private let passwords = InMemoryPasswordStore()

    init() throws {
        attachmentFiles = DiskAttachmentFileStore(documentsDirectory: try makeTemporaryDocuments())
    }

    private func makeManager(_ context: ModelContext) -> AuthManager {
        AuthManager(modelContext: context, simulatedLatency: .zero, attachmentFiles: attachmentFiles, passwordStore: passwords)
    }

    private func currentUsers(in context: ModelContext) throws -> [User] {
        try context.fetch(FetchDescriptor<User>(predicate: #Predicate { $0.isCurrentUser == true }))
    }

    @Test("A fresh store starts signed out")
    func startsSignedOut() throws {
        let context = try makeContext()
        let manager = makeManager(context)

        #expect(manager.isAuthenticated == false)
        #expect(manager.currentUser == nil)
    }

    @Test("The persisted current user is restored on launch, including the user object")
    func restoresPersistedSession() throws {
        let context = try makeContext()
        let saved = User(username: "jordan", displayName: "Jordan", email: "jordan@example.com", isCurrentUser: true)
        context.insert(saved)
        try context.save()

        let manager = makeManager(context)

        #expect(manager.isAuthenticated)
        #expect(manager.currentUser?.id == saved.id)
    }

    @Test("Sign-up creates the account, signs it in and seeds sample friends")
    func signUpCreatesAndActivatesUser() async throws {
        let context = try makeContext()
        let manager = makeManager(context)

        await manager.signUp(username: "jordan", displayName: "Jordan", email: "jordan@example.com", password: "secret1")

        #expect(manager.errorMessage == nil)
        #expect(manager.isAuthenticated)
        #expect(manager.currentUser?.username == "jordan")
        #expect(try currentUsers(in: context).map(\.username) == ["jordan"])
        #expect(try context.fetchCount(FetchDescriptor<Friendship>()) == 6)
    }

    @Test("Sign-up refuses a username or email that is already taken")
    func signUpRejectsDuplicates() async throws {
        let context = try makeContext()
        context.insert(User(username: "jordan", displayName: "Jordan", email: "jordan@example.com"))
        try context.save()
        let manager = makeManager(context)

        await manager.signUp(username: "someone-else", displayName: "J", email: "jordan@example.com", password: "secret1")

        #expect(manager.errorMessage != nil)
        #expect(manager.isAuthenticated == false)
        #expect(try context.fetchCount(FetchDescriptor<User>()) == 1)
    }

    @Test("Signing in with an unknown username reports an error and stays signed out")
    func signInUnknownUserFails() async throws {
        let context = try makeContext()
        let manager = makeManager(context)

        await manager.signIn(username: "nobody", password: "secret1")

        #expect(manager.errorMessage != nil)
        #expect(manager.isAuthenticated == false)
    }

    @Test("A wrong password is rejected with the same message as an unknown account")
    func signInWrongPasswordFails() async throws {
        let context = try makeContext()
        let manager = makeManager(context)
        await manager.signUp(username: "jordan", displayName: "Jordan", email: "jordan@example.com", password: "secret1")
        manager.signOut()

        await manager.signIn(username: "jordan", password: "not-it")
        let wrongPassword = manager.errorMessage
        #expect(manager.isAuthenticated == false)

        await manager.signIn(username: "nobody", password: "not-it")
        #expect(wrongPassword != nil)
        #expect(manager.errorMessage == wrongPassword)
    }

    @Test("An account signs in again with the password it signed up with")
    func signInWithSignUpPassword() async throws {
        let context = try makeContext()
        let manager = makeManager(context)
        await manager.signUp(username: "jordan", displayName: "Jordan", email: "jordan@example.com", password: "secret1")
        manager.signOut()

        await manager.signIn(username: "jordan@example.com", password: "secret1")

        #expect(manager.isAuthenticated)
        #expect(manager.errorMessage == nil)
    }

    @Test("An account with no stored password can't be signed into")
    func signInWithoutStoredPasswordFails() async throws {
        let context = try makeContext()
        context.insert(User(username: "legacy", displayName: "Legacy", email: "legacy@example.com"))
        try context.save()
        let manager = makeManager(context)

        await manager.signIn(username: "legacy", password: "")

        #expect(manager.isAuthenticated == false)
    }

    @Test("Signing in moves the current-user flag to the new account")
    func signInSwitchesCurrentUser() async throws {
        let context = try makeContext()
        let first = User(username: "first", displayName: "First", email: "first@example.com", isCurrentUser: true)
        let second = User(username: "second", displayName: "Second", email: "second@example.com")
        context.insert(first)
        context.insert(second)
        try context.save()
        try passwords.setPassword("secret1", for: second.id)
        let manager = makeManager(context)

        await manager.signIn(username: "second@example.com", password: "secret1")

        #expect(manager.currentUser?.id == second.id)
        #expect(first.isCurrentUser == false)
        #expect(second.isCurrentUser)
    }

    @Test("Signing out ends the session and is not undone by a relaunch")
    func signOutClearsPersistedSession() async throws {
        let context = try makeContext()
        let manager = makeManager(context)
        await manager.signUp(username: "jordan", displayName: "Jordan", email: "jordan@example.com", password: "secret1")

        manager.signOut()

        #expect(manager.isAuthenticated == false)
        #expect(try currentUsers(in: context).isEmpty)
        #expect(makeManager(context).isAuthenticated == false)
    }

    @Test("Apple sign-in reuses the account created by an earlier Apple sign-in")
    func appleSignInReusesAccount() async throws {
        let context = try makeContext()
        let manager = makeManager(context)
        var name = PersonNameComponents()
        name.givenName = "Jordan"

        await manager.signInWithApple(userId: "001234.abcdef", email: "j@example.com", fullName: name)
        let firstID = manager.currentUser?.id
        manager.signOut()
        await manager.signInWithApple(userId: "001234.abcdef", email: nil, fullName: nil)

        #expect(manager.currentUser?.id == firstID)
        #expect(manager.currentUser?.displayName == "Jordan")
        #expect(try context.fetchCount(FetchDescriptor<User>()) == 1)
    }

    @Test("Two Apple IDs that start the same get separate accounts")
    func appleIDsSharingAPrefixStaySeparate() async throws {
        let context = try makeContext()
        let manager = makeManager(context)

        await manager.signInWithApple(userId: "001234.aaaaaaaa.0001", email: "one@example.com", fullName: nil)
        let firstID = try #require(manager.currentUser?.id)
        manager.signOut()
        await manager.signInWithApple(userId: "001234.aaaaaaaa.0002", email: "two@example.com", fullName: nil)

        #expect(manager.currentUser?.id != firstID)
        #expect(manager.currentUser?.email == "two@example.com")
        #expect(try context.fetchCount(FetchDescriptor<User>()) == 2)
    }

    @Test("Signing in with Apple never lands in an account that only has a matching username")
    func appleSignInIgnoresLookalikeUsernames() async throws {
        let context = try makeContext()
        let lookalike = User(username: "apple_001234.a", displayName: "Someone", email: "someone@example.com")
        context.insert(lookalike)
        try context.save()
        let manager = makeManager(context)

        await manager.signInWithApple(userId: "001234.abcdef", email: "j@example.com", fullName: nil)

        #expect(manager.currentUser?.id != lookalike.id)
        #expect(manager.currentUser?.ssoSubject == "001234.abcdef")
    }

    @Test("Sign-up can't take the usernames kept for Apple and Google accounts", arguments: ["apple_001234.a", "Google_12345678"])
    func signUpRejectsReservedUsernames(username: String) async throws {
        let context = try makeContext()
        let manager = makeManager(context)

        await manager.signUp(username: username, displayName: "J", email: "j@example.com", password: "secret1")

        #expect(manager.isAuthenticated == false)
        #expect(manager.errorMessage != nil)
        #expect(try context.fetchCount(FetchDescriptor<User>()) == 0)
    }

    @Test("Test mode signs in a tester account with the given friends")
    func startTestSessionSeedsFriends() throws {
        let context = try makeContext()
        let manager = makeManager(context)

        manager.startTestSession(
            displayName: "Tester",
            statusMessage: "Trying things out",
            friends: [(name: "A", email: "a@example.com"), (name: "B", email: "b@example.com")]
        )

        let testerID = try #require(manager.currentUser?.id.uuidString)
        let friendships = try context.fetch(FetchDescriptor<Friendship>())
        #expect(manager.currentUser?.username == "tester")
        #expect(friendships.count == 2)
        #expect(friendships.allSatisfy { $0.ownerUserId == testerID && $0.status == .accepted })
    }

    @Test("Entering test mode again reuses the one tester account and its friends")
    func testModeReusesTheTesterAccount() throws {
        let context = try makeContext()
        let manager = makeManager(context)
        let friends = [(name: "A", email: "a@example.com"), (name: "B", email: "b@example.com")]

        manager.startTestSession(displayName: "Tester", statusMessage: "Hi", friends: friends)
        let firstID = try #require(manager.currentUser?.id)
        manager.signOut()
        manager.startTestSession(displayName: "Tester", statusMessage: "Hi", friends: friends)

        #expect(manager.currentUser?.id == firstID)
        #expect(try context.fetchCount(FetchDescriptor<User>()) == 1)
        #expect(try context.fetchCount(FetchDescriptor<Friendship>()) == 2)
    }

    @Test("A changed sample list replaces the tester's old sample friends but keeps hand-added ones")
    func testModeSyncsChangedSampleFriends() throws {
        let context = try makeContext()
        let manager = makeManager(context)
        manager.startTestSession(
            displayName: "Tester", statusMessage: "Hi",
            friends: [(name: "A", email: "a@example.com"), (name: "B", email: "b@example.com")]
        )
        let testerID = try #require(manager.currentUser?.id.uuidString)
        context.insert(Friendship(userId: testerID, friendId: UUID().uuidString, friendName: "Pat", friendEmail: "pat@mail.test", status: .accepted))
        try context.save()

        manager.refreshTestFriends([(name: "A2", email: "a@example.com"), (name: "C", email: "c@example.com")])

        let friends = try context.fetch(FetchDescriptor<Friendship>(predicate: #Predicate { $0.ownerUserId == testerID }))
        #expect(Set(friends.map(\.friendName)) == ["A2", "C", "Pat"])
    }

    @Test("Refreshing sample friends leaves a real account alone")
    func refreshTestFriendsIgnoresRealAccounts() async throws {
        let context = try makeContext()
        let manager = makeManager(context)
        await manager.signUp(username: "jordan", displayName: "Jordan", email: "jordan@example.com", password: "secret1")
        let before = try context.fetch(FetchDescriptor<Friendship>()).map(\.friendName).sorted()

        manager.refreshTestFriends([(name: "C", email: "c@example.com")])

        #expect(try context.fetch(FetchDescriptor<Friendship>()).map(\.friendName).sorted() == before)
    }

    @Test("Entering test mode removes tester accounts left behind earlier, but not real accounts")
    func testModeClearsLeftoverTesters() async throws {
        let context = try makeContext()
        let manager = makeManager(context)
        await manager.signUp(username: "jordan", displayName: "Jordan", email: "jordan@example.com", password: "secret1")
        manager.signOut()
        let realFriendships = try context.fetchCount(FetchDescriptor<Friendship>())
        for i in 0..<3 {
            let old = User(username: "tester", displayName: "Tester \(i)", email: "test@example.com")
            old.lastActiveAt = Date().addingTimeInterval(TimeInterval(-100 * (i + 1)))
            context.insert(old)
            context.insert(Friendship(userId: old.id.uuidString, friendId: UUID().uuidString, friendName: "A", friendEmail: "a@example.com", status: .accepted))
        }
        try context.save()

        manager.startTestSession(displayName: "Tester", statusMessage: "Hi", friends: [(name: "A", email: "a@example.com")])

        let testers = try context.fetch(FetchDescriptor<User>(predicate: #Predicate { $0.username == "tester" }))
        let tester = try #require(testers.first)
        #expect(testers.count == 1)
        #expect(tester.displayName == "Tester 0", "the most recently active one is kept")
        #expect(manager.currentUser?.id == tester.id)
        #expect(try context.fetchCount(FetchDescriptor<User>(predicate: #Predicate { $0.username == "jordan" })) == 1)
        #expect(try context.fetchCount(FetchDescriptor<Friendship>()) == realFriendships + 1, "the tester keeps one friend A, no duplicate")
    }

    @Test("Chats from before they had owners go to the first account that uses the app, not to the next")
    func unownedChatsAreAdopted() async throws {
        let context = try makeContext()
        let old = ChatRoom(name: "Old chat")
        context.insert(old)
        try context.save()
        let manager = makeManager(context)
        #expect(old.ownerUserId == nil, "nobody is signed in")

        await manager.signUp(username: "jordan", displayName: "Jordan", email: "jordan@example.com", password: "secret1")
        let jordan = try #require(manager.currentUserID)
        #expect(old.ownerUserId == jordan)

        manager.signOut()
        #expect(manager.currentUserID == nil)
        await manager.signUp(username: "sam", displayName: "Sam", email: "sam@example.com", password: "secret1")
        #expect(manager.currentUserID != jordan)
        #expect(old.ownerUserId == jordan)
    }

    @Test("Test mode and a new account leave an existing account's old chats for it to come back to")
    func unownedChatsWaitForTheirAccount() async throws {
        let context = try makeContext()
        let manager = makeManager(context)
        await manager.signUp(username: "jordan", displayName: "Jordan", email: "jordan@example.com", password: "secret1")
        let jordan = try #require(manager.currentUserID)
        manager.signOut()
        // As an earlier version left it, with everyone signed out.
        let old = ChatRoom(name: "Old chat")
        context.insert(old)
        try context.save()

        manager.startTestSession(displayName: "Tester", statusMessage: "Hi", friends: [])
        #expect(manager.currentUserID != nil && old.ownerUserId == nil)
        manager.signOut()
        await manager.signUp(username: "sam", displayName: "Sam", email: "sam@example.com", password: "secret1")
        #expect(manager.currentUserID != nil && old.ownerUserId == nil)
        manager.signOut()
        await manager.signIn(username: "sam", password: "secret1")
        #expect(manager.currentUserID != nil && old.ownerUserId == nil, "signing in again doesn't make it older")
        manager.signOut()

        await manager.signIn(username: "jordan", password: "secret1")
        #expect(old.ownerUserId == jordan)
    }

    @Test("With no real account on the device, the tester keeps its own old chats")
    func testerKeepsItsOldChats() throws {
        let context = try makeContext()
        let old = ChatRoom(name: "Old chat")
        context.insert(old)
        try context.save()
        let manager = makeManager(context)
        manager.startTestSession(displayName: "Tester", statusMessage: "Hi", friends: [])
        #expect(old.ownerUserId == manager.currentUserID)
    }

    /// A chat of `user`'s with a text message and a file.
    /// - Returns: The chat and where its file is stored.
    private func addChat(of user: User, to context: ModelContext) throws -> (room: ChatRoom, filePath: String) {
        let room = ChatRoom(name: "Room", ownerUserId: user.id.uuidString)
        context.insert(room)
        context.insert(Message(text: "hi", isFromCurrentUser: true, chatRoomId: room.id.uuidString))
        let filePath = try attachmentFiles.save(Data("doc".utf8), fileExtension: "pdf")
        let fileMessage = Message(fileName: "doc", fileExtension: "pdf", fileSize: 3, isFromCurrentUser: true, chatRoomId: room.id.uuidString)
        fileMessage.fileURL = filePath
        context.insert(fileMessage)
        try context.save()
        return (room, filePath)
    }

    @Test("Deleting the only account leaves nothing of it and ends the session")
    func deleteAccountLeavesNothing() async throws {
        let context = try makeContext()
        let manager = makeManager(context)
        await manager.signUp(username: "jordan", displayName: "Jordan", email: "jordan@example.com", password: "secret1")
        let jordan = try #require(manager.currentUser)
        let jordanID = jordan.id
        let (room, filePath) = try addChat(of: jordan, to: context)
        let roomID = room.id
        ClosedFriendBanners.close(roomID)

        await manager.deleteAccount()

        #expect(!FileManager.default.fileExists(atPath: filePath))
        #expect(manager.isAuthenticated == false)
        #expect(!passwords.verifyPassword("secret1", for: jordanID))
        #expect(!ClosedFriendBanners.contains(roomID))
        #expect(try context.fetchCount(FetchDescriptor<User>()) == 0)
        #expect(try context.fetchCount(FetchDescriptor<Friendship>()) == 0)
        #expect(try context.fetchCount(FetchDescriptor<ChatRoom>()) == 0)
        #expect(try context.fetchCount(FetchDescriptor<Message>()) == 0)
    }

    @Test("Deleting an account leaves the other accounts on the device as they were")
    func deleteAccountKeepsOtherAccounts() async throws {
        let context = try makeContext()
        let manager = makeManager(context)
        await manager.signUp(username: "jordan", displayName: "Jordan", email: "jordan@example.com", password: "secret1")
        let jordan = try #require(manager.currentUser)
        let jordanID = jordan.id.uuidString
        let (kept, keptFile) = try addChat(of: jordan, to: context)
        let keptID = kept.id.uuidString
        let jordansFriends = try context.fetchCount(FetchDescriptor<Friendship>(predicate: #Predicate { $0.ownerUserId == jordanID }))
        #expect(jordansFriends > 0)
        manager.signOut()

        await manager.signUp(username: "sam", displayName: "Sam", email: "sam@example.com", password: "other22")
        let (_, deletedFile) = try addChat(of: try #require(manager.currentUser), to: context)
        await manager.deleteAccount()

        #expect(manager.isAuthenticated == false)
        #expect(!FileManager.default.fileExists(atPath: deletedFile))
        #expect(FileManager.default.fileExists(atPath: keptFile))
        #expect(try context.fetch(FetchDescriptor<User>()).map(\.username) == ["jordan"])
        #expect(try context.fetch(FetchDescriptor<ChatRoom>()).map(\.id.uuidString) == [keptID])
        let messages = try context.fetch(FetchDescriptor<Message>())
        #expect(messages.count == 2 && messages.allSatisfy { $0.chatRoomId == keptID })
        let friendships = try context.fetch(FetchDescriptor<Friendship>())
        #expect(friendships.count == jordansFriends && friendships.allSatisfy { $0.ownerUserId == jordanID })

        await manager.signIn(username: "jordan", password: "secret1")
        #expect(manager.currentUser?.username == "jordan", "the other password still works")
    }
}

// MARK: - Message VoiceOver labels

@MainActor
@Suite("Message VoiceOver labels")
struct MessageSpokenSenderTests {
    @Test("A group message is read with the name of who sent it, not the group's")
    func groupMessageNamesItsSender() {
        #expect(ChatView.spokenSender(isFromCurrentUser: false, sender: "Minji", roomName: "Study Group", meLabel: "Me") == "Minji")
    }

    @Test("The reader's own messages are read with their label")
    func ownMessageUsesTheReadersLabel() {
        #expect(ChatView.spokenSender(isFromCurrentUser: true, sender: "나", roomName: "Study Group", meLabel: "Me") == "Me")
    }

    @Test("A message with no sender is read with the room's name", arguments: ["", "  "])
    func missingSenderFallsBackToTheRoom(sender: String) {
        #expect(ChatView.spokenSender(isFromCurrentUser: false, sender: sender, roomName: "Friend", meLabel: "Me") == "Friend")
    }
}

// MARK: - Message translation

/// A translator that always gives the same answer, or none.
private struct FixedTranslator: MessageTranslating {
    let answer: String?
    func translate(_ text: String, into target: String, autoDetect: Bool) async -> String? { answer }
}

@Suite("Message translation")
struct MessageTranslationTests {
    @Test("The first translator with an answer wins")
    func firstAnswerWins() async {
        let result = await AIService.firstTranslation(
            of: "¡Perfecto! Yo traigo el café", into: "en", autoDetect: true,
            using: [FixedTranslator(answer: nil), FixedTranslator(answer: "Perfect! I'll bring the coffee"), FixedTranslator(answer: "Perfect")]
        )
        #expect(result == "Perfect! I'll bring the coffee")
    }

    @Test("Nothing is made up when no translator can translate")
    func noGuessWhenNoneCan() async {
        let result = await AIService.firstTranslation(
            of: "업무는 어떠신가요?", into: "en", autoDetect: true,
            using: [FixedTranslator(answer: nil), FixedTranslator(answer: nil)]
        )
        #expect(result == nil)
    }

    @Test("A blank answer doesn't count as a translation")
    func blankAnswerIsSkipped() async {
        let result = await AIService.firstTranslation(
            of: "Hola", into: "en", autoDetect: true,
            using: [FixedTranslator(answer: "  \n"), FixedTranslator(answer: "Hello")]
        )
        #expect(result == "Hello")
    }

    @Test("The app's language codes map to the Translation framework's languages",
          arguments: [("ko", "ko"), ("zh-hans", "zh-Hans"), ("zh-hant", "zh-Hant"), ("de", "de")])
    func localesForCodes(code: String, identifier: String) {
        #expect(TranslationLanguage.locale(for: code) == Locale.Language(identifier: identifier))
    }

    @Test("The language recognizer's codes are normalized",
          arguments: [("kor", "ko"), ("zh", "zh-hans"), ("zh_TW", "zh-hant"), ("ES", "es")])
    func normalizedCodes(raw: String, code: String) {
        #expect(TranslationLanguage.normalizedCode(raw) == code)
    }
}

// MARK: - Voice recording

/// An audio session for tests: it counts what it was asked to do, can fail, and can hold an
/// activation until the test lets it finish.
private actor FakeAudioSession: AudioSessionSwitching {
    private(set) var activations = 0
    private(set) var deactivations = 0
    private let holdsActivation: Bool
    private let fails: Bool
    private var held: CheckedContinuation<Void, Never>?

    init(holdsActivation: Bool = false, fails: Bool = false) {
        self.holdsActivation = holdsActivation
        self.fails = fails
    }

    func activate(for use: AudioSessionUse) async throws {
        activations += 1
        if fails { throw CocoaError(.featureUnsupported) }
        if holdsActivation { await withCheckedContinuation { held = $0 } }
    }

    func deactivate() async {
        deactivations += 1
    }

    func finishActivation() {
        held?.resume()
        held = nil
    }
}

@MainActor
@Suite("Voice recording start")
struct VoiceRecordingStartTests {
    /// Waits until the recording has asked the session to switch on.
    private func waitForActivation(of session: FakeAudioSession) async throws {
        for _ in 0..<200 {
            if await session.activations > 0 { return }
            try await Task.sleep(for: .milliseconds(10))
        }
        Issue.record("the audio session was never switched on")
    }

    @Test("Letting go while the session switches on calls the recording off")
    func cancelWhileStarting() async throws {
        let session = FakeAudioSession(holdsActivation: true)
        let service = VoiceMessageService(audioSession: session, requestPermission: { true })
        let start = Task { await service.startRecording() }
        try await waitForActivation(of: session)

        service.cancelRecording()
        await session.finishActivation()

        #expect(await start.value == false)
        #expect(!service.isRecording)
        #expect(await session.deactivations >= 1, "the session is switched back off")
    }

    @Test("A second press while one is starting doesn't start another")
    func secondStartIsIgnored() async throws {
        let session = FakeAudioSession(holdsActivation: true)
        let service = VoiceMessageService(audioSession: session, requestPermission: { true })
        let first = Task { await service.startRecording() }
        try await waitForActivation(of: session)

        #expect(await service.startRecording() == false)
        #expect(await session.activations == 1)

        service.cancelRecording()
        await session.finishActivation()
        _ = await first.value
    }

    @Test("Without microphone permission the session is never switched on")
    func noPermissionNoSession() async {
        let session = FakeAudioSession()
        let service = VoiceMessageService(audioSession: session, requestPermission: { false })
        #expect(await service.startRecording() == false)
        #expect(await session.activations == 0)
    }

    @Test("A session that can't switch on doesn't record")
    func failedSessionDoesNotRecord() async {
        let session = FakeAudioSession(fails: true)
        let service = VoiceMessageService(audioSession: session, requestPermission: { true })
        #expect(await service.startRecording() == false)
        #expect(!service.isRecording)
    }
}

// MARK: - Voice transcription

@Suite("Voice transcription")
struct VoiceTranscriptionTests {
    /// A second of a 440 Hz tone in a 44.1 kHz file, like a recording before conversion.
    private func toneFile() throws -> URL {
        let format = try #require(AVAudioFormat(standardFormatWithSampleRate: 44_100, channels: 1))
        let tone = try #require(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 44_100))
        tone.frameLength = 44_100
        let samples = try #require(tone.floatChannelData?[0])
        for i in 0..<Int(tone.frameLength) { samples[i] = 0.5 * sin(Float(i) * 2 * .pi * 440 / 44_100) }
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".caf")
        let file = try AVAudioFile(forWriting: url, settings: format.settings)
        try file.write(from: tone)
        file.close() // until then only whole 1024-frame chunks are on disk
        return url
    }

    @Test("A recording is converted to the format the analyzer asks for")
    func audioIsConvertedToTheRequestedFormat() throws {
        let url = try toneFile()
        defer { try? FileManager.default.removeItem(at: url) }
        let target = try #require(AVAudioFormat(commonFormat: .pcmFormatInt16, sampleRate: 16_000, channels: 1, interleaved: true))

        let converted = try AudioConversion.read(try AVAudioFile(forReading: url), as: target)

        #expect(converted.format == target)
        #expect(abs(Int(converted.frameLength) - 16_000) <= 2, "a second of audio is still a second long")
    }

    @Test("A recording already in the requested format is read whole")
    func audioInTheRequestedFormatIsUnchanged() throws {
        let url = try toneFile()
        defer { try? FileManager.default.removeItem(at: url) }
        let file = try AVAudioFile(forReading: url)

        let read = try AudioConversion.read(file, as: file.processingFormat)

        #expect(read.frameLength == 44_100)
    }
}

// MARK: - Siri and Shortcuts

@MainActor
@Suite("Siri and Shortcuts actions")
struct ChatIntentActionsTests {
    private let context: ModelContext
    private let me = User(username: "tester", displayName: "Tester", email: "test@example.com", isCurrentUser: true)
    private let room: ChatRoom

    init() throws {
        let container = try ModelContainer(
            for: Message.self, ChatRoom.self, User.self, Friendship.self,
            configurations: ModelConfiguration(isStoredInMemoryOnly: true)
        )
        context = ModelContext(container)
        room = ChatRoom(name: "Family Group", ownerUserId: me.id.uuidString)
        context.insert(room)
        try context.save()
    }

    private func signIn() throws {
        context.insert(me)
        try context.save()
    }

    private func actions(locked: Bool = false, summary: String = "") -> ChatIntentActions {
        ChatIntentActions(context: context, isAppLocked: { locked }, summarize: { _, _ in summary })
    }

    @Test("Nothing runs while signed out, or while App Lock is on")
    func accessIsChecked() throws {
        #expect(throws: ChatIntentError.signedOut) { try actions().checkAccess() }
        try signIn()
        #expect(throws: ChatIntentError.appLocked) { try actions(locked: true).checkAccess() }
        try actions().checkAccess()
    }

    @Test("Edit in L!NK hands the draft to its chat and sends nothing, only when access is allowed")
    func draftIsHandedOverWithoutSending() throws {
        let handoff = ChatDraftHandoff()
        let pending = ReplyPreviewCache()
        #expect(throws: ChatIntentError.signedOut) { try actions().handDraft("Draft from Siri", to: room.id, via: handoff, pending: pending) }
        try signIn()
        #expect(throws: ChatIntentError.appLocked) { try actions(locked: true).handDraft("Draft from Siri", to: room.id, via: handoff, pending: pending) }
        #expect(throws: ChatIntentError.chatNotFound) { try actions().handDraft("Draft from Siri", to: UUID(), via: handoff, pending: pending) }
        #expect(handoff.pending == nil)
        #expect(!pending.wasEdited("Draft from Siri", in: room.id))

        try actions().handDraft("Draft from Siri", to: room.id, via: handoff, pending: pending)

        #expect(handoff.takeDraft(for: room.id) == "Draft from Siri")
        #expect(pending.wasEdited("Draft from Siri", in: room.id))
        #expect(try context.fetchCount(FetchDescriptor<Message>()) == 0)
    }

    @Test("The reply card's intents find a chat by its id as text, and nothing else")
    func roomByIDText() throws {
        try signIn()
        #expect(try actions().room(id: room.id.uuidString).id == room.id)
        #expect(try actions().room(id: room.id.uuidString.lowercased()).id == room.id)
        #expect(throws: ChatIntentError.chatNotFound) { try actions().room(id: UUID().uuidString) }
        #expect(throws: ChatIntentError.chatNotFound) { try actions().room(id: "not an id") }
        #expect(throws: ChatIntentError.chatNotFound) { try actions().room(id: "") }
    }

    @Test("People are listed once whatever the case of their name, and filtered by part of it")
    func peopleAreDeduplicatedAndFiltered() throws {
        try signIn()
        let trip = ChatRoom(name: "Family Trip", profileImage: ChatRoom.groupSymbol, ownerUserId: me.id.uuidString)
        trip.memberNames = ["Emma Kang", "한서연"]
        trip.timestamp = Date()
        let emma = ChatRoom(name: "emma kang ", ownerUserId: me.id.uuidString)
        emma.timestamp = Date().addingTimeInterval(-60)
        room.timestamp = Date().addingTimeInterval(-120)
        context.insert(trip)
        context.insert(emma)
        try context.save()

        #expect(try actions().people() == ["Emma Kang", "한서연", "Family Group"])
        #expect(try actions().people(matching: "EMMA") == ["Emma Kang"])
        #expect(try actions().people(matching: "  ") == ["Emma Kang", "한서연", "Family Group"])
        #expect(try actions().people(matching: "Nobody").isEmpty)
    }

    @Test("A message sent through Siri lands in the chat as the user's, with the chat's options and preview")
    func sendAddsTheMessage() async throws {
        try signIn()
        room.disappearingDuration = 60

        let sent = try await actions().send("  On my way  ", to: room.id)

        #expect(try context.fetch(FetchDescriptor<Message>()).map(\.text) == ["On my way"])
        #expect(sent.isFromCurrentUser)
        #expect(sent.isDisappearing && sent.disappearAfterSeconds == 60)
        #expect(room.lastMessage == "On my way")
    }

    @Test("A blank message, or a chat that is gone, is refused")
    func sendRefusesWhatItCannotSend() async throws {
        try signIn()
        await #expect(throws: ChatIntentError.emptyMessage) { try await actions().send("  ", to: room.id) }
        await #expect(throws: ChatIntentError.chatNotFound) { try await actions().send("hi", to: UUID()) }
    }

    /// Counts what the send flow calls, so a test can show a step never ran.
    @MainActor
    private final class FlowProbe {
        var previews = 0
        var confirms = 0
    }

    private struct Cancelled: Error {}

    /// The reply waiting for Siri's answer, one per test.
    private let pending = ReplyPreviewCache()

    private func confirmingActions(_ probe: FlowProbe, locked: Bool = false) -> ChatIntentActions {
        var actions = actions(locked: locked)
        actions.previewReply = { text, _, _ in
            probe.previews += 1
            return ReplyPreview(text: text, senderLanguage: "en", lines: [])
        }
        return actions
    }

    @Test("Confirming sends the trimmed text exactly once, after the preview was shown")
    func confirmingSendsOnce() async throws {
        try signIn()
        let probe = FlowProbe()
        var shown: ReplyPreview?

        let sent = try await confirmingActions(probe).sendAfterConfirming("  On my way  ", to: room.id, pending: pending) { preview in
            shown = preview
            let count = try context.fetchCount(FetchDescriptor<Message>())
            #expect(count == 0)
            #expect(pending.preview(for: room.id, text: "On my way") == preview, "the card gets the preview Siri speaks")
        }

        #expect(pending.preview(for: room.id, text: "On my way") == nil, "the preview is gone once Siri is done")
        #expect(shown?.text == "On my way")
        #expect(sent.text == "On my way")
        #expect(try context.fetch(FetchDescriptor<Message>()).map(\.text) == ["On my way"])
        #expect(room.lastMessage == "On my way")
    }

    @Test("Cancelling at the preview sends nothing and leaves the chat list alone")
    func cancellingSendsNothing() async throws {
        try signIn()
        room.lastMessage = "before"
        let probe = FlowProbe()

        await #expect(throws: Cancelled.self) {
            try await confirmingActions(probe).sendAfterConfirming("hi", to: room.id, pending: pending) { _ in throw Cancelled() }
        }

        #expect(try context.fetchCount(FetchDescriptor<Message>()) == 0)
        #expect(room.lastMessage == "before")
        #expect(pending.preview(for: room.id, text: "hi") == nil, "the preview is gone once Siri is done")
    }

    @Test("Saying Send after Edit in L!NK took the reply to the chat sends nothing")
    func sendAfterEditSendsNothing() async throws {
        try signIn()
        room.lastMessage = "before"
        let probe = FlowProbe()
        let handoff = ChatDraftHandoff()
        let actions = confirmingActions(probe)

        await #expect(throws: CancellationError.self) {
            try await actions.sendAfterConfirming("  On my way  ", to: room.id, pending: pending) { preview in
                // The card's Edit in L!NK runs while Siri still asks; then the user says Send.
                try actions.handDraft(preview.text, to: room.id, via: handoff, pending: pending)
            }
        }

        #expect(try context.fetchCount(FetchDescriptor<Message>()) == 0)
        #expect(room.lastMessage == "before")
        #expect(handoff.takeDraft(for: room.id) == "On my way", "the reply waits in the chat's field instead")
        #expect(!pending.wasEdited("On my way", in: room.id), "the edit mark is gone with the reply")
    }

    @Test("An edit of another chat's draft doesn't stop this reply")
    func editOfAnotherChatStillSends() async throws {
        try signIn()
        let other = ChatRoom(name: "Study Group", ownerUserId: me.id.uuidString)
        context.insert(other)
        try context.save()
        let probe = FlowProbe()
        let actions = confirmingActions(probe)

        let sent = try await actions.sendAfterConfirming("On my way", to: room.id, pending: pending) { preview in
            try actions.handDraft(preview.text, to: other.id, via: ChatDraftHandoff(), pending: pending)
        }

        #expect(sent.text == "On my way")
        #expect(try context.fetchCount(FetchDescriptor<Message>()) == 1)
    }

    @Test("A chat that is gone fails before any preview or confirmation")
    func missingChatFailsBeforePreview() async throws {
        try signIn()
        let probe = FlowProbe()
        await #expect(throws: ChatIntentError.chatNotFound) {
            try await confirmingActions(probe).preview("hi", for: UUID())
        }
        await #expect(throws: ChatIntentError.chatNotFound) {
            try await confirmingActions(probe).sendAfterConfirming("hi", to: UUID(), pending: pending) { _ in probe.confirms += 1 }
        }
        #expect(probe.previews == 0 && probe.confirms == 0)
    }

    @Test("A locked app fails before any preview or confirmation")
    func lockedFailsBeforePreview() async throws {
        try signIn()
        let probe = FlowProbe()
        await #expect(throws: ChatIntentError.appLocked) {
            try await confirmingActions(probe, locked: true).sendAfterConfirming("hi", to: room.id, pending: pending) { _ in probe.confirms += 1 }
        }
        #expect(probe.previews == 0 && probe.confirms == 0)
    }

    @Test("Signed out fails before any preview or confirmation")
    func signedOutFailsBeforePreview() async throws {
        let probe = FlowProbe()
        await #expect(throws: ChatIntentError.signedOut) {
            try await confirmingActions(probe).sendAfterConfirming("hi", to: room.id, pending: pending) { _ in probe.confirms += 1 }
        }
        #expect(probe.previews == 0 && probe.confirms == 0)
    }

    @Test("Blank text fails before any preview or confirmation")
    func emptyTextFailsBeforePreview() async throws {
        try signIn()
        let probe = FlowProbe()
        await #expect(throws: ChatIntentError.emptyMessage) {
            try await confirmingActions(probe).sendAfterConfirming("  ", to: room.id, pending: pending) { _ in probe.confirms += 1 }
        }
        #expect(probe.previews == 0 && probe.confirms == 0)
    }

    @Test("Recipients are the members of a group, or the one person in a one-to-one chat")
    func recipientsOfRooms() {
        let group = ChatRoom(name: "Study Group", profileImage: ChatRoom.groupSymbol, ownerUserId: me.id.uuidString)
        group.memberNames = ["Mina", "Joon"]
        #expect(ChatIntentActions.recipients(of: group) == ["Mina", "Joon"])
        #expect(ChatIntentActions.recipients(of: ChatRoom(name: "김민지", ownerUserId: me.id.uuidString)) == ["김민지"])
        #expect(ChatIntentActions.recipients(of: ChatRoom(name: "Empty", profileImage: ChatRoom.groupSymbol, ownerUserId: me.id.uuidString)) == [])
    }

    @Test("Siri's person finds the one-to-one chat with that name, not a group they are in")
    func destinationPersonFindsOneToOne() throws {
        try signIn()
        let group = ChatRoom(name: "Trip", profileImage: ChatRoom.groupSymbol, ownerUserId: me.id.uuidString)
        group.memberNames = ["Emma Kang"]
        let emma = ChatRoom(name: "Emma Kang", ownerUserId: me.id.uuidString)
        context.insert(group)
        context.insert(emma)
        try context.save()

        #expect(try actions().room(forPeople: ["emma kang"]).id == emma.id)
    }

    @Test("Several people find the group whose members are exactly those people")
    func destinationPeopleFindGroup() throws {
        try signIn()
        let bigger = ChatRoom(name: "Everyone", profileImage: ChatRoom.groupSymbol, ownerUserId: me.id.uuidString)
        bigger.memberNames = ["Emma Kang", "한서연", "강민재"]
        let trip = ChatRoom(name: "Family Trip", profileImage: ChatRoom.groupSymbol, ownerUserId: me.id.uuidString)
        trip.memberNames = ["Emma Kang", "한서연"]
        context.insert(bigger)
        context.insert(trip)
        try context.save()

        #expect(try actions().room(forPeople: ["한서연", "Emma Kang"]).id == trip.id)
    }

    @Test("People with no chat of their own, or no one at all, find no chat")
    func destinationWithoutAChatIsNotFound() throws {
        try signIn()
        #expect(throws: ChatIntentError.chatNotFound) { try actions().room(forPeople: ["Nobody"]) }
        #expect(throws: ChatIntentError.chatNotFound) { try actions().room(forPeople: ["Emma Kang", "Nobody"]) }
        #expect(throws: ChatIntentError.chatNotFound) { try actions().room(forPeople: []) }
    }

    @Test("Siri's people are read by the names they carry")
    func personNames() {
        var components = PersonNameComponents()
        components.givenName = "Emma"
        components.familyName = "Kang"
        let people = [
            IntentPerson(identifier: .unknown, name: .displayName("한서연"), handle: nil),
            IntentPerson(identifier: .unknown, name: .components(components), handle: nil),
            IntentPerson(identifier: .unknown, name: .unknown, handle: nil),
        ]
        #expect(ChatDestination.names(of: people) == ["한서연", "Emma Kang"])
    }

    @Test("Chats are found by part of their name, most recent first")
    func roomsMatchByName() throws {
        try signIn()
        let older = ChatRoom(name: "Study Group", ownerUserId: me.id.uuidString)
        older.timestamp = Date().addingTimeInterval(-3600)
        room.timestamp = Date()
        context.insert(older)
        try context.save()

        #expect(try actions().rooms(matching: "group").map(\.name) == ["Family Group", "Study Group"])
        #expect(try actions().rooms(matching: "STUDY").map(\.name) == ["Study Group"])
    }

    @Test("Siri gets the summary as plain text, without the app's heading")
    func summaryIsPlainText() async throws {
        try signIn()
        let formatted = "Oct 14 · 3 messages\n\nDinner plans.\n\n**Decisions**\n• Saturday at 7"

        let summary = try await actions(summary: formatted).summary(of: room.id, language: "en")

        #expect(summary == "Dinner plans.\n\nDecisions\n• Saturday at 7")
    }

    /// A disappearing message sent `age` seconds ago, gone after 60.
    private func addDisappearing(_ text: String, age: TimeInterval) throws -> Message {
        let message = Message(text: text, isFromCurrentUser: false, sender: "Ana", chatRoomId: room.id.uuidString)
        message.isDisappearing = true
        message.disappearAfterSeconds = 60
        message.timestamp = Date().addingTimeInterval(-age)
        context.insert(message)
        try context.save()
        return message
    }

    @Test("Siri can't look up, sum up or answer from a disappearing message whose time is up")
    func expiredMessagesAreOutOfReach() async throws {
        try signIn()
        let expired = try addDisappearing("The door code is 4821", age: 61)
        let current = try addDisappearing("See you at 7", age: 5)
        var summarized: [String] = [], previewed: [String] = []
        let actions = ChatIntentActions(
            context: context,
            isAppLocked: { false },
            summarize: { messages, _ in summarized = messages.map(\.text); return "" },
            previewReply: { text, _, recent in
                previewed = recent.map(\.text)
                return ReplyPreview(text: text, senderLanguage: "en", lines: [])
            }
        )

        #expect(try actions.messages(ids: [expired.id, current.id]).map(\.message.id) == [current.id])
        _ = try await actions.summary(of: room.id, language: "en")
        _ = try await actions.preview("Ok", for: room.id)
        #expect(summarized == ["See you at 7"])
        #expect(previewed == ["See you at 7"])
    }

    @Test("Siri gets no last message from a disappearing one, even with the chat's timer off by now")
    func disappearingLastMessageStaysOut() throws {
        _ = try addDisappearing("The door code is 4821", age: 61)
        room.lastMessage = "The door code is 4821"
        #expect(room.disappearingDuration == 0)
        #expect(ChatConversationEntity(room).previewText.characters.isEmpty)

        context.insert(Message(text: "Thanks!", isFromCurrentUser: true, chatRoomId: room.id.uuidString))
        room.lastMessage = "Thanks!"
        try context.save()
        #expect(String(ChatConversationEntity(room).previewText.characters) == "Thanks!")
    }

    @Test("A summary is in the language Siri speaks", arguments: [
        (["ko-KR"], "ko"), (["ja-JP"], "ja"), (["zh-Hans-CN"], "zh-Hans"), (["zh-Hant-TW"], "zh-Hant"),
        (["es-ES"], "es"), (["fr-FR"], "en"), ([], "en"),
    ] as [([String], String)])
    func summaryLanguage(preferred: [String], expected: String) {
        #expect(ChatIntentActions.summaryLanguage(for: preferred) == expected)
    }

    @Test("Siri reaches only the signed-in account's chats")
    func otherAccountsChatsAreOutOfReach() throws {
        try signIn()
        let theirs = ChatRoom(name: "Their Group", ownerUserId: UUID().uuidString)
        context.insert(theirs)
        let message = Message(text: "private", isFromCurrentUser: false, chatRoomId: theirs.id.uuidString)
        context.insert(message)
        try context.save()

        #expect(try actions().rooms().map(\.name) == ["Family Group"])
        #expect(throws: ChatIntentError.chatNotFound) { try actions().room(id: theirs.id) }
        #expect(try actions().messages(ids: [message.id]).isEmpty)
    }
}

// MARK: - Siri messages schema

@MainActor
@Suite("Siri conversation")
struct ChatConversationEntityTests {
    private let lastActive = Date(timeIntervalSince1970: 1_800_000_000)

    @Test("A group is a conversation with its members, its name as the group name, and its state")
    func conversationEntityFromGroup() {
        let room = ChatRoom(name: "Family Trip", profileImage: ChatRoom.groupSymbol)
        room.memberNames = ["Emma Kang", "한서연"]
        room.lastMessage = "See you at 7"
        room.unreadCount = 2
        room.timestamp = lastActive

        let entity = ChatConversationEntity(room)

        #expect(entity.id == room.id)
        #expect(entity.recipients.map(\.id) == ["Emma Kang", "한서연"])
        #expect(entity.recipients.map(\.person.name) == [.displayName("Emma Kang"), .displayName("한서연")])
        #expect(entity.displayName == "Family Trip")
        #expect(entity.conversationName == "Family Trip")
        #expect(String(entity.previewText.characters) == "See you at 7")
        #expect(entity.isRead == false)
        #expect(entity.dateLastActive == lastActive)
        #expect(entity.attributes.isEmpty)
    }

    @Test("A disappearing chat hands Siri no last message, and no chat shows its last message in a picker")
    func conversationEntityKeepsMessagesOutOfSight() {
        let room = ChatRoom(name: "Emma Kang")
        room.lastMessage = "The door code is 4821"
        room.disappearingDuration = 60

        let entity = ChatConversationEntity(room)

        #expect(entity.previewText.characters.isEmpty)
        #expect(entity.displayRepresentation.subtitle == nil)

        room.disappearingDuration = 0
        #expect(ChatConversationEntity(room).displayRepresentation.subtitle == nil)
    }

    @Test("A one-to-one chat is a conversation with that person and no group name")
    func conversationEntityFromOneToOne() {
        let room = ChatRoom(name: "Emma Kang")
        room.lastMessage = "Thanks!"
        room.unreadCount = 0
        room.timestamp = lastActive
        room.notificationsEnabled = false

        let entity = ChatConversationEntity(room)

        #expect(entity.recipients.map(\.id) == ["Emma Kang"])
        #expect(entity.displayName == "Emma Kang")
        #expect(entity.conversationName == nil)
        #expect(String(entity.previewText.characters) == "Thanks!")
        #expect(entity.isRead)
        #expect(entity.dateLastActive == lastActive)
        #expect(entity.attributes == [.muted])
    }

    @Test("A message sent from Siri is the user's own, in its chat, with its text and time")
    func messageEntityFromSent() {
        let room = ChatRoom(name: "Emma Kang")
        let message = Message(text: "On my way", isFromCurrentUser: true, chatRoomId: room.id.uuidString)
        message.isDisappearing = true

        let entity = ChatMessageEntity(message, in: room, authorName: "Tester")

        #expect(entity.id == message.id)
        #expect(entity.body.map { String($0.characters) } == "On my way")
        #expect(entity.author.id == "Tester" && entity.author.person.isMe)
        #expect(entity.conversation.id == room.id)
        #expect(entity.date == message.timestamp)
        #expect(entity.isRead)
        #expect(entity.attributes == [.disappearing])
        #expect(entity.reaction == nil && entity.messageEffect == nil && entity.referencedMessage == nil)
    }

    @Test("The card gets the preview Siri spoke, only for the same chat and text")
    func previewCacheMatchesChatAndText() {
        let cache = ReplyPreviewCache()
        let roomID = UUID()
        let preview = ReplyPreview(text: "On my way", senderLanguage: "en", lines: [])
        cache.store(preview, for: roomID)

        #expect(cache.preview(for: roomID, text: "On my way") == preview)
        #expect(cache.preview(for: roomID, text: "Something else") == nil)
        #expect(cache.preview(for: UUID(), text: "On my way") == nil)
    }

    @Test("An edit counts for its chat and text, until the next reply or until Siri is done")
    func previewCacheEditMark() {
        let cache = ReplyPreviewCache()
        let roomID = UUID()
        let preview = ReplyPreview(text: "On my way", senderLanguage: "en", lines: [])
        cache.store(preview, for: roomID)

        cache.markEdited("On my way", in: roomID)
        #expect(cache.wasEdited("On my way", in: roomID))
        #expect(!cache.wasEdited("Something else", in: roomID))
        #expect(!cache.wasEdited("On my way", in: UUID()))

        cache.store(preview, for: roomID)
        #expect(!cache.wasEdited("On my way", in: roomID), "a new reply starts unedited")

        cache.markEdited("On my way", in: roomID)
        cache.clear()
        #expect(!cache.wasEdited("On my way", in: roomID))
        #expect(cache.preview(for: roomID, text: "On my way") == nil)
    }
}

@Suite("Siri reply dialog")
struct ReplyPreviewDialogTests {
    private func dialog(_ lines: [ReplyPreview.Line], text: String = "예약했어요!", chat: String) -> String {
        let preview = ReplyPreview(text: text, senderLanguage: "ko", lines: lines)
        return AppLocalization.string(ReplyPreviewDialog.text(for: preview, chatName: chat), languageCode: "en")
    }

    @Test("In a one-to-one chat Siri says the translation back")
    func dialogOneToOneTranslated() {
        let line = ReplyPreview.Line(language: "en", members: ["Emma Kang"], reading: .translated("I booked it!", back: "예약했어요!"))
        #expect(dialog([line], chat: "Emma Kang") == "Emma Kang will read it as \"예약했어요!\" Send it?")
    }

    @Test("A translation back without an ending gets one, so the question reads as a new sentence")
    func dialogBackTranslationGetsAnEnding() {
        let line = ReplyPreview.Line(language: "en", members: ["Emma Kang"], reading: .translated("I booked it", back: "예약했어요"))
        #expect(dialog([line], chat: "Emma Kang") == "Emma Kang will read it as \"예약했어요.\" Send it?")
    }

    @Test("A Japanese or Chinese translation back ends with 。", arguments: ["ja", "zh-Hans", "zh-Hant"])
    func dialogBackTranslationEndsInCJK(language: String) {
        #expect(ReplyPreviewDialog.sentence("予約しました", language: language) == "予約しました。")
        #expect(ReplyPreviewDialog.sentence("予約しました！", language: language) == "予約しました！")
    }

    @Test("When it can't be translated, Siri says it goes as written")
    func dialogOneToOneUntranslatable() {
        let line = ReplyPreview.Line(language: "en", members: ["Emma Kang"], reading: .untranslatable)
        #expect(dialog([line], chat: "Emma Kang") == "Emma Kang will see it as written. Send it?")
    }

    @Test("A group reading several languages is asked to look at the card")
    func dialogGroupSeveralLanguages() {
        let lines: [ReplyPreview.Line] = [
            .init(language: "en", members: ["Emma Kang", "Joon"], reading: .translated("I booked it!", back: "예약했어요!")),
            .init(language: "ja", members: ["佐藤ゆき"], reading: .translated("予約しました！", back: "예약했어요!")),
        ]
        #expect(dialog(lines, chat: "Family Trip") == "2 languages. Take a look before sending.")
    }

    @Test("When everyone reads it as written, Siri just asks to send it")
    func dialogEveryoneAsWritten() {
        let line = ReplyPreview.Line(language: "ko", members: ["한서연", "강민재"], reading: .asWritten)
        #expect(dialog([line], chat: "Family Group") == "Send \"예약했어요!\" to Family Group?")
    }

    @Test("With no one to read it yet, Siri just asks to send it")
    func dialogNoRecipients() {
        #expect(dialog([], chat: "Family Group") == "Send \"예약했어요!\" to Family Group?")
    }
}

// MARK: - Long chat summaries

@Suite("Long chat summaries")
struct ConversationChunkerTests {
    @Test("The token estimate stays above the model's own count, but not far above", arguments: [
        // Measured with SystemLanguageModel.tokenCount(for:) in the iOS 27 simulator.
        (String(repeating: "오늘 저녁에 삼겹살 어때? 좋아 몇 시에 볼까? ", count: 20), 342),
        (String(repeating: "Want to grab dinner tonight? Sure, where should we go? ", count: 20), 262),
    ])
    func estimateIsSafelyHigh(text: String, modelCount: Int) {
        let estimate = ConversationChunker.estimatedTokens(in: text)
        #expect(estimate >= modelCount)
        #expect(Double(estimate) <= Double(modelCount) * 1.5)
    }

    @Test("A chat is cut into consecutive parts within the budget, every line kept in order")
    func partsKeepEveryLineInOrder() {
        let lines = (1...40).map { "Mina: message number \($0) about the trip" }
        let parts = ConversationChunker.chunks(of: lines, budget: 60)

        #expect(parts.count > 1)
        #expect(Array(parts.joined()) == lines)
        #expect(parts.allSatisfy { part in part.reduce(0) { $0 + ConversationChunker.estimatedTokens(in: $1) } <= 60 })
    }

    @Test("A line too long for any part is cut short to fit one")
    func overlongLineIsCut() {
        let parts = ConversationChunker.chunks(of: ["short", String(repeating: "가", count: 500), "after"], budget: 100)

        #expect(parts.flatMap { $0 }.count == 3)
        #expect(parts.allSatisfy { part in part.reduce(0) { $0 + ConversationChunker.estimatedTokens(in: $1) } <= 100 })
    }

    @Test("A summary opens with its date and how much it covers, not a second title")
    func summaryHeading() {
        let heading = AIService.summaryHeading(date: "Oct 29", coverage: "12 messages")
        #expect(heading == "Oct 29 · 12 messages")
    }

    @Test("A summary written without the model opens with its date, and uses no emoji")
    func fallbackSummaryHasNoTitleOrEmoji() {
        let labels = AIService.summaryLabels(for: "en")
        let messages = [
            SummaryMessage(text: "Dinner on Saturday?", sender: "Sam", isFromCurrentUser: false, messageType: .text),
            SummaryMessage(text: "📷", sender: "Me", isFromCurrentUser: true, messageType: .image),
            SummaryMessage(text: "", sender: "Sam", isFromCurrentUser: false, messageType: .audio),
        ]
        let summary = AIService.fallbackSummary(
            messages: messages, textMessages: messages.compactMap(\.asText), labels: labels,
            participantList: "Me, Sam", fromMe: 1, fromOther: 2, dateStr: "Oct 29"
        )

        #expect(summary.components(separatedBy: "\n\n").first == "Oct 29")
        #expect(!summary.contains("Conversation Summary"))
        #expect(summary.unicodeScalars.allSatisfy { !$0.properties.isEmojiPresentation })
        #expect(summary.contains("• Image: 1"))
    }

    @Test("A summary is an overview, then a bold header over bullet lines for each section that has any")
    func summaryLayout() {
        let body = AIService.summaryBody(
            overview: " A trip to Jeju. ", keyTopics: ["Dates", " "], decisions: [],
            keyTopicsHeader: "Key Topics", decisionsHeader: "Decisions"
        )
        #expect(body == "A trip to Jeju.\n\n**Key Topics**\n• Dates")
        #expect(AIService.summaryBody(overview: " ", keyTopics: [], decisions: [], keyTopicsHeader: "K", decisionsHeader: "D") == nil)
    }

    @Test("A summary is dated the way the app's language writes dates")
    func summaryDateFollowsTheAppLanguage() throws {
        let date = try #require(Calendar(identifier: .gregorian).date(from: DateComponents(year: 2026, month: 10, day: 14, hour: 14, minute: 1)))
        #expect(AIService.summaryDate(date, language: "ko").contains("오후"))
        #expect(AIService.summaryDate(date, language: "en").contains("Oct"))
        #expect(AIService.summaryDate(date, language: "ja").contains("2026年10月14日"))
    }

    @Test("A short chat is read in one part")
    func shortChatIsOnePart() {
        #expect(ConversationChunker.chunks(of: ["Me: hi", "Mina: hello"], budget: AIService.summaryTranscriptBudget).count == 1)
    }
}

// MARK: - Message search

@MainActor
@Suite("Message search")
struct MessageSearchTests {
    private func text(_ words: String) -> Message { Message(text: words, isFromCurrentUser: false, chatRoomId: "room") }

    @Test("Messages are found by their words, ignoring case, accents and width")
    func findsWordsLoosely() {
        let cafe = text("Café at 7?")
        let wide = text("ＤＩＮＮＥＲ")
        let other = text("see you")
        #expect(MessageSearch.filter([cafe, wide, other], query: "CAFE").map(\.id) == [cafe.id])
        #expect(MessageSearch.filter([cafe, wide, other], query: "dinner").map(\.id) == [wide.id])
    }

    @Test("Voice transcripts, photo descriptions and file names can be found; videos and places can't")
    func findsWhatAttachmentsSay() {
        let voice = Message(audioData: Data([1]), duration: 2, isFromCurrentUser: true, chatRoomId: "room")
        voice.transcript = "see you at the beach"
        let photo = Message(imageData: Data([1]), isFromCurrentUser: true, chatRoomId: "room")
        photo.imageDescription = "A dog running on a beach."
        let file = Message(fileName: "beach-trip", fileExtension: "pdf", fileSize: 10, isFromCurrentUser: true, chatRoomId: "room")
        let place = Message(latitude: 1, longitude: 2, isFromCurrentUser: true, chatRoomId: "room")
        let video = Message(text: "beach video", isFromCurrentUser: true, chatRoomId: "room", messageType: .video)

        let found = MessageSearch.filter([voice, photo, file, place, video], query: "beach")

        #expect(found.map(\.id) == [voice.id, photo.id, file.id])
    }

    @Test("A blank search finds everything, and related terms widen a search")
    func blankAndWidenedSearches() {
        let dinner = text("Dinner tonight?")
        let lunch = text("Lunch tomorrow?")
        #expect(MessageSearch.filter([dinner, lunch], query: "  ").count == 2)
        #expect(MessageSearch.filter([dinner, lunch], query: "저녁", relatedTerms: ["dinner"]).map(\.id) == [dinner.id])
    }

    @Test("Related terms leave out the search itself, repeats and short Latin fragments")
    func relatedTermsAreCleaned() {
        let terms = ["Dinner", " dinner ", "저녁 약속", "a", "of", "밥", "\"supper\""]
        #expect(OnDeviceSearchExpander.cleaned(terms, excluding: "저녁 약속") == ["Dinner", "밥", "supper"])
    }

    @Test("A translation of the whole search is used word by word")
    func translationsAreSplitIntoWords() {
        #expect(OnDeviceSearchExpander.words(of: ["dinner appointment", "식사", "夕食の約束"]) == ["dinner", "appointment", "식사", "夕食の約束"])
    }

    @Test("Related terms are asked for in the search's language, then the chat's")
    func termsCoverTheSearchAndTheChat() {
        let chat = ["Want to grab dinner tonight?", "Sure, where should we go?", "How about the Italian place downtown?"]
            .map { SummaryMessage(text: $0, sender: "Sam", isFromCurrentUser: false, messageType: .text) }
        let names = OnDeviceSearchExpander.languageNames(for: "오늘 저녁 약속", in: chat)
        #expect(names.all == "Korean and English")
        #expect(names.others == "English")
        #expect(OnDeviceSearchExpander.languageNames(for: "dinner plans", in: chat).others == nil, "nothing to translate into")
    }
}

// MARK: - AI feature settings

@Suite("AI feature settings")
struct AIFeatureSettingsTests {
    @Test("A switch reads its default until it is set, then what was set")
    func switchFallsBackToItsDefault() throws {
        let key = "test-\(UUID().uuidString)"
        defer { UserDefaults.standard.removeObject(forKey: key) }
        let feature = AIFeatureSwitch(key: key, defaultValue: true)

        #expect(feature.isOn)
        UserDefaults.standard.set(false, forKey: key)
        #expect(!feature.isOn)
    }

    @Test("Every AI feature starts on, each under its own key")
    func everyFeatureStartsOn() {
        let switches = [AIFeatureSettings.summary, AIFeatureSettings.search, AIFeatureSettings.meetingNotes, AIFeatureSettings.replySuggestions]
        #expect(switches.allSatisfy { $0.defaultValue })
        #expect(Set(switches.map { $0.key }).count == switches.count)
    }
}

// MARK: - Photo descriptions

@Suite("Photo descriptions")
struct PhotoDescriptionTests {
    /// A blank `width` x `height` image, encoded as `type` with an optional EXIF orientation.
    private func encodedImage(width: Int, height: Int, type: String = "public.png", orientation: Int? = nil) throws -> Data {
        let context = try #require(CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                             space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.setFillColor(CGColor(red: 0.2, green: 0.5, blue: 0.9, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        let image = try #require(context.makeImage())
        let data = NSMutableData()
        let destination = try #require(CGImageDestinationCreateWithData(data, type as CFString, 1, nil))
        let properties = orientation.map { [kCGImagePropertyOrientation: $0] as CFDictionary }
        CGImageDestinationAddImage(destination, image, properties)
        #expect(CGImageDestinationFinalize(destination))
        return data as Data
    }

    @Test("A large photo is decoded small for the model")
    func largePhotosAreScaledDown() throws {
        let thumbnail = try #require(PhotoThumbnail.make(from: try encodedImage(width: 3000, height: 2000), maxPixelSize: 1024))
        #expect(thumbnail.width == 1024)
        #expect(abs(thumbnail.height - 683) <= 1)
    }

    @Test("A photo taken sideways is decoded upright")
    func rotatedPhotosAreDecodedUpright() throws {
        // Stored landscape, with EXIF saying to turn it a quarter turn to view it.
        let sideways = try encodedImage(width: 1200, height: 800, type: "public.jpeg", orientation: 6)
        let thumbnail = try #require(PhotoThumbnail.make(from: sideways, maxPixelSize: 600))
        #expect(thumbnail.height > thumbnail.width)
    }

    @Test("The request is written in the language the description should be in", arguments: [
        ("ko", "사진"), ("ja", "写真"), ("zh", "照片"), ("es", "foto"), ("en", "photo"), ("zh-Hans", "照片"), ("fr", "photo"),
    ])
    func requestIsInTheTargetLanguage(code: String, word: String) {
        #expect(OnDevicePhotoDescriber.request(for: code).contains(word))
    }

    @Test("Only the first line the model writes is kept")
    func descriptionIsOneLine() {
        #expect(OnDevicePhotoDescriber.cleaned("\n  A dog on a beach.  \n【日本語】ビーチの犬。") == "A dog on a beach.")
        #expect(OnDevicePhotoDescriber.cleaned(" \n ") == nil)
    }

    @Test("A described photo is spelled out for the model")
    func describedPhotoReadsAsWhatItShows() {
        let photo = SummaryMessage(text: "📷", sender: "Me", isFromCurrentUser: true, messageType: .image, imageDescription: "A dog on a beach.")
        #expect(photo.transcriptText == "[sent a photo: A dog on a beach.]")
    }
}

// MARK: - Auto replies

private struct FixedReplyWriter: ReplyWriting {
    let text: String?
    func reply(to conversation: [SummaryMessage], as partner: String, language: String?) async -> String? { text }
}

/// Remembers the chat it was shown and who it was asked to write as.
private actor RecordingReplyWriter: ReplyWriting {
    private(set) var seen: [SummaryMessage] = []
    private(set) var partner: String?
    private(set) var language: String?
    func reply(to conversation: [SummaryMessage], as partner: String, language: String?) async -> String? {
        seen = conversation
        self.partner = partner
        self.language = language
        return "ok"
    }
}

@MainActor
@Suite("Auto replies")
struct AutoReplyTests {
    private let context: ModelContext
    private let room = ChatRoom(name: "Mina")
    private let openChats = OpenChats()
    private let screen: FakeOpenChat

    init() throws {
        screen = FakeOpenChat(roomID: room.id)
        openChats.register(screen)
        let container = try ModelContainer(
            for: Message.self, ChatRoom.self,
            configurations: ModelConfiguration(isStoredInMemoryOnly: true)
        )
        context = ModelContext(container)
        context.insert(room)
        try context.save()
    }

    private func service(
        _ writers: [any ReplyWriting], pickMember: @escaping ([String]) -> String? = { $0.first },
        memberLanguage: @escaping (String) -> String? = { _ in nil },
        isBlocked: @escaping (String, ChatRoom) -> Bool = { _, _ in false }
    ) -> AutoResponseService {
        AutoResponseService(
            messageRepository: LocalMessageRepository(modelContext: context),
            chatRoomRepository: LocalChatRoomRepository(modelContext: context),
            writers: writers,
            pacing: .immediate,
            pickMember: pickMember,
            memberLanguage: memberLanguage,
            isBlocked: isBlocked,
            openChats: openChats
        )
    }

    private func say(_ text: String, minutesAgo: Double) throws {
        let message = Message(text: text, isFromCurrentUser: true, chatRoomId: room.id.uuidString)
        message.timestamp = Date().addingTimeInterval(-minutesAgo * 60)
        context.insert(message)
        try context.save()
    }

    @Test("The first writer that writes a reply wins, and the reply is saved and shown")
    func firstWrittenReplyIsSent() async throws {
        try say("Dinner at 7?", minutesAgo: 1)
        var typing: [Bool] = []

        try await service([FixedReplyWriter(text: nil), FixedReplyWriter(text: "Sounds good!"), FixedReplyWriter(text: "unused")])
            .generateResponse(for: room, onTypingChange: { typing.append($0) })

        #expect(typing == [true, false])
        #expect(screen.received.first?.text == "Sounds good!")
        #expect(screen.received.first?.sender == "Mina")
        #expect(screen.received.first?.isFromCurrentUser == false)
        #expect(room.lastMessage == "Sounds good!")
        let saved = try await LocalMessageRepository(modelContext: context).fetchMessages(for: room.id.uuidString, limit: 10, before: nil)
        #expect(saved.map(\.text) == ["Dinner at 7?", "Sounds good!"])
    }

    @Test("A reply counts as unread unless the user is looking at the chat", arguments: [true, false])
    func replyCountsAsUnread(isOnScreen: Bool) async throws {
        screen.isOnScreen = isOnScreen
        room.unreadCount = 1

        try await service([FixedReplyWriter(text: "hey")]).generateResponse(for: room, onTypingChange: { _ in })

        #expect(room.unreadCount == (isOnScreen ? 1 : 2))
        #expect(screen.received.map(\.text) == ["hey"], "an open chat shows it even behind another tab")
    }

    @Test("A blocked person doesn't answer, and in a group someone else does")
    func blockedPeopleDontAnswer() async throws {
        let blocked: (String, ChatRoom) -> Bool = { name, _ in name == "Mina" || name == "Jisoo" }
        var typing: [Bool] = []
        try await service([FixedReplyWriter(text: "hey")], isBlocked: blocked).generateResponse(for: room, onTypingChange: { typing.append($0) })
        #expect(screen.received.isEmpty && typing.isEmpty)

        room.memberNames = ["Jisoo", "Minho"]
        try await service([FixedReplyWriter(text: "hey")], isBlocked: blocked).generateResponse(for: room, onTypingChange: { _ in })
        #expect(screen.received.map(\.sender) == ["Minho"])
    }

    @Test("Someone blocked while typing doesn't get their reply through")
    func blockingWhileTyping() async throws {
        var isBlocked = false
        try await service([FixedReplyWriter(text: "hey")], isBlocked: { _, _ in isBlocked })
            .generateResponse(for: room, onTypingChange: { typing in if typing { isBlocked = true } })
        #expect(screen.received.isEmpty)
        #expect(try context.fetchCount(FetchDescriptor<Message>()) == 0)
    }

    @Test("A chat deleted while the other side types gets no reply")
    func chatDeletedMeanwhile() async throws {
        let context = context, room = room
        try await service([FixedReplyWriter(text: "hey")]).generateResponse(for: room, onTypingChange: { typing in
            guard typing else { return }
            context.delete(room)
            try? context.save()
        })
        #expect(try context.fetchCount(FetchDescriptor<Message>()) == 0)
    }

    @Test("Writers don't see a message that is still scheduled")
    func writersDontSeeScheduledMessages() async throws {
        try say("first", minutesAgo: 3)
        let later = Message(text: "surprise", isFromCurrentUser: true, chatRoomId: room.id.uuidString)
        later.isPendingScheduled = true
        context.insert(later)
        let writer = RecordingReplyWriter()

        try await service([writer]).generateResponse(for: room, onTypingChange: { _ in })

        #expect(await writer.seen.map(\.text) == ["first"])
    }

    @Test("In a group chat a member answers, not the group")
    func groupReplyComesFromAMember() async throws {
        room.memberNames = ["Jisoo", "Minho"]
        try say("Dinner at 7?", minutesAgo: 1)
        let writer = RecordingReplyWriter()

        try await service([writer], pickMember: { $0.last }).generateResponse(for: room, onTypingChange: { _ in })

        #expect(screen.received.first?.sender == "Minho")
        #expect(await writer.partner == "Minho")
    }

    @Test("A member who writes another language answers in it")
    func memberAnswersInTheirLanguage() async throws {
        room.memberNames = ["佐藤ゆき", "Minho"]
        try say("Dinner at 7?", minutesAgo: 1)
        let writer = RecordingReplyWriter()

        try await service([writer], pickMember: { $0.first }, memberLanguage: { $0 == "佐藤ゆき" ? "ja" : nil })
            .generateResponse(for: room, onTypingChange: { _ in })

        #expect(await writer.partner == "佐藤ゆき")
        #expect(await writer.language == "ja")
    }

    @Test("Stock replies are in the language they are asked for")
    func cannedReplyInAskedLanguage() async throws {
        let chat = [SummaryMessage(text: "Dinner at 7 tonight?", sender: "Me", isFromCurrentUser: true, messageType: .text)]
        let reply = try #require(await CannedReplyWriter(fallbackLanguage: "en").reply(to: chat, as: "Yuki", language: "ja"))
        #expect(CannedReplyWriter.replies["ja"]?.contains(reply) == true)
    }

    @Test("The sample study group's members write Japanese and Spanish")
    func sampleGroupIsMultilingual() throws {
        let members = try #require(TestData.groupMembers["study_group"])
        #expect(Set(members.compactMap(TestData.language(of:))) == ["ja", "es"])
    }

    @Test("The other side of a chat is a member in a group and the room's name otherwise")
    func otherSideSender() {
        let oneToOne = ChatRoom(name: "Mina")
        #expect(oneToOne.otherSideSender() == "Mina")
        let group = ChatRoom(name: "Family")
        group.memberNames = ["Jisoo", "Minho"]
        #expect(["Jisoo", "Minho"].contains(group.otherSideSender()))
        #expect(group.otherSideSender(pickingFrom: { $0.first }) == "Jisoo")
        #expect(group.otherSideSender(excluding: { $0 == "Jisoo" }, pickingFrom: { $0.first }) == "Minho")
        #expect(group.otherSideSender(excluding: { _ in true }) == nil)
    }

    @Test("A room's person and group icons exist in SF Symbols")
    func roomSymbolsExist() {
        #expect(UIImage(systemName: ChatRoom.personSymbol) != nil)
        #expect(UIImage(systemName: ChatRoom.groupSymbol) != nil)
    }

    @Test("Writers see the chat so far, oldest first")
    func writersSeeTheChatInOrder() async throws {
        try say("first", minutesAgo: 3)
        try say("second", minutesAgo: 2)
        try say("third", minutesAgo: 1)
        let writer = RecordingReplyWriter()

        try await service([writer]).generateResponse(for: room, onTypingChange: { _ in })

        #expect(await writer.seen.map(\.text) == ["first", "second", "third"])
    }

    @Test("In a disappearing chat the reply disappears too")
    func replyFollowsDisappearingSetting() async throws {
        room.disappearingDuration = 60
        try say("hi", minutesAgo: 1)

        try await service([FixedReplyWriter(text: "hey")]).generateResponse(for: room, onTypingChange: { _ in })

        #expect(screen.received.first?.isDisappearing == true)
        #expect(screen.received.first?.disappearAfterSeconds == 60)
    }

    @Test("Stock replies are in the language the user writes in", arguments: [
        ("오늘 저녁에 뭐 먹을까요?", "ko"),
        ("What should we have for dinner tonight?", "en"),
        ("今夜は何を食べようか？", "ja"),
        ("我们今晚吃什么？", "zh"),
        ("¿Qué cenamos esta noche?", "es"),
    ])
    func stockRepliesFollowTheChatsLanguage(text: String, language: String) async throws {
        let chat = [SummaryMessage(text: text, sender: "Me", isFromCurrentUser: true, messageType: .text)]
        let reply = try #require(await CannedReplyWriter(fallbackLanguage: "en").reply(to: chat, as: "Mina"))
        #expect(CannedReplyWriter.replies[language]?.contains(reply) == true)
    }

    @Test("A message too short to tell is read together with the user's earlier ones")
    func shortMessagesUseTheEarlierOnes() {
        func chat(_ texts: String...) -> [SummaryMessage] {
            texts.map { SummaryMessage(text: $0, sender: "Me", isFromCurrentUser: true, messageType: .text) }
        }
        #expect(ConversationLanguage.of(chat("ok")) == nil)
        #expect(ConversationLanguage.of(chat("내일 몇 시에 만날까?", "ok")) == .korean)
        #expect(ConversationLanguage.of(chat("내일 몇 시에 만날까?", "Sounds great, see you there!")) == .english)

        let addressed = [SummaryMessage(text: "明日の会議、10時からで大丈夫？", sender: "Yuki", isFromCurrentUser: false, messageType: .text)]
        #expect(ConversationLanguage.of(addressed) == .japanese, "before the user writes, the chat's language is what they were written to in")
    }

    @Test("Attachments are spelled out for the model rather than left as an emoji")
    func attachmentsReadAsWhatWasSent() {
        let photo = SummaryMessage(text: "📷", sender: "Me", isFromCurrentUser: true, messageType: .image)
        let words = SummaryMessage(text: "see you", sender: "Me", isFromCurrentUser: true, messageType: .text)
        #expect(photo.transcriptText == "[sent a photo]")
        #expect(words.transcriptText == "see you")
    }

    @Test("With no text to go by, stock replies are in the app's language")
    func stockRepliesFallBackToTheAppLanguage() async throws {
        let reply = try #require(await CannedReplyWriter(fallbackLanguage: "ja").reply(to: [], as: "Mina"))
        #expect(CannedReplyWriter.replies["ja"]?.contains(reply) == true)
    }

    @Test("A model reply loses the speaker label and wrapping quotes", arguments: [
        ("You: Sounds good!", "Sounds good!"),
        ("Mina: \"See you at 7\"", "See you at 7"),
        ("“Sure thing”", "Sure thing"),
        ("\"Hi\" and \"bye\"", "\"Hi\" and \"bye\""),
        ("   ", nil),
    ] as [(String, String?)])
    func modelReplyIsCleaned(raw: String, expected: String?) {
        #expect(OnDeviceReplyWriter.cleaned(raw, partner: "Mina") == expected)
    }
}

// MARK: - ChatViewModel

/// Stands in for the simulated reply so a test doesn't receive a message seconds later.
/// Stands in for a chat's screen.
@MainActor
private final class FakeOpenChat: OpenChat {
    let roomID: UUID
    var isOnScreen = true
    private(set) var received: [Message] = []
    private(set) var sent: [Message] = []

    init(roomID: UUID) { self.roomID = roomID }
    func receive(_ message: Message) { received.append(message) }
    func showSent(_ scheduled: [Message]) { sent += scheduled }
}

@MainActor
private struct SilentAutoResponder: AutoResponding {
    func generateResponse(
        for chatRoom: ChatRoom,
        onTypingChange: @escaping (Bool) -> Void
    ) async throws {}
}

/// Notes the newest message as it stood each time the other side was asked to answer.
@MainActor
private final class RecordingAutoResponder: AutoResponding {
    weak var viewModel: ChatViewModel?
    private(set) var lastMessageWhenAsked: [SummaryMessage?] = []

    func generateResponse(
        for chatRoom: ChatRoom,
        onTypingChange: @escaping (Bool) -> Void
    ) async throws {
        lastMessageWhenAsked.append(viewModel?.messages.last.map(SummaryMessage.init))
    }
}

/// Stands in for on-device search expansion; a query's lookup can be slowed down.
private struct FixedExpander: SearchQueryExpanding {
    var terms: [String: [String]] = [:]
    var delays: [String: Duration] = [:]
    func relatedTerms(for query: String, in conversation: [SummaryMessage]) async -> [String] {
        try? await Task.sleep(for: delays[query] ?? .zero)
        return terms[query] ?? []
    }
}

/// Stands in for on-device photo descriptions.
private struct FixedDescriber: PhotoDescribing {
    var sentence: String?
    func describe(_ imageData: Data, languageCode: String) async -> String? { sentence }
}

/// Stands in for on-device transcription.
private struct FixedTranscriber: VoiceTranscribing {
    var words: String?
    var delay: Duration = .zero
    func transcribe(_ audio: Data, languageCode: String) async -> String? {
        try? await Task.sleep(for: delay)
        return words
    }
}

/// Stands in for the on-device model's reply suggestions.
private struct FixedSuggester: ReplySuggesting {
    var replies: [String] = []
    func suggestions(for conversation: [SummaryMessage]) async -> [String] { replies }
}

@Suite("Delayed reply suggestions")
struct DelayedReplySuggesterTests {
    @Test("Suggestions are held back only when the launch arguments ask for it")
    func delayComesFromDefaults() throws {
        let name = "DelayedReplySuggesterTests-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }

        #expect(DelayedReplySuggester.wrapping(FixedSuggester(), defaults: defaults) is FixedSuggester)
        defaults.set("10", forKey: DelayedReplySuggester.delayKey)
        let delayed = try #require(DelayedReplySuggester.wrapping(FixedSuggester(), defaults: defaults) as? DelayedReplySuggester)
        #expect(delayed.delay == .seconds(10))
    }

    @Test("The suggestions arrive unchanged after the delay")
    func suggestionsPassThrough() async {
        let suggester = DelayedReplySuggester(base: FixedSuggester(replies: ["Sure"]), delay: .milliseconds(50))
        let start = ContinuousClock.now
        #expect(await suggester.suggestions(for: []) == ["Sure"])
        #expect(ContinuousClock.now - start >= .milliseconds(50))
    }

    @Test("A cancelled request returns nothing")
    func cancelledRequestIsEmpty() async {
        let suggester = DelayedReplySuggester(base: FixedSuggester(replies: ["Sure"]), delay: .seconds(60))
        let request = Task { await suggester.suggestions(for: []) }
        request.cancel()
        #expect(await request.value.isEmpty)
    }
}

/// Waits for state a view model updates from its own tasks, such as the load it starts on init.
@MainActor
private func eventually(within timeout: Duration = .seconds(2), _ condition: () -> Bool) async -> Bool {
    let deadline = ContinuousClock.now + timeout
    while !condition() {
        guard ContinuousClock.now < deadline else { return false }
        try? await Task.sleep(for: .milliseconds(10))
    }
    return true
}

@MainActor
@Suite("ChatViewModel")
struct ChatViewModelTests {

    private func makeContext() throws -> ModelContext {
        let container = try ModelContainer(
            for: Message.self, ChatRoom.self,
            configurations: ModelConfiguration(isStoredInMemoryOnly: true)
        )
        return ModelContext(container)
    }

    private func makeRoom(in context: ModelContext) throws -> ChatRoom {
        let room = ChatRoom(name: "Room")
        context.insert(room)
        try context.save()
        return room
    }

    private let attachmentFiles: DiskAttachmentFileStore

    init() throws {
        attachmentFiles = DiskAttachmentFileStore(documentsDirectory: try makeTemporaryDocuments())
    }

    private func makeViewModel(
        _ context: ModelContext, room: ChatRoom,
        autoResponder: AutoResponding? = nil,
        suggester: ReplySuggesting = FixedSuggester(), suggestionsEnabled: Bool = true,
        transcriber: VoiceTranscribing = FixedTranscriber(),
        describer: PhotoDescribing = FixedDescriber(),
        expander: SearchQueryExpanding = FixedExpander(), searchByMeaning: Bool = true
    ) -> ChatViewModel {
        ChatViewModel(
            messageRepository: LocalMessageRepository(modelContext: context, attachmentFiles: attachmentFiles),
            chatRoomRepository: LocalChatRoomRepository(modelContext: context, attachmentFiles: attachmentFiles),
            chatRoom: room,
            autoResponder: autoResponder ?? SilentAutoResponder(),
            replySuggester: suggester,
            replySuggestionsEnabled: { suggestionsEnabled },
            voiceTranscriber: transcriber,
            photoDescriber: describer,
            searchExpander: expander,
            searchByMeaningEnabled: { searchByMeaning }
        )
    }

    @Test("A summary reads past the page on screen, up to its limit")
    func summaryReadsBeyondTheLoadedPage() async throws {
        let context = try makeContext()
        let room = try makeRoom(in: context)
        let start = Date().addingTimeInterval(-10_000)
        for index in 0..<120 {
            let message = Message(text: "message \(index)", isFromCurrentUser: index % 2 == 0, chatRoomId: room.id.uuidString)
            message.timestamp = start.addingTimeInterval(Double(index))
            context.insert(message)
        }
        try context.save()
        let viewModel = makeViewModel(context, room: room)
        await viewModel.loadMessages()

        let everything = await viewModel.recentConversation(limit: 300)
        let latest = await viewModel.recentConversation(limit: 80)

        #expect(viewModel.messages.count == 50, "only a page is on screen")
        #expect(everything.map(\.text) == (0..<120).map { "message \($0)" })
        #expect(latest.first?.text == "message 40")
        #expect(latest.count == 80)
    }

    @Test("Searching by meaning also finds messages that say it differently")
    func searchByMeaningFindsRelatedWords() async throws {
        let context = try makeContext()
        let room = try makeRoom(in: context)
        try receive("Dinner tonight at 7?", in: room, context: context)
        try receive("see you", in: room, context: context)
        let viewModel = makeViewModel(context, room: room, expander: FixedExpander(terms: ["저녁 약속": ["dinner"]]))
        await viewModel.loadMessages()
        #expect(viewModel.searchResults(for: "저녁 약속").isEmpty, "the words as typed match nothing")

        await viewModel.expandSearch(for: "저녁 약속", after: .zero)

        #expect(viewModel.relatedSearchTerms == ["dinner"])
        #expect(viewModel.searchResults(for: "저녁 약속").map(\.text) == ["Dinner tonight at 7?"])
        #expect(!viewModel.isExpandingSearch)
    }

    @Test("With searching by meaning off, search still matches the words as typed")
    func searchByMeaningCanBeTurnedOff() async throws {
        let context = try makeContext()
        let room = try makeRoom(in: context)
        try receive("Dinner tonight at 7?", in: room, context: context)
        let viewModel = makeViewModel(context, room: room, expander: FixedExpander(terms: ["저녁 약속": ["dinner"]]), searchByMeaning: false)
        await viewModel.loadMessages()

        await viewModel.expandSearch(for: "저녁 약속", after: .zero)

        #expect(viewModel.relatedSearchTerms.isEmpty)
        #expect(viewModel.searchResults(for: "저녁 약속").isEmpty)
        #expect(viewModel.searchResults(for: "dinner").count == 1)
    }

    @Test("A lookup that returns after a newer search started is ignored")
    func staleSearchLookupIsIgnored() async throws {
        let context = try makeContext()
        let room = try makeRoom(in: context)
        let expander = FixedExpander(terms: ["old query": ["old"], "new query": ["new"]], delays: ["old query": .milliseconds(300)])
        let viewModel = makeViewModel(context, room: room, expander: expander)

        let older = Task { await viewModel.expandSearch(for: "old query", after: .zero) }
        try await Task.sleep(for: .milliseconds(50)) // the older lookup is under way
        await viewModel.expandSearch(for: "new query", after: .zero)
        await older.value

        #expect(viewModel.relatedSearchTerms == ["new"])
        #expect(!viewModel.isExpandingSearch)
    }

    @Test("A photo is described, and the other side answers once the description is in")
    func photoIsDescribedBeforeTheReply() async throws {
        let context = try makeContext()
        let room = try makeRoom(in: context)
        let responder = RecordingAutoResponder()
        let viewModel = makeViewModel(context, room: room, autoResponder: responder, describer: FixedDescriber(sentence: "A dog running on a beach."))
        responder.viewModel = viewModel

        await viewModel.sendImage(Data([0x01])).value

        #expect(viewModel.messages.last?.imageDescription == "A dog running on a beach.")
        #expect(try context.fetch(FetchDescriptor<Message>()).first?.imageDescription == "A dog running on a beach.")
        #expect(await eventually { responder.lastMessageWhenAsked.map { $0?.imageDescription } == ["A dog running on a beach."] })
    }

    @Test("A voice message is written down, and the other side answers once the words are in")
    func voiceMessageIsTranscribedBeforeTheReply() async throws {
        let context = try makeContext()
        let room = try makeRoom(in: context)
        let responder = RecordingAutoResponder()
        let viewModel = makeViewModel(context, room: room, autoResponder: responder, transcriber: FixedTranscriber(words: "Let's meet at 7"))
        responder.viewModel = viewModel

        await viewModel.sendVoiceMessage(audioData: Data([0x01]), duration: 2).value

        #expect(viewModel.messages.last?.transcript == "Let's meet at 7")
        #expect(try context.fetch(FetchDescriptor<Message>()).first?.transcript == "Let's meet at 7")
        #expect(await eventually { responder.lastMessageWhenAsked.map { $0?.transcript } == ["Let's meet at 7"] })
    }

    @Test("A voice message shows as being transcribed until its words are in")
    func voiceMessageIsMarkedWhileTranscribing() async throws {
        let context = try makeContext()
        let room = try makeRoom(in: context)
        let viewModel = makeViewModel(context, room: room, transcriber: FixedTranscriber(words: "hi", delay: .milliseconds(300)))

        let sending = viewModel.sendVoiceMessage(audioData: Data([0x01]), duration: 1)

        #expect(await eventually { viewModel.messages.last.map { viewModel.transcribingMessageIDs.contains($0.id) } == true })
        await sending.value
        #expect(viewModel.transcribingMessageIDs.isEmpty)
        #expect(viewModel.messages.last?.transcript == "hi")
    }

    @Test("A voice message whose words can't be made out is still sent and answered")
    func untranscribedVoiceMessageIsStillAnswered() async throws {
        let context = try makeContext()
        let room = try makeRoom(in: context)
        let responder = RecordingAutoResponder()
        let viewModel = makeViewModel(context, room: room, autoResponder: responder, transcriber: FixedTranscriber(words: nil))
        responder.viewModel = viewModel

        await viewModel.sendVoiceMessage(audioData: Data([0x01]), duration: 2).value

        #expect(viewModel.messages.count == 1)
        #expect(viewModel.messages.last?.transcript == nil)
        #expect(await eventually { responder.lastMessageWhenAsked.count == 1 })
        #expect(responder.lastMessageWhenAsked.first??.transcript == nil)
    }

    private func receive(_ text: String, in room: ChatRoom, context: ModelContext) throws {
        context.insert(Message(text: text, isFromCurrentUser: false, sender: room.name, chatRoomId: room.id.uuidString))
        try context.save()
    }

    @Test("Replies are suggested while the other side has the last word, and cleared once the user answers")
    func replySuggestionsFollowTheLastSpeaker() async throws {
        let context = try makeContext()
        let room = try makeRoom(in: context)
        try receive("Dinner at 7?", in: room, context: context)
        let viewModel = makeViewModel(context, room: room, suggester: FixedSuggester(replies: ["Sure!", "Can't tonight"]))

        #expect(await eventually { viewModel.replySuggestions == ["Sure!", "Can't tonight"] })

        viewModel.newMessageText = "Sure!"
        await viewModel.sendMessage()?.value
        #expect(viewModel.replySuggestions.isEmpty)
        #expect(viewModel.refreshReplySuggestions() == nil, "the user spoke last, so there is nothing to answer")
    }

    @Test("With suggestions turned off in settings, none are asked for")
    func replySuggestionsCanBeTurnedOff() async throws {
        let context = try makeContext()
        let room = try makeRoom(in: context)
        try receive("Dinner at 7?", in: room, context: context)
        let viewModel = makeViewModel(context, room: room, suggester: FixedSuggester(replies: ["Sure!"]), suggestionsEnabled: false)

        await viewModel.loadMessages()

        #expect(viewModel.refreshReplySuggestions() == nil)
        #expect(viewModel.replySuggestions.isEmpty)
    }

    @Test("Model suggestions are trimmed, kept short, deduplicated and capped at three")
    func replySuggestionsAreCleaned() {
        let suggestions = [String(repeating: "a", count: 61), " Sure! ", "\"sure!\"", "", "Can't tonight", "What time?", "Maybe later"]
        #expect(OnDeviceReplySuggester.cleaned(suggestions) == ["Sure!", "Can't tonight", "What time?"])
    }

    @Test("Sending text shows it in the conversation and as the chat list preview")
    func sendMessageUpdatesConversationAndPreview() async throws {
        let context = try makeContext()
        let room = try makeRoom(in: context)
        let viewModel = makeViewModel(context, room: room)

        viewModel.newMessageText = "See you at 7"
        let task = try #require(viewModel.sendMessage())
        await task.value

        #expect(viewModel.messages.map(\.text) == ["See you at 7"])
        #expect(room.lastMessage == "See you at 7")
        #expect(viewModel.newMessageText.isEmpty)
    }

    @Test("Whitespace-only input is not sent")
    func blankMessageIsIgnored() async throws {
        let context = try makeContext()
        let room = try makeRoom(in: context)
        let viewModel = makeViewModel(context, room: room)

        viewModel.newMessageText = "   \n"

        #expect(viewModel.sendMessage() == nil)
        #expect(try context.fetchCount(FetchDescriptor<Message>()) == 0)
    }

    @Test("A sent video appears in the conversation immediately and is persisted")
    func sendVideoAppearsImmediately() async throws {
        let context = try makeContext()
        let room = try makeRoom(in: context)
        let viewModel = makeViewModel(context, room: room)
        let videoData = Data([0x00, 0x01, 0x02])

        await viewModel.sendVideo(videoData).value

        let sent = try #require(viewModel.messages.last)
        #expect(viewModel.messages.count == 1)
        #expect(sent.messageType == .video)
        #expect(sent.videoData == videoData)
        #expect(sent.fileExtension == AttachmentPreviewer.fallbackVideoExtension)
        #expect(room.lastMessage == sent.text)
        #expect(try context.fetchCount(FetchDescriptor<Message>()) == 1)
    }

    @Test("A sent video keeps its container format so it can be played back")
    func sendVideoRecordsExtension() async throws {
        let context = try makeContext()
        let viewModel = makeViewModel(context, room: try makeRoom(in: context))

        await viewModel.sendVideo(Data([0x00]), fileExtension: "mp4").value

        #expect(viewModel.messages.last?.fileExtension == "mp4")
    }

    @Test("The room's disappearing timer applies to every kind of message sent")
    func disappearingTimerAppliesToAllMessageTypes() async throws {
        let context = try makeContext()
        let room = try makeRoom(in: context)
        room.disappearingDuration = 60
        let viewModel = makeViewModel(context, room: room)

        viewModel.newMessageText = "hello"
        await viewModel.sendMessage()?.value
        await viewModel.sendImage(Data([0x01])).value
        await viewModel.sendVideo(Data([0x02])).value
        await viewModel.sendVoiceMessage(audioData: Data([0x03]), duration: 1).value
        await viewModel.sendFile(fileName: "a", fileExtension: "txt", fileSize: 1).value
        await viewModel.sendLocationMessage(latitude: 37.5, longitude: 127.0).value

        #expect(viewModel.messages.count == 6)
        for message in viewModel.messages {
            #expect(message.isDisappearing, "\(message.messageType) should disappear")
            #expect(message.disappearAfterSeconds == 60, "\(message.messageType) should use the room's timer")
        }
    }

    @Test("A sent file appears in the conversation immediately with its stored path")
    func sendFileAppearsImmediately() async throws {
        let context = try makeContext()
        let room = try makeRoom(in: context)
        let viewModel = makeViewModel(context, room: room)

        await viewModel.sendFile(fileName: "report", fileExtension: "pdf", fileSize: 2048, fileURL: "/tmp/report.pdf").value

        let sent = try #require(viewModel.messages.last)
        #expect(sent.messageType == .file)
        #expect(sent.fileName == "report")
        #expect(sent.fileExtension == "pdf")
        #expect(sent.fileSize == 2048)
        #expect(sent.fileURL == "/tmp/report.pdf")
        #expect(!room.lastMessage.isEmpty)
    }

    @Test("A scheduled message waits in the conversation without moving the chat list preview")
    func scheduledMessageWaits() async throws {
        let context = try makeContext()
        let room = try makeRoom(in: context)
        let viewModel = makeViewModel(context, room: room)

        await viewModel.scheduleMessage("  good morning ", sendAt: Date().addingTimeInterval(3600))?.value

        let pending = try #require(viewModel.messages.first)
        #expect(pending.text == "good morning")
        #expect(pending.isPendingScheduled)
        #expect(room.lastMessage.isEmpty)
        #expect(await viewModel.recentConversation(limit: 10).isEmpty, "the AI features don't read it yet")
        viewModel.markSentMessagesAsRead()
        #expect(!pending.isRead)
    }

    @Test("A scheduled message that went out moves to the end of the open chat, and is answered")
    func sentScheduledMessageMoves() async throws {
        let context = try makeContext()
        let room = try makeRoom(in: context)
        let responder = RecordingAutoResponder()
        let viewModel = makeViewModel(context, room: room, autoResponder: responder)
        await viewModel.scheduleMessage("good morning", sendAt: Date().addingTimeInterval(60))?.value
        viewModel.newMessageText = "typed meanwhile"
        await viewModel.sendMessage()?.value
        let scheduled = try #require(viewModel.messages.first { $0.isPendingScheduled })
        _ = await eventually { responder.lastMessageWhenAsked.count == 1 }

        scheduled.isPendingScheduled = false
        scheduled.timestamp = Date().addingTimeInterval(61)
        viewModel.showSent([scheduled])

        #expect(viewModel.messages.map(\.text) == ["typed meanwhile", "good morning"])
        #expect(await eventually { responder.lastMessageWhenAsked.count == 2 })
    }

    @Test("A caption is sent as its own message after the photo, and the two get one answer")
    func captionFollowsThePhoto() async throws {
        let context = try makeContext()
        let room = try makeRoom(in: context)
        let responder = RecordingAutoResponder()
        let viewModel = makeViewModel(context, room: room, autoResponder: responder)

        let photo = viewModel.sendImage(Data([0x01]))
        await viewModel.sendCaption("  our dog ")?.value
        await photo.value

        #expect(viewModel.messages.map(\.messageType) == [.image, .text])
        #expect(viewModel.messages.last?.text == "our dog")
        #expect(room.lastMessage == "our dog")
        #expect(viewModel.sendCaption("  ") == nil)
        #expect(await eventually { responder.lastMessageWhenAsked.count == 1 })
        try await Task.sleep(for: .milliseconds(50))
        #expect(responder.lastMessageWhenAsked.count == 1)
    }

    @Test("Deleting or editing the newest message updates the chat list preview")
    func previewFollowsDeletionAndEditing() async throws {
        let context = try makeContext()
        let room = try makeRoom(in: context)
        let viewModel = makeViewModel(context, room: room)
        for text in ["one", "two", "three"] {
            viewModel.newMessageText = text
            await viewModel.sendMessage()?.value
        }

        await viewModel.deleteMessage(viewModel.messages[2], forEveryone: true).value
        #expect(room.lastMessage == "two")
        await viewModel.deleteMessage(viewModel.messages[1]).value
        #expect(room.lastMessage == "one")
        await viewModel.editMessage(viewModel.messages[0], newText: "uno")?.value
        #expect(room.lastMessage == "uno")
        await viewModel.deleteExpiredMessages(viewModel.messages).value
        #expect(room.lastMessage.isEmpty)
    }

    @Test("Coming back to an open chat clears what arrived while another tab covered it")
    func returningToTheChatClearsUnread() async throws {
        let context = try makeContext()
        let room = try makeRoom(in: context)
        let viewModel = makeViewModel(context, room: room)
        viewModel.appeared()
        viewModel.disappeared()
        #expect(!viewModel.isOnScreen)
        _ = await eventually { room.unreadCount == 0 }
        room.unreadCount = 2

        viewModel.appeared()

        #expect(viewModel.isOnScreen)
        #expect(await eventually { room.unreadCount == 0 })
    }

    @Test("A reply that the first load already picked up isn't shown twice")
    func receivedReplyIsShownOnce() async throws {
        let context = try makeContext()
        let room = try makeRoom(in: context)
        try receive("hey", in: room, context: context)
        let viewModel = makeViewModel(context, room: room)
        await viewModel.loadMessages()

        viewModel.receive(try #require(viewModel.messages.first))

        #expect(viewModel.messages.count == 1)
    }

    @Test("Reactions and bookmarks are saved")
    func reactionAndBookmarkPersist() async throws {
        let context = try makeContext()
        let room = try makeRoom(in: context)
        let viewModel = makeViewModel(context, room: room)
        viewModel.newMessageText = "hi"
        await viewModel.sendMessage()?.value
        let message = try #require(viewModel.messages.first)

        await viewModel.toggleReaction("👍", on: message, from: "me").value
        await viewModel.toggleBookmark(message).value

        #expect(!context.hasChanges, "both edits were saved")
        #expect(message.hasReaction("👍", from: "me"))
        #expect(message.isBookmarked)

        await viewModel.toggleReaction("👍", on: message, from: "me").value
        #expect(!context.hasChanges)
        #expect(message.reactions.isEmpty, "the same emoji again takes it back")
    }

    @Test("A reply finds the message it answers, even one further back than what is loaded")
    func replyFindsItsOriginal() async throws {
        let context = try makeContext()
        let room = try makeRoom(in: context)
        let start = Date(timeIntervalSince1970: 1_000)
        let original = Message(text: "original", isFromCurrentUser: false, sender: "Mina", chatRoomId: room.id.uuidString)
        original.timestamp = start
        context.insert(original)
        for index in 1...60 {
            let filler = Message(text: "\(index)", isFromCurrentUser: true, chatRoomId: room.id.uuidString)
            filler.timestamp = start.addingTimeInterval(Double(index))
            context.insert(filler)
        }
        let reply = Message(text: "reply", isFromCurrentUser: true, chatRoomId: room.id.uuidString, replyToMessageId: original.id)
        reply.timestamp = start.addingTimeInterval(100)
        context.insert(reply)
        try context.save()
        let viewModel = makeViewModel(context, room: room)

        await viewModel.loadMessages()
        #expect(!viewModel.messages.contains { $0.id == original.id })
        #expect(viewModel.original(answeredBy: reply)?.text == "original")
        #expect(viewModel.original(answeredBy: original) == nil, "not a reply")

        await viewModel.loadMoreMessages()
        #expect(viewModel.original(answeredBy: reply)?.id == original.id)

        viewModel.deleteMessage(original)
        #expect(viewModel.original(answeredBy: reply) == nil, "a deleted message is no longer quoted")
    }

    @Test("A disappeared message is no longer quoted, even one further back than what is loaded", arguments: [2, 60])
    func expiredOriginalIsNotQuoted(messagesSince count: Int) async throws {
        let context = try makeContext()
        let room = try makeRoom(in: context)
        let roomID = room.id.uuidString
        let start = Date(timeIntervalSinceNow: -1_000)
        let original = Message(text: "secret", isFromCurrentUser: false, sender: "Mina", chatRoomId: roomID)
        original.timestamp = start
        original.isDisappearing = true
        original.disappearAfterSeconds = 5_000
        context.insert(original)
        for index in 1...count {
            let filler = Message(text: "\(index)", isFromCurrentUser: true, chatRoomId: roomID)
            filler.timestamp = start.addingTimeInterval(Double(index))
            context.insert(filler)
        }
        let reply = Message(text: "reply", isFromCurrentUser: true, chatRoomId: roomID, replyToMessageId: original.id)
        reply.timestamp = start.addingTimeInterval(100)
        context.insert(reply)
        try context.save()
        let viewModel = makeViewModel(context, room: room)
        // The load that opening the chat starts, so it can't finish in the middle of the deletion.
        while viewModel.messages.isEmpty { await Task.yield() }
        await viewModel.loadMessages()
        #expect(viewModel.original(answeredBy: reply)?.text == "secret", "its time isn't up yet")
        #expect(viewModel.expiredMessages().isEmpty)

        original.disappearAfterSeconds = 10
        #expect(viewModel.original(answeredBy: reply) == nil, "hidden even before it is deleted")
        let expired = viewModel.expiredMessages()
        #expect(expired.map(\.id) == [original.id])

        await viewModel.deleteExpiredMessages(expired).value
        #expect(viewModel.expiredMessages().isEmpty)
        #expect(viewModel.original(answeredBy: reply) == nil)
        #expect(try !context.fetch(FetchDescriptor<Message>()).contains { $0.text == "secret" })
    }

    @Test("A row wraps when the next view doesn't fit, and never drops one that is too wide")
    func wrappingRowLines() {
        #expect(WrappingRow.lines(widths: [50, 50, 50], spacing: 10, in: 170) == [0..<3])
        #expect(WrappingRow.lines(widths: [50, 50, 50], spacing: 10, in: 169) == [0..<2, 2..<3])
        #expect(WrappingRow.lines(widths: [200, 50], spacing: 10, in: 100) == [0..<1, 1..<2])
        #expect(WrappingRow.lines(widths: [], spacing: 10, in: 100).isEmpty)
    }

    @Test("Reactions keep the picker's order, count people and know the reader's own")
    func reactionList() {
        let list = MessageReaction.list(["🎉": ["sam"], "👍": ["me", "sam"], "🦊": ["sam"], "😂": []], readBy: "me")
        #expect(list == [
            MessageReaction(emoji: "👍", count: 2, isMine: true),
            MessageReaction(emoji: "🎉", count: 1, isMine: false),
            MessageReaction(emoji: "🦊", count: 1, isMine: false),
        ])
        #expect(MessageReaction.list(["👍": ["sam"]], readBy: nil).first?.isMine == false)
    }

    @Test("Expired disappearing messages leave the conversation, the store and the disk")
    func deleteExpiredMessagesRemovesEverywhere() async throws {
        let context = try makeContext()
        let room = try makeRoom(in: context)
        let viewModel = makeViewModel(context, room: room)
        let path = try attachmentFiles.save(Data("doc".utf8), fileExtension: "pdf")
        await viewModel.sendFile(fileName: "doc", fileExtension: "pdf", fileSize: 3, fileURL: path).value
        viewModel.newMessageText = "stays"
        await viewModel.sendMessage()?.value
        let expired = viewModel.messages.filter { $0.messageType == .file }

        await viewModel.deleteExpiredMessages(expired).value

        #expect(viewModel.messages.map(\.text) == ["stays"])
        #expect(try context.fetch(FetchDescriptor<Message>()).map(\.text) == ["stays"])
        #expect(!FileManager.default.fileExists(atPath: path))
    }
}

// MARK: - AIService

@MainActor
@Suite("AIService summary input")
struct AIServiceSummaryTests {
    @Test("A message is copied into a plain value before it leaves the main actor")
    func snapshotCopiesTheFieldsTheSummaryUses() {
        let message = Message(text: "lunch at noon?", isFromCurrentUser: false, sender: "Mina", chatRoomId: "room")

        let snapshot = SummaryMessage(message)
        message.text = "edited later"

        #expect(snapshot == SummaryMessage(text: "lunch at noon?", sender: "Mina", isFromCurrentUser: false, messageType: .text))
    }

    @Test("An empty conversation gets the no-messages text in the requested language", arguments: [
        ("en", "No messages to summarize."),
        ("ko", "요약할 메시지가 없습니다.")
    ])
    func emptyConversation(language: String, expected: String) async {
        let summary = await AIService.shared.summarize(messages: [], targetLanguage: language)
        #expect(summary == ConversationSummary(text: expected, isFromModel: false))
    }
}

// MARK: - Meeting notes

@MainActor
@Suite("Meeting notes")
struct MeetingNotesTests {
    private func msg(_ text: String, from sender: String = "Mina", mine: Bool = false) -> SummaryMessage {
        SummaryMessage(text: text, sender: sender, isFromCurrentUser: mine, messageType: .text)
    }

    private func task(_ quote: String, _ kind: MeetingNotes.ProposedTask.Kind, _ task: String, owner: String? = nil, due: String? = nil) -> MeetingNotes.ProposedTask {
        MeetingNotes.ProposedTask(quote: quote, kind: kind, task: task, owner: owner, due: due)
    }

    private func ground(_ tasks: [MeetingNotes.ProposedTask], decisions: [String] = [], questions: [String] = [], in chat: [SummaryMessage]) -> MeetingNotes {
        MeetingNotesGrounding.ground(.init(summary: " Plans ", decisions: decisions, openQuestions: questions, tasks: tasks), in: chat, meLabel: "Me")
    }

    @Test("Dates and times are kept as the chat wrote them, with the message they came from")
    func scheduleKeepsTheChatsWording() throws {
        let schedule = MeetingNotesExtractor.schedule(in: [
            msg("Let's meet on October 20, 2026 at 3:00 PM at the station"),
            msg("ok", mine: true),
        ])
        let item = try #require(schedule.first)
        #expect(schedule.count == 1)
        #expect(item.when.contains("October 20, 2026") && item.when.contains("3:00 PM"))
        #expect(item.context.contains("station"))
    }

    @Test("A day named in passing is not put on the schedule")
    func scheduleSkipsDaysWithoutADigit() {
        #expect(MeetingNotesExtractor.schedule(in: [
            msg("Have a good day today!"), msg("오늘도 좋은 하루 되세요!"), msg("see you Friday", mine: true),
        ]).isEmpty)
    }

    @Test("Without the model, decisions, commitments and questions are picked out by rule")
    func ruleBasedExtraction() {
        let notes = MeetingNotesExtractor.extract(from: [
            msg("Let's go with the Italian place"),
            msg("I'll book a table for four", mine: true),
            msg("자료는 제가 준비할게요", from: "Joon"),
            msg("Who is bringing the cake?"),
            msg("haha nice"),
        ], meLabel: "Me")

        #expect(notes.decisions == ["Let's go with the Italian place"])
        #expect(notes.actionItems.map(\.task) == ["I'll book a table for four", "자료는 제가 준비할게요"])
        #expect(notes.actionItems.map(\.owner) == ["Me", "Joon"])
        #expect(notes.openQuestions == ["Who is bringing the cake?"])
        #expect(!notes.generatedByModel)
    }

    @Test("Small talk alone leaves nothing to note")
    func smallTalkIsEmpty() {
        #expect(MeetingNotesExtractor.extract(from: [msg("hi"), msg("hello!", mine: true)], meLabel: "Me").isEmpty)
    }

    @Test("A question is not a task, even when the model calls it a commitment")
    func questionsAreNotTasks() {
        let notes = ground(
            [task("Sure, I'll send them tonight", .commitment, "Send the slides"), task("Should we invite Jordan?", .commitment, "Invite Jordan", owner: "Mina")],
            questions: ["Should we invite Jordan?"],
            in: [msg("Can you send the slides?"), msg("Sure, I'll send them tonight", mine: true), msg("Should we invite Jordan?")]
        )
        #expect(notes.actionItems == [.init(task: "Send the slides", owner: "Me", due: nil)])
        #expect(notes.openQuestions == ["Should we invite Jordan?"])
        #expect(notes.summary == "Plans")
        #expect(notes.generatedByModel)
    }

    @Test("A task whose quote is not in the chat, or says nothing about doing anything, is dropped")
    func unsupportedTasksAreDropped() {
        let notes = ground(
            [task("I'll bring the cake", .commitment, "Bring the cake", owner: "Mina"), task("pretty good, went hiking", .statement, "Share the hike")],
            questions: ["Who is bringing the cake?"],
            in: [msg("Who is bringing the cake?", mine: true), msg("pretty good, went hiking")]
        )
        #expect(notes.actionItems.isEmpty)
        #expect(notes.openQuestions == ["Who is bringing the cake?"])
    }

    @Test("A quote still matches when the model changes punctuation or adds the sender's name")
    func quoteMatchingIgnoresPunctuationAndSender() {
        let notes = ground([task("Me: i'll book a table for six", .commitment, "Book a table", due: " ")], in: [msg("I'll book a table for six!", mine: true)])
        #expect(notes.actionItems == [.init(task: "Book a table", owner: "Me", due: nil)])
    }

    @Test("A commitment keeps the owner the chat names, and otherwise belongs to its sender")
    func commitmentOwner() {
        let chat = [
            msg("Sure, on it", mine: true), msg("Jordan will bring the wine", from: "Alex"),
            msg("I'll handle the slides"), msg("Could you book the table, please.", from: "Alex"),
        ]
        let notes = ground([
            task("Sure, on it", .commitment, "Book the venue"),
            task("Jordan will bring the wine", .commitment, "Bring the wine", owner: "Jordan"),
            task("I'll handle the slides", .commitment, "Handle the slides", owner: "Sam"),
            // A request the model took for a commitment: the participant it names still wins.
            task("Could you book the table, please.", .commitment, "Book the table", owner: "me"),
        ], in: chat)
        #expect(notes.actionItems.map(\.owner) == ["Me", "Jordan", "Mina", "Me"])
    }

    @Test("A request belongs to the person asked: one the chat names, or the other person in a two-person chat")
    func requestOwner() {
        let ask = msg("Could you book the table for Saturday, please.", from: "Alex")
        #expect(ground([task(ask.text, .request, "Book the table", owner: "Alex")], in: [ask, msg("Sure", mine: true)]).actionItems.map(\.owner) == ["Me"])
        let askedAsAQuestion = msg("Can you send me the slides by Thursday?", from: "Alex")
        #expect(ground([task(askedAsAQuestion.text, .request, "Send the slides")], in: [askedAsAQuestion]).actionItems.map(\.owner) == [nil])

        let group = [msg("Joon, please send the deck.", from: "Alex"), msg("ok", from: "Joon"), msg("thanks", mine: true)]
        #expect(ground([task(group[0].text, .request, "Send the deck", owner: "Joon")], in: group).actionItems.map(\.owner) == ["Joon"])
        #expect(ground([task(group[0].text, .request, "Send the deck", owner: "Sam")], in: group).actionItems.map(\.owner) == [nil])
    }

    @Test("A task proposed twice, or a decision that only restates a task, is left out")
    func nothingIsListedTwice() {
        let notes = ground(
            [task("I'll book a table for six", .commitment, "Book a table for six"), task("I'll book a table for six", .commitment, "book a table for six.")],
            decisions: ["Me will book a table for six", "Dinner at the Italian place"],
            in: [msg("I'll book a table for six", mine: true)]
        )
        #expect(notes.actionItems.count == 1)
        #expect(notes.decisions == ["Dinner at the Italian place"])
    }

    @Test("A transcribed voice message counts as what was said")
    func voiceMessagesCountAsWords() {
        let said = SummaryMessage(text: "🎤", sender: "Me", isFromCurrentUser: true, messageType: .audio,
                                  transcript: "I'll book the table for October 20, 2026 at 7:00 PM")
        let unheard = SummaryMessage(text: "🎤", sender: "Mina", isFromCurrentUser: false, messageType: .audio)

        let notes = MeetingNotesExtractor.extract(from: [said, unheard], meLabel: "Me")

        #expect(notes.actionItems == [.init(task: "I'll book the table for October 20, 2026 at 7:00 PM", owner: "Me", due: nil)])
        #expect(notes.schedule.map(\.context) == ["I'll book the table for October 20, 2026 at 7:00 PM"])
        #expect(unheard.asText == nil)
        #expect(said.transcriptText == "[voice message] I'll book the table for October 20, 2026 at 7:00 PM")
        #expect(unheard.transcriptText == "[sent a voice message]")
    }

    @Test("Shared text lists only the sections that have content")
    func shareTextSkipsEmptySections() {
        let notes = MeetingNotes(
            summary: "Dinner plans",
            decisions: ["Italian place"],
            actionItems: [.init(task: "Book a table", owner: "Me", due: "today")],
            schedule: [.init(when: "Friday at 7", context: "Dinner Friday at 7?")],
            openQuestions: [],
            generatedByModel: true
        )
        let labels = MeetingNotes.Labels(title: "Notes", decisions: "Decisions", actionItems: "Tasks", schedule: "Schedule", openQuestions: "Questions")
        #expect(notes.shareText(labels: labels)
                == "Notes\n\nDinner plans\n\nDecisions\n• Italian place\n\nTasks\n• Me: Book a table (today)\n\nSchedule\n• Friday at 7 — Dinner Friday at 7?")
    }
}

// MARK: - Notifications

@MainActor
private final class FakeNotificationCenter: NotificationScheduling {
    var authorized = true
    private(set) var added: [UNNotificationRequest] = []
    private(set) var badgeCounts: [Int] = []

    func isAuthorizedToNotify() async -> Bool { authorized }
    func requestAuthorization(options: UNAuthorizationOptions) async throws -> Bool { authorized }
    func add(_ request: UNNotificationRequest) async throws { added.append(request) }
    func setBadgeCount(_ newBadgeCount: Int) async throws { badgeCounts.append(newBadgeCount) }
    func removeAllPendingNotificationRequests() {}
    func removeAllDeliveredNotifications() {}
}

@MainActor
@Suite("NotificationManager")
struct NotificationManagerTests {
    /// A defaults domain of its own, starting empty like a fresh install.
    private let defaults = UserDefaults(suiteName: "NotificationManagerTests-\(UUID().uuidString)")!
    private let center = FakeNotificationCenter()

    private var manager: NotificationManager { NotificationManager(center: center, defaults: defaults) }

    @Test("The notifications switch counts as on until the user turns it off", arguments: [
        (nil, true),
        (true, true),
        (false, false)
    ] as [(Bool?, Bool)])
    func preferenceDefaultsToOn(stored: Bool?, expected: Bool) {
        if let stored { defaults.set(stored, forKey: NotificationPreferences.enabledKey) }
        #expect(NotificationPreferences.isEnabled(in: defaults) == expected)
    }

    @Test("A friend request notification is scheduled on a fresh install with permission granted")
    func friendRequestScheduledWhenAllowed() async throws {
        await manager.scheduleFriendRequestNotification(from: "Mina", email: "mina@example.com")

        let request = try #require(center.added.first)
        #expect(center.added.count == 1)
        #expect(request.content.body.contains("Mina"))
        #expect(request.content.userInfo["type"] as? String == "friend_request")
    }

    @Test("No friend request notification without permission")
    func friendRequestSkippedWithoutPermission() async {
        center.authorized = false
        await manager.scheduleFriendRequestNotification(from: "Mina", email: "mina@example.com")
        #expect(center.added.isEmpty)
    }

    @Test("No friend request notification once the user switched notifications off")
    func friendRequestSkippedWhenSwitchedOff() async {
        defaults.set(false, forKey: NotificationPreferences.enabledKey)
        await manager.scheduleFriendRequestNotification(from: "Mina", email: "mina@example.com")
        #expect(center.added.isEmpty)
    }

    @Test("The badge shows the count while notifications are on and clears when they are off")
    func badgeFollowsSwitch() async {
        await manager.updateBadgeCount(3).value
        defaults.set(false, forKey: NotificationPreferences.enabledKey)
        await manager.updateBadgeCount(3).value

        #expect(center.badgeCounts == [3, 0])
    }
}

// MARK: - Color hex conversion

@MainActor
@Suite("Color hex conversion")
struct ColorHexTests {

    @Test("Hex strings survive a round trip through Color", arguments: [
        "#FF0000", "#00FF00", "#0000FF", "#123456", "#99CCFF", "#FFFFFF", "#000000"
    ])
    func roundTrip(hex: String) throws {
        let color = try #require(Color(hex: hex))
        #expect(color.toHex() == hex)
    }

    @Test("Grayscale system colors convert instead of crashing", arguments: [
        (Color.white, "#FFFFFF"),
        (Color.black, "#000000")
    ])
    func grayscaleColors(color: Color, expected: String) {
        #expect(color.toHex() == expected)
    }

    @Test("Strings of the wrong length are rejected", arguments: ["", "#12", "#12345"])
    func wrongLengthIsRejected(hex: String) {
        #expect(Color(hex: hex) == nil)
    }
}

// MARK: - Bubble colors

/// A color's red, green and blue, from 0 to 1.
private func components(_ color: Color) -> (r: Double, g: Double, b: Double) {
    var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, alpha: CGFloat = 0
    UIColor(color).getRed(&r, green: &g, blue: &b, alpha: &alpha)
    return (Double(r), Double(g), Double(b))
}

/// The WCAG contrast ratio of two opaque colors: from 1 (none) to 21 (black on white).
private func contrastRatio(_ a: Color, _ b: Color) -> Double {
    func luminance(_ color: Color) -> Double {
        func linear(_ c: Double) -> Double { c <= 0.04045 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4) }
        let c = components(color)
        return 0.2126 * linear(c.r) + 0.7152 * linear(c.g) + 0.0722 * linear(c.b)
    }
    let (l1, l2) = (luminance(a), luminance(b))
    return (max(l1, l2) + 0.05) / (min(l1, l2) + 0.05)
}

@MainActor
@Suite("Bubble colors")
struct BubbleColorTests {
    @Test("Text on your own bubbles is easy to read")
    func ownBubbleTextContrast() {
        #expect(contrastRatio(.onAppPrimary, .appPrimary) >= 7, "WCAG AAA for body text")
    }

    @Test("Dimmed details on your bubbles, like a voice message's length, stay readable", arguments: [0.7, 0.8, 0.9])
    func dimmedDetailsStayReadable(opacity: Double) {
        let content = components(.onAppPrimary), bubble = components(.appPrimary)
        let blended = Color(
            red: content.r * opacity + bubble.r * (1 - opacity),
            green: content.g * opacity + bubble.g * (1 - opacity),
            blue: content.b * opacity + bubble.b * (1 - opacity)
        )
        #expect(contrastRatio(blended, .appPrimary) >= 4.5, "WCAG AA for text")
    }

    @Test("White on the brand color is too faint, which is why your bubbles no longer use it")
    func whiteOnBrandIsTooFaint() {
        #expect(contrastRatio(.white, .appPrimary) < 3)
    }

    @Test("White on the deeper brand shade is readable")
    func whiteOnStrongShade() {
        #expect(contrastRatio(.white, .appPrimaryStrong) >= 4.5)
    }

    @Test("Black on white measures 21:1")
    func formulaCheck() {
        #expect(abs(contrastRatio(.black, .white) - 21) < 0.01)
    }
}

@MainActor
@Suite("Brand text color")
struct BrandTextColorTests {
    /// The color as it looks in light or dark mode.
    private func resolved(_ color: Color, _ style: UIUserInterfaceStyle) -> Color {
        Color(UIColor(color).resolvedColor(with: UITraitCollection(userInterfaceStyle: style)))
    }

    @Test("Brand-colored text reads on white in light mode")
    func readableInLightMode() {
        #expect(contrastRatio(resolved(.appPrimaryText, .light), .white) >= 4.5)
    }

    @Test("Brand-colored text reads on black in dark mode")
    func readableInDarkMode() {
        #expect(contrastRatio(resolved(.appPrimaryText, .dark), .black) >= 4.5)
    }

    @Test("The sign-in button's text reads on the brand color")
    func signInButtonText() {
        #expect(contrastRatio(.onAppPrimary, .appPrimary) >= 7)
    }
}

// MARK: - App Lock

@Suite("App Lock")
@MainActor
struct AppLockTests {

    /// Stands in for Face ID and the passcode prompt. Only these main-actor tests touch it.
    private final class FakeAuthenticator: DeviceOwnerAuthenticating, @unchecked Sendable {
        var available = true
        var succeeds = false
        private(set) var prompts = 0

        func canAuthenticate() -> Bool { available }

        func authenticate(reason: String, fallbackTitle: String) async throws {
            prompts += 1
            if !succeeds { throw CancellationError() }
        }
    }

    private func makeDefaults(lockEnabled: Bool) -> UserDefaults {
        let defaults = UserDefaults(suiteName: "AppLockTests-\(UUID().uuidString)")!
        defaults.set(lockEnabled, forKey: AppLockManager.enabledKey)
        return defaults
    }

    @Test("A cancelled or failed check keeps the app locked and the lock on")
    func failedCheckStaysLocked() async {
        let device = FakeAuthenticator()
        let defaults = makeDefaults(lockEnabled: true)
        let lock = AppLockManager(authenticator: device, defaults: defaults)
        lock.updateLockStateOnLaunch()

        await lock.authenticate()

        #expect(lock.isLocked)
        #expect(lock.errorMessage != nil)
        #expect(defaults.bool(forKey: AppLockManager.enabledKey), "failing must not turn App Lock off")
    }

    @Test("A successful check unlocks the app")
    func successfulCheckUnlocks() async {
        let device = FakeAuthenticator()
        device.succeeds = true
        let lock = AppLockManager(authenticator: device, defaults: makeDefaults(lockEnabled: true))
        lock.updateLockStateOnLaunch()
        #expect(lock.isLocked)

        await lock.authenticate()

        #expect(!lock.isLocked)
        #expect(lock.errorMessage == nil)
        #expect(device.prompts == 1)
    }

    @Test("Without a device passcode the setting is turned off instead of locking the owner out")
    func noPasscodeTurnsTheSettingOff() {
        let device = FakeAuthenticator()
        device.available = false
        let defaults = makeDefaults(lockEnabled: true)
        let lock = AppLockManager(authenticator: device, defaults: defaults)

        lock.updateLockStateOnLaunch()

        #expect(!lock.isLocked)
        #expect(!defaults.bool(forKey: AppLockManager.enabledKey))
    }

    @Test("App Lock turns on only with a passcode on the device to unlock it with", arguments: [true, false])
    func turningOnNeedsAPasscode(hasPasscode: Bool) {
        let device = FakeAuthenticator()
        device.available = hasPasscode
        let defaults = makeDefaults(lockEnabled: false)
        let lock = AppLockManager(authenticator: device, defaults: defaults)

        lock.setEnabled(true)
        lock.handleScenePhase(.background)

        #expect(lock.isAvailable == hasPasscode)
        #expect(defaults.bool(forKey: AppLockManager.enabledKey) == hasPasscode)
        #expect(lock.isLocked == hasPasscode, "without one, leaving the app would lock its owner out")
    }

    @Test("App Lock can be turned off whether or not the device still has a passcode", arguments: [true, false])
    func turningOffAlwaysWorks(hasPasscode: Bool) {
        let device = FakeAuthenticator()
        device.available = hasPasscode
        let defaults = makeDefaults(lockEnabled: true)

        AppLockManager(authenticator: device, defaults: defaults).setEnabled(false)

        #expect(!defaults.bool(forKey: AppLockManager.enabledKey))
    }

    @Test("Leaving the app locks it only when App Lock is on", arguments: [true, false])
    func backgroundLocksWhenEnabled(enabled: Bool) {
        let lock = AppLockManager(authenticator: FakeAuthenticator(), defaults: makeDefaults(lockEnabled: enabled))
        lock.handleScenePhase(.background)
        #expect(lock.isLocked == enabled)
    }
}

// MARK: - Passwords

@Suite("Password hashing")
struct PasswordHasherTests {
    private let hasher = PasswordHasher(iterations: 1_000)

    @Test("The right password matches its hash and others don't")
    func verifies() {
        let stored = hasher.hash("correct horse")
        #expect(hasher.verify("correct horse", against: stored))
        #expect(!hasher.verify("correct hors", against: stored))
        #expect(!hasher.verify("", against: stored))
    }

    @Test("The same password gets a new salt, and so a new hash, each time")
    func saltsDiffer() {
        let first = hasher.hash("secret1")
        let second = hasher.hash("secret1")
        #expect(first.salt != second.salt)
        #expect(first.hash != second.hash)
        #expect(first.salt.count == 16 && first.hash.count == 32)
    }

    @Test("A hash keeps the work factor it was made with")
    func keepsIterations() {
        let stored = PasswordHasher(iterations: 2_000).hash("secret1")
        #expect(stored.iterations == 2_000)
        #expect(hasher.verify("secret1", against: stored), "checking uses the stored count, not the hasher's own")
    }

    @Test("Byte comparison", arguments: [
        (Data([1, 2, 3]), Data([1, 2, 3]), true),
        (Data([1, 2, 3]), Data([1, 2, 4]), false),
        (Data([1, 2, 3]), Data([1, 2]), false)
    ])
    func constantTimeEqual(lhs: Data, rhs: Data, equal: Bool) {
        #expect(PasswordHasher.constantTimeEqual(lhs, rhs) == equal)
    }

    @Test("The Keychain store keeps a hash per account and forgets only the one removed")
    func keychainStore() throws {
        let store = KeychainPasswordStore(service: "TalkMVPTests-\(UUID().uuidString)", hasher: hasher)
        let jordan = UUID(), sam = UUID()
        defer { [jordan, sam].forEach(store.removePassword(for:)) }
        try store.setPassword("secret1", for: jordan)
        try store.setPassword("other22", for: sam)
        try store.setPassword("changed", for: jordan)

        #expect(store.verifyPassword("changed", for: jordan), "setting again replaces the old hash")
        #expect(!store.verifyPassword("secret1", for: jordan))
        #expect(store.verifyPassword("other22", for: sam))
        #expect(!store.verifyPassword("other22", for: UUID()))

        store.removePassword(for: sam)
        #expect(!store.verifyPassword("other22", for: sam))
        #expect(store.verifyPassword("changed", for: jordan))
    }

    @Test("The in-memory store forgets only the password removed")
    func storeRemovesOne() throws {
        let store = InMemoryPasswordStore(hasher: hasher)
        let removed = UUID(), kept = UUID()
        try store.setPassword("secret1", for: removed)
        try store.setPassword("other22", for: kept)

        store.removePassword(for: removed)

        #expect(!store.verifyPassword("secret1", for: removed))
        #expect(store.verifyPassword("other22", for: kept))
    }
}

// MARK: - FriendshipRepository

@Suite("FriendshipRepository")
@MainActor
struct FriendshipRepositoryTests {
    private let context: ModelContext
    private let repository: LocalFriendshipRepository
    private let me = FriendRequestParty(id: "me", name: "Jordan", email: "jordan@example.com")

    init() throws {
        let container = try ModelContainer(
            for: Message.self, ChatRoom.self, User.self, Friendship.self,
            configurations: ModelConfiguration(isStoredInMemoryOnly: true)
        )
        context = ModelContext(container)
        repository = LocalFriendshipRepository(modelContext: context)
    }

    @Test("A request is saved for both sides, each owned by its own person")
    func sendRequestSavesBothSides() throws {
        try repository.sendRequest(from: me, to: FriendRequestParty(id: "sam", name: "Sam", email: "sam@example.com"))

        let all = try context.fetch(FetchDescriptor<Friendship>())
        #expect(all.count == 2)
        let outgoing = try #require(all.first { $0.ownerUserId == "me" })
        let mirror = try #require(all.first { $0.ownerUserId == "sam" })
        #expect(outgoing.friendId == "sam" && outgoing.friendName == "Sam" && outgoing.status == .pending)
        #expect(outgoing.isSentRequest && mirror.isReceivedRequest)
        #expect(mirror.otherUserId(currentUserId: "sam") == "me" && mirror.friendName == "Jordan" && mirror.friendEmail == "jordan@example.com")
        #expect(try repository.friendships(ownedBy: "me").map(\.friendName) == ["Sam"], "the sender doesn't get a request from themselves")
        #expect(try repository.friendship(ownedBy: "sam", friendId: "me")?.id == mirror.id, "found by the sender's id")
    }

    @Test("Taking a request back removes it for the receiver too, and nothing else")
    func deletingASentRequest() throws {
        let sam = FriendRequestParty(id: "sam", name: "Sam", email: "sam@example.com")
        try repository.sendRequest(from: me, to: sam)
        try repository.sendRequest(from: FriendRequestParty(id: "ana", name: "Ana", email: ""), to: sam)

        try repository.delete(try repository.friendships(ownedBy: "me"))

        #expect(try repository.friendships(ownedBy: "me").isEmpty)
        #expect(try repository.friendships(ownedBy: "sam").map(\.friendName) == ["Ana"])
    }

    @Test("Unblocking makes a friend a friend again and a stranger a stranger")
    func unblocking() throws {
        let friend = Friendship(userId: "me", friendId: "a", friendName: "Ana", friendEmail: "", status: .blocked)
        let stranger = Friendship(userId: "me", friendId: "b", friendName: "Ben", friendEmail: "", status: .blocked)
        stranger.isBlockOnly = true
        try repository.addFriendships([friend, stranger])

        try repository.unblock(friend)
        try repository.unblock(stranger)

        #expect(friend.status == .accepted)
        #expect(stranger.status == .stranger)
    }

    @Test("The user's list has only what they own")
    func friendshipsOfTheUser() throws {
        try repository.addFriendships([
            Friendship(userId: "me", friendId: "a", friendName: "A", friendEmail: "", status: .accepted),
            Friendship(userId: "b", friendId: "me", friendName: "B", friendEmail: "", status: .pending),
            Friendship(userId: "c", friendId: "d", friendName: "D", friendEmail: "", status: .accepted)
        ])

        let names = Set(try repository.friendships(ownedBy: "me").map(\.friendName))

        #expect(names == ["A"])
    }

    @Test("Statuses by name come from the user's own records, newest first")
    func statusesByName() throws {
        let blocked = Friendship(userId: "me", friendId: "a", friendName: "Ana", friendEmail: "", status: .blocked)
        blocked.createdAt = Date(timeIntervalSince1970: 0)
        try repository.addFriendships([
            blocked,
            Friendship(userId: "me", friendId: "a2", friendName: "Ana", friendEmail: "", status: .accepted),
            Friendship(userId: "me", friendId: "b", friendName: "Ben", friendEmail: "", status: .pending),
            Friendship(userId: "other", friendId: "c", friendName: "Cy", friendEmail: "", status: .accepted)
        ])

        let statuses = try repository.statusesByName(ownedBy: "me")

        #expect(statuses == ["Ana": .accepted, "Ben": .pending])
    }

    @Test("A friendship is found by name among the user's own records, newest first")
    func friendshipByName() throws {
        let old = Friendship(userId: "me", friendId: "a", friendName: "Ana", friendEmail: "", status: .blocked)
        old.createdAt = Date(timeIntervalSince1970: 0)
        try repository.addFriendships([
            old,
            Friendship(userId: "me", friendId: "a2", friendName: "Ana", friendEmail: "", status: .accepted),
            Friendship(userId: "other", friendId: "b", friendName: "Ben", friendEmail: "", status: .accepted)
        ])

        #expect(try repository.friendship(ownedBy: "me", named: "Ana")?.friendId == "a2")
        #expect(try repository.friendship(ownedBy: "me", named: "Ben") == nil)
    }

    @Test("The records for a person are only the user's own, not another account's")
    func friendshipsForAPersonAreScopedToTheOwner() throws {
        try repository.addFriendships([
            Friendship(userId: "me", friendId: "a", friendName: "Ana", friendEmail: "", status: .pending),
            Friendship(userId: "other", friendId: "a", friendName: "Ana", friendEmail: "", status: .accepted),
            Friendship(userId: "other", friendId: "a", friendName: "Ana", friendEmail: "", status: .blocked)
        ])

        let mine = try repository.friendships(ownedBy: "me", friendId: "a")
        #expect(mine.map(\.status) == [.pending])
        #expect(try repository.friendships(ownedBy: "nobody", friendId: "a").isEmpty)
    }

    @Test("Status, favorite and notification changes are saved; delete removes")
    func updatesAndDelete() throws {
        try repository.addFriendships([Friendship(userId: "me", friendId: "a", friendName: "A", friendEmail: "", status: .accepted)])
        let friendship = try #require(try repository.friendship(ownedBy: "me", friendId: "a"))

        try repository.setStatus(.blocked, of: friendship)
        #expect(try repository.setFavorite(true, of: friendship) == .applied)
        try repository.setNotificationsEnabled(false, of: friendship)
        let reloaded = try #require(try repository.friendships(ownedBy: "me", friendId: "a").first)
        #expect(reloaded.status == .blocked && reloaded.isFavorite && !reloaded.notificationsEnabled)

        try repository.delete([reloaded])
        #expect(try repository.friendship(ownedBy: "me", friendId: "a") == nil)
    }

    @Test("Hidden and blocked people get the same offer to add them as strangers", arguments: [
        (FriendshipStatus?.none, FriendStanding.stranger),
        (.hidden, .stranger),
        (.blocked, .stranger),
        (.stranger, .stranger),
        (.pending, .requested),
        (.accepted, .friend)
    ])
    func standing(status: FriendshipStatus?, standing: FriendStanding) {
        #expect(FriendStanding(status) == standing)
    }
}

// MARK: - Text size

@Suite("Friend banner")
struct FriendBannerTests {

    @Test("A one-to-one chat with someone who isn't a friend offers Add Friend")
    func strangerInAOneToOneChat() {
        #expect(FriendBanner(isGroup: false, standing: .stranger, isBlocked: false) == .addFriend)
    }

    @Test("Once the request is out, the banner says so instead")
    func requestAlreadySent() {
        #expect(FriendBanner(isGroup: false, standing: .requested, isBlocked: false) == .requestSent)
    }

    @Test("No banner for a friend, a group, someone blocked, or before the standing is known")
    func nothingForFriendsGroupsBlockedOrUnknown() {
        #expect(FriendBanner(isGroup: false, standing: .friend, isBlocked: false) == .none)
        #expect(FriendBanner(isGroup: true, standing: .stranger, isBlocked: false) == .none)
        #expect(FriendBanner(isGroup: false, standing: .stranger, isBlocked: true) == .none)
        #expect(FriendBanner(isGroup: false, standing: nil, isBlocked: false) == .none)
    }

    @Test("A closed banner stays closed for that chat only, across launches")
    func closedBannerStaysClosed() throws {
        let defaults = try #require(UserDefaults(suiteName: "ClosedFriendBanners.\(UUID().uuidString)"))
        let room = UUID(), other = UUID()
        #expect(!ClosedFriendBanners.contains(room, in: defaults))
        ClosedFriendBanners.close(room, in: defaults)
        ClosedFriendBanners.close(room, in: defaults)
        #expect(ClosedFriendBanners.contains(room, in: defaults))
        #expect(!ClosedFriendBanners.contains(other, in: defaults))
        #expect(defaults.stringArray(forKey: ClosedFriendBanners.key) == [room.uuidString])
        #expect(FriendBanner(isGroup: false, standing: .stranger, isBlocked: false, closed: true) == .none)

        ClosedFriendBanners.close(other, in: defaults)
        ClosedFriendBanners.forget([room], in: defaults)
        #expect(defaults.stringArray(forKey: ClosedFriendBanners.key) == [other.uuidString], "a deleted chat's is forgotten")
    }

    @Test("A room with members, a group icon or an organization is a group, even before anyone joins")
    func whichRoomsAreGroups() {
        let withMembers = ChatRoom(name: "Family")
        withMembers.memberNames = ["Ana"]
        let organization = ChatRoom(name: "Team")
        organization.isOrganizationRoom = true

        #expect(withMembers.isGroup)
        #expect(ChatRoom(name: "New Group", profileImage: ChatRoom.groupSymbol).isGroup)
        #expect(organization.isGroup)
        #expect(!ChatRoom(name: "Ana").isGroup)
    }
}

@Suite("AppRouter")
@MainActor
struct AppRouterTests {

    @Test("The app starts on the Friends tab")
    func startsOnFriends() {
        #expect(AppRouter().selectedTab == .friends)
    }

    @Test("Opening a chat switches to Chats and hands the room over once")
    func openChatSwitchesToChatsAndHandsTheRoomOnce() {
        let router = AppRouter()
        let id = UUID()

        router.openChat(id)

        #expect(router.selectedTab == .chats)
        #expect(router.takeRoomToOpen() == id)
        #expect(router.takeRoomToOpen() == nil)
    }
}

@Suite("In-app text size")
struct InAppTextSizeTests {
    private func makeDefaults() -> UserDefaults {
        UserDefaults(suiteName: "InAppTextSizeTests-\(UUID().uuidString)")!
    }

    @Test("A fresh install follows the system text size")
    func freshInstallFollowsSystem() {
        let defaults = makeDefaults()
        InAppTextSize.migrate(defaults)
        #expect(defaults.bool(forKey: InAppTextSize.overridesKey) == false)
    }

    @Test("Someone who picked a size before keeps it; the default size follows the system", arguments: [
        (0, true), (1, true), (2, false), (3, true), (4, true)
    ])
    func earlierChoiceIsKept(step: Int, overrides: Bool) {
        let defaults = makeDefaults()
        defaults.set(step, forKey: InAppTextSize.stepKey)
        InAppTextSize.migrate(defaults)
        #expect(defaults.bool(forKey: InAppTextSize.overridesKey) == overrides)
    }

    @Test("A decision already made isn't changed again")
    func migrationRunsOnce() {
        let defaults = makeDefaults()
        defaults.set(4, forKey: InAppTextSize.stepKey)
        defaults.set(false, forKey: InAppTextSize.overridesKey)
        InAppTextSize.migrate(defaults)
        #expect(defaults.bool(forKey: InAppTextSize.overridesKey) == false)
    }

    @Test("The slider's steps run from small to extra extra large, with the default in the middle")
    func stepSizes() {
        #expect(InAppTextSize.steps.map(InAppTextSize.size(forStep:)) == [.small, .medium, .large, .xLarge, .xxLarge])
        #expect(InAppTextSize.size(forStep: InAppTextSize.defaultStep) == .large)
    }
}

// MARK: - Accessibility preferences

@Suite("Accessibility preferences")
struct AccessibilityPreferencesTests {
    @Test("Reduce Motion applies when iOS or the app asks for it", arguments: [
        (false, false, false), (true, false, true), (false, true, true), (true, true, true)
    ])
    func reduceMotion(system: Bool, inApp: Bool, applies: Bool) {
        #expect(AccessibilityPreferences(systemReducesMotion: system, inAppReducesMotion: inApp).reducesMotion == applies)
    }

    @Test("High contrast applies with iOS's Increase Contrast or the app's switch", arguments: [
        (false, false, false), (true, false, true), (false, true, true), (true, true, true)
    ])
    func highContrast(system: Bool, inApp: Bool, applies: Bool) {
        #expect(AccessibilityPreferences(systemIncreasesContrast: system, inAppHighContrast: inApp).highContrast == applies)
    }
}

@Suite("Chat subtitle")
struct ChatSubtitleTests {
    private func subtitle(
        isGroup: Bool = false, members: [String] = [], partner: String? = nil,
        reader: String = "en", translating: Bool = true
    ) -> String? {
        ChatSubtitle.text(
            isGroup: isGroup, memberNames: members, partnerLanguage: partner,
            readerLanguage: reader, isTranslating: translating, translatedLabel: "Translated", originalLabel: "Original"
        )
    }

    @Test("A group shows who is in it, shortened when there are many")
    func groupMembers() {
        #expect(subtitle(isGroup: true, members: ["강민재", "한서연"]) == "강민재, 한서연")
        #expect(subtitle(isGroup: true, members: ["A", "B", "C"]) == "A, B, C")
        #expect(subtitle(isGroup: true, members: ["A", "B", "C", "D", "E"]) == "A, B +3")
        #expect(subtitle(isGroup: true, members: []) == nil)
    }

    @Test("A one-to-one chat shows the other person's language when it isn't the reader's")
    func partnerLanguage() {
        #expect(subtitle(partner: "ja") == "Japanese · Translated")
        #expect(subtitle(partner: "ja", translating: false) == "Japanese · Original")
        #expect(subtitle(partner: "ja", reader: "ko") == "일본어 · Translated")
        #expect(subtitle(partner: "en") == nil)
        #expect(subtitle(partner: nil) == nil)
    }
}

@Suite("A sender's language")
struct SenderLanguageTests {
    private func message(_ text: String, from sender: String, mine: Bool = false) -> SummaryMessage {
        SummaryMessage(text: text, sender: mine ? "Me" : sender, isFromCurrentUser: mine, messageType: .text)
    }

    @Test("Read from what they wrote, not from the reader's messages")
    func readsTheirMessages() {
        let chat = [
            message("こんにちは、今日は一緒に夕ご飯を食べませんか？", from: "Yuki"),
            message("Sure, where do you want to go tonight?", from: "Me", mine: true),
            message("¿Vamos al restaurante nuevo esta noche?", from: "Lucía"),
        ]
        #expect(ConversationLanguage.of(sender: "Yuki", in: chat) == .japanese)
        #expect(ConversationLanguage.of(sender: "Lucía", in: chat) == .spanish)
        #expect(ConversationLanguage.of(sender: nil, in: chat) == .spanish, "anyone but the reader: the latest")
        #expect(ConversationLanguage.of(sender: "Sam", in: chat) == nil, "nothing from them yet")
    }

    @Test("A message is translated only when it is clearly in another language than the reader's", arguments: [
        ("好的，明天十点见。", "zh-Hans", false), ("好的，明天十点见。", "zh-Hant", true), ("好的，明天十点见。", "ko", true),
        ("好的，明天十點見。", "zh-Hant", false), ("好的，明天十點見。", "zh-Hans", true),
        ("好的", "zh-Hans", false), ("好的", "zh-Hant", false),
        ("내일 봐요", "en", true), ("내일 봐요", "ko", false),
        ("Hola", "en", true), ("Ciao, come stai? Ci vediamo domani", "en", true), ("See you at 7", "en", false),
        ("ok", "ko", false), ("👍", "en", false),
    ])
    func needsTranslation(text: String, reader: String, expected: Bool) {
        #expect(ConversationLanguage.needsTranslation(text, into: reader) == expected)
    }

    @Test("The model is told a language's name however its code is written", arguments: [
        ("zh-Hans", "Chinese (Simplified)"), ("zh-hans", "Chinese (Simplified)"), ("zh-Hant", "Chinese (Traditional)"), ("ko", "Korean")
    ])
    func languageNames(code: String, name: String) {
        #expect(TranslationLanguage.name(for: code) == name)
    }
}

@Suite("Sender avatar")
struct SenderAvatarTests {
    @Test("The initial is the name's first letter, capitalized")
    func initial() {
        #expect(SenderAvatar(name: "강민재").initial == "강")
        #expect(SenderAvatar(name: "lucía").initial == "L")
        #expect(SenderAvatar(name: " ").initial == "?")
    }

    @Test("The color comes from the name: the same every time, and not the same for everyone")
    func color() {
        let names = ["강민재", "한서연", "佐藤ゆき", "Lucía García", "권도윤", "Mina"]
        #expect(names.allSatisfy { SenderAvatar(name: $0).colorIndex == SenderAvatar(name: $0).colorIndex })
        #expect(names.allSatisfy { (0..<SenderAvatar.paletteCount).contains(SenderAvatar(name: $0).colorIndex) })
        #expect(Set(names.map { SenderAvatar(name: $0).colorIndex }).count > 1)
    }

    @Test("A group is drawn as its first two members' faces")
    func groupFaces() {
        #expect(GroupAvatar(members: ["강민재", "한서연", "유지훈"]).faces.map(\.initial) == ["강", "한"])
        #expect(GroupAvatar(members: ["佐藤ゆき"]).faces == [SenderAvatar(name: "佐藤ゆき")])
        #expect(GroupAvatar(members: []).faces.isEmpty)
    }

    @Test("A language badge shows only for a language that isn't the reader's", arguments: [
        ("ja", "en", "JA"), ("es", "ko", "ES"), ("zh-Hans", "en", "ZH"), ("en", "en", nil), ("en", "en-US", nil), (nil, "en", nil),
    ] as [(String?, String, String?)])
    func languageBadge(sender: String?, reader: String, badge: String?) {
        #expect(SenderAvatar.languageBadge(senderLanguage: sender, readerLanguage: reader) == badge)
    }
}

@Suite("Sample chats")
struct SampleChatsTests {
    private static let languages: [(code: String, language: NLLanguage)] = [
        ("ko", .korean), ("en", .english), ("ja", .japanese), ("zh-Hans", .simplifiedChinese),
        ("zh-Hant", .traditionalChinese), ("es", .spanish),
    ]

    @Test("A Traditional Chinese reader writes Traditional, not Simplified, Chinese")
    func traditionalChineseReaderHasOwnLines() {
        let own = { (code: String) in SampleChats.rooms(readerLanguage: code).flatMap(\.lines).filter { $0.speaker == .reader } }
        #expect(own("zh-Hant") != own("zh-Hans"))
        #expect(own("zh-Hant").contains { $0.text.contains("週六") })
        #expect(own("zh-Hans") == own("zh"))
    }

    @Test("Each sample room's reader writes in the app's language, so answers come back in it", arguments: languages.map(\.code))
    func readerLinesAreInTheAppLanguage(code: String) throws {
        let expected = try #require(Self.languages.first { $0.code == code }?.language)
        for room in SampleChats.rooms(readerLanguage: code) {
            let conversation = room.lines.map {
                SummaryMessage(text: $0.text, sender: $0.speaker.name ?? "Me", isFromCurrentUser: $0.speaker == .reader, messageType: .text)
            }
            let own = conversation.filter(\.isFromCurrentUser).map(\.text).joined(separator: "\n")
            #expect(ConversationLanguage.confidentLanguage(of: own) == expected, "\(room.key) in \(code)")
        }
    }

    @Test("Previews and unread counts come from the messages themselves")
    func unreadCountsFollowTheMessages() {
        let rooms = SampleChats.rooms(readerLanguage: "en")
        #expect(rooms.map(\.key) == ["study_group", "family_group", "minji", "work_colleagues", "family_trip"])
        #expect(rooms.map(\.unreadCount) == [2, 1, 1, 0, 11])
        #expect(rooms.allSatisfy { $0.lastMessage == $0.lines.last?.text })
        #expect(rooms.allSatisfy { !$0.lastMessage.contains("Hello") })
    }

    @Test("Group rooms have the members test mode knows, and each member's line is in their language")
    func membersWriteTheirLanguage() {
        for room in SampleChats.rooms(readerLanguage: "en") {
            #expect(room.members == (TestData.groupMembers[room.key] ?? []))
            for line in room.lines {
                guard let name = line.speaker.name, let code = TestData.language(of: name) else { continue }
                #expect(ConversationLanguage.confidentLanguage(of: line.text)?.rawValue.hasPrefix(code) == true, "\(name): \(line.text)")
            }
        }
    }

    @Test("One sample chat has enough unread messages to offer its summary on opening")
    func oneSampleChatOffersASummary() {
        let rooms = SampleChats.rooms(readerLanguage: "en")
        #expect(rooms.filter { SummaryOffer.shows(unreadAtOpen: $0.unreadCount, summaryEnabled: true, dismissed: false) }.map(\.key) == ["family_trip"])
    }

    @Test("A language the app doesn't speak gets the English lines")
    func unknownLanguageFallsBackToEnglish() {
        let french = SampleChats.rooms(readerLanguage: "fr").flatMap(\.lines).filter { $0.speaker == .reader }
        let english = SampleChats.rooms(readerLanguage: "en").flatMap(\.lines).filter { $0.speaker == .reader }
        #expect(french == english)
    }
}

@Suite("Translation preferences")
struct TranslationPreferencesTests {
    @Test("Translation is on until someone turns it off")
    func onByDefault() throws {
        let defaults = try #require(UserDefaults(suiteName: "TranslationPreferencesTests.\(UUID().uuidString)"))
        #expect(TranslationPreferences.isEnabled(in: defaults))
        defaults.set(false, forKey: TranslationPreferences.enabledKey)
        #expect(!TranslationPreferences.isEnabled(in: defaults))
    }

    @Test("A chat follows the app's setting until it makes its own choice", arguments: [
        (nil, true, true), (nil, false, false), (false, true, false), (true, false, true),
    ] as [(Bool?, Bool, Bool)])
    func chatChoice(choice: Bool?, appSetting: Bool, translates: Bool) {
        #expect(TranslationPreferences.isOn(inChat: choice, appSetting: appSetting) == translates)
    }

    @Test("A new chat has no choice of its own")
    func newChatFollowsTheApp() {
        #expect(ChatRoom(name: "Mina").translatesMessages == nil)
    }
}

@Suite("Test mode status")
struct TestModeStatusTests {
    @Test("Test mode's status shows in the app's language, whatever language it was saved in", arguments: [
        "테스트 모드로 체험 중입니다", "Experiencing in test mode", "テストモードを体験中", "正在体验测试模式", "Explorando en modo de prueba",
    ])
    func testModeStatusFollowsTheApp(saved: String) {
        #expect(TestData.statusMessage(saved, testModeStatus: "Experiencing in test mode") == "Experiencing in test mode")
    }

    @Test("A status the user wrote stays as written")
    func ownStatusStays() {
        #expect(TestData.statusMessage("At the gym 💪", testModeStatus: "Experiencing in test mode") == "At the gym 💪")
    }
}

// MARK: - Sign-in layout

@Suite("Sign-in layout")
struct AuthLayoutTests {
    @Test("A short window tightens the page; a tall or unknown one does not")
    func shortWindow() {
        #expect(AuthLayout.isShort(windowHeight: 669))   // iPhone Duo open, landscape
        #expect(AuthLayout.isShort(windowHeight: 402))   // an iPhone on its side
        #expect(!AuthLayout.isShort(windowHeight: 874))  // an iPhone upright
        #expect(!AuthLayout.isShort(windowHeight: 0))    // not measured yet
    }
}

// MARK: - Screen centering

@Suite("Screen centering")
struct ScreenCenteringTests {
    @Test("A status bar down one side counts as a side strip; a notch on both sides does not")
    func statusStripOnOneSide() {
        let duoLandscape = ScreenSafeArea(insets: EdgeInsets(top: 24, leading: 0, bottom: 20, trailing: 84))
        let notchLandscape = ScreenSafeArea(insets: EdgeInsets(top: 0, leading: 59, bottom: 21, trailing: 59))
        let portrait = ScreenSafeArea(insets: EdgeInsets(top: 59, leading: 0, bottom: 34, trailing: 0))
        #expect(duoLandscape.hasStatusStripOnOneSide)
        #expect(!notchLandscape.hasStatusStripOnOneSide)
        #expect(!portrait.hasStatusStripOnOneSide)
    }

    @Test("Even insets add nothing")
    func evenInsets() {
        let padding = ScreenCentering.extraPadding(for: EdgeInsets(top: 0, leading: 59, bottom: 0, trailing: 59))
        #expect(padding.leading == 0)
        #expect(padding.trailing == 0)
    }

    @Test("A status bar on the right is matched on the left")
    func trailingInset() {
        // iPhone Duo's open screen in landscape puts the status bar down the right edge.
        let padding = ScreenCentering.extraPadding(for: EdgeInsets(top: 24, leading: 0, bottom: 20, trailing: 84))
        #expect(padding.leading == 84)
        #expect(padding.trailing == 0)
    }

    @Test("Only the edges a view reaches count")
    func reachedEdges() {
        let screen = CGRect(x: 0, y: 0, width: 951, height: 669)
        let insets = EdgeInsets(top: 24, leading: 0, bottom: 20, trailing: 84)
        // A detail column running to the right edge feels the status bar strip.
        let detail = ScreenCentering.screenInsets(insets, screen: screen, view: CGRect(x: 0, y: 0, width: 951, height: 669), layoutDirection: .leftToRight)
        #expect(detail.trailing == 84)
        // A sheet in the middle of the screen reaches neither side.
        let sheet = ScreenCentering.screenInsets(insets, screen: screen, view: CGRect(x: 200, y: 60, width: 540, height: 600), layoutDirection: .leftToRight)
        #expect(sheet.leading == 0)
        #expect(sheet.trailing == 0)
    }

    @Test("Right to left, the right edge is the leading one")
    func rightToLeft() {
        let screen = CGRect(x: 0, y: 0, width: 951, height: 669)
        let insets = EdgeInsets(top: 0, leading: 84, bottom: 0, trailing: 0)
        let view = ScreenCentering.screenInsets(insets, screen: screen, view: CGRect(x: 400, y: 0, width: 551, height: 669), layoutDirection: .rightToLeft)
        #expect(view.leading == 84)
        #expect(view.trailing == 0)
    }

    @Test("A wider left inset is matched on the right")
    func leadingInset() {
        let padding = ScreenCentering.extraPadding(for: EdgeInsets(top: 0, leading: 62, bottom: 0, trailing: 20))
        #expect(padding.leading == 0)
        #expect(padding.trailing == 42)
    }
}

// MARK: - Chat background appearance

@Suite("Chat background appearance")
struct ChatBackgroundAppearanceTests {
    @Test("White and black sit at the ends of the scale")
    func luminanceEnds() {
        #expect(ChatBackgroundAppearance.relativeLuminance(red: 1, green: 1, blue: 1) == 1)
        #expect(ChatBackgroundAppearance.relativeLuminance(red: 0, green: 0, blue: 0) == 0)
    }

    @Test("The default gradient is bright enough for dark text")
    func defaultGradientIsLight() throws {
        // #4A90E2 → #50E3C2, the gradient the background settings start from.
        let scheme = try #require(ChatBackgroundAppearance.colorScheme(gradientFrom: "#4A90E2", to: "#50E3C2"))
        #expect(scheme == .light)
    }

    @Test("A dark color keeps light text")
    func darkColorIsDark() {
        #expect(ChatBackgroundAppearance.colorScheme(color: "#1C1C3A") == .dark)
        #expect(ChatBackgroundAppearance.colorScheme(color: "#FFFFFF") == .light)
    }

    @Test("A color it can't read leaves the system's choice")
    func unreadableColor() {
        #expect(ChatBackgroundAppearance.colorScheme(color: nil) == nil)
        #expect(ChatBackgroundAppearance.colorScheme(color: "not a color") == nil)
    }

    @Test("A photo's brightness is its average")
    func photo() throws {
        func photo(_ color: UIColor) -> Data {
            UIGraphicsImageRenderer(size: CGSize(width: 40, height: 40)).pngData { context in
                color.setFill()
                context.fill(CGRect(x: 0, y: 0, width: 40, height: 40))
            }
        }
        #expect(ChatBackgroundAppearance.colorScheme(imageData: photo(.white)) == .light)
        #expect(ChatBackgroundAppearance.colorScheme(imageData: photo(.black)) == .dark)
        #expect(ChatBackgroundAppearance.colorScheme(imageData: Data([1, 2, 3])) == nil)
    }
}

// MARK: - App localization

@Suite("App localization")
struct AppLocalizationTests {
    @Test("Text comes in the language asked for, not the system's")
    func picksLanguage() {
        #expect(AppLocalization.string("Send Message", languageCode: "ko") == "메시지 보내기")
        #expect(AppLocalization.string("Send Message", languageCode: "ja") == "メッセージを送信")
        #expect(AppLocalization.string("Send Message", languageCode: "en") == "Send Message")
    }

    @Test("Traditional Chinese has its own text, not Simplified")
    func traditionalChinese() {
        #expect(AppLocalization.string("Settings", languageCode: "zh-Hans") == "设置")
        #expect(AppLocalization.string("Settings", languageCode: "zh-Hant") == "設定")
    }

    @Test("English counts read as one or many")
    func englishPlurals() {
        #expect(AppLocalization.string("\(1) Members", languageCode: "en") == "1 Member")
        #expect(AppLocalization.string("\(3) Members", languageCode: "en") == "3 Members")
        #expect(AppLocalization.string("\(1) unread messages", languageCode: "en") == "1 unread message")
    }

    @Test("Every language has every string", arguments: ["ja", "zh-Hans", "zh-Hant", "es"])
    func everyLanguageIsComplete(language: String) throws {
        // Korean is the reference: the app was written in it first, so it has every key.
        let korean = try #require(Self.keys(in: "ko"))
        let other = try #require(Self.keys(in: language))
        #expect(korean.count > 400)
        #expect(korean.subtracting(other).sorted() == [])
        #expect(other.subtracting(korean).sorted() == [])
    }

    /// The keys of the compiled Localizable table, plain strings and plurals, for one language.
    private static func keys(in language: String) -> Set<String>? {
        let bundle = Bundle(for: LanguageManager.self)
        var keys = Set<String>()
        for type in ["strings", "stringsdict"] {
            if let path = bundle.path(forResource: "Localizable", ofType: type, inDirectory: nil, forLocalization: language),
               let table = NSDictionary(contentsOfFile: path) as? [String: Any] {
                keys.formUnion(table.keys)
            }
        }
        return keys.isEmpty ? nil : keys
    }

    @Test("A language the app doesn't have falls back to English")
    func fallsBackToEnglish() {
        #expect(AppLocalization.string("Send Message", languageCode: "fr") == "Send Message")
    }

    @Test("The picked language wins over the system's")
    func languageCode() throws {
        let defaults = try #require(UserDefaults(suiteName: "AppLocalizationTests-\(UUID().uuidString)"))
        defaults.set(["es-MX"], forKey: "AppleLanguages")
        #expect(AppLocalization.languageCode(defaults: defaults) == "es-MX")
        defaults.set("ja", forKey: AppLocalization.languageKey)
        #expect(AppLocalization.languageCode(defaults: defaults) == "ja")
    }

    @Test("The region's formats stay when the language changes")
    func keepsRegion() {
        let locale = AppLocalization.locale(languageCode: "ko", base: Locale(identifier: "en_GB"))
        #expect(locale.language.languageCode == "ko")
        #expect(locale.region == "GB")
    }
}

@Suite("Message runs")
struct MessageRunsTests {
    private let start = Date(timeIntervalSince1970: 1_000_000)

    private func item(_ sender: String, mine: Bool = false, minutes: Double) -> MessageRuns.Item {
        MessageRuns.Item(id: UUID(), sender: sender, isFromCurrentUser: mine, timestamp: start.addingTimeInterval(minutes * 60))
    }

    @Test("Messages one person sent close together share one time, on the last")
    func closeMessagesShareTheLast() {
        let items = [item("A", minutes: 0), item("A", minutes: 1), item("A", minutes: 4)]
        #expect(MessageRuns.runEnds(in: items) == [items[2].id])
    }

    @Test("A new sender, the reader's own message, or a long pause starts a new run")
    func runsBreak() {
        let items = [
            item("A", minutes: 0),
            item("B", minutes: 1),
            item("Me", mine: true, minutes: 2),
            item("Me", mine: true, minutes: 20),
            item("Me", mine: true, minutes: 21)
        ]
        #expect(MessageRuns.runEnds(in: items) == [items[0].id, items[1].id, items[2].id, items[4].id])
    }

    @Test("An empty chat has no runs, and a single message ends its own")
    func edges() {
        #expect(MessageRuns.runEnds(in: []).isEmpty)
        let one = item("A", minutes: 0)
        #expect(MessageRuns.runEnds(in: [one]) == [one.id])
    }
}

@Suite("Summary offer")
struct SummaryOfferTests {
    @Test("A chat opened with many unread messages offers a summary")
    func offersWhenManyUnread() {
        #expect(SummaryOffer.shows(unreadAtOpen: SummaryOffer.unreadThreshold, summaryEnabled: true, dismissed: false))
    }

    @Test("No offer for a few unread, with summaries off, or once closed", arguments: [
        (SummaryOffer.unreadThreshold - 1, true, false),
        (SummaryOffer.unreadThreshold, false, false),
        (SummaryOffer.unreadThreshold, true, true)
    ])
    func staysQuiet(unread: Int, enabled: Bool, dismissed: Bool) {
        #expect(!SummaryOffer.shows(unreadAtOpen: unread, summaryEnabled: enabled, dismissed: dismissed))
    }
}

// MARK: - Reply preview

/// Records what the preview asked to translate, and answers "[target] text" unless the target is failing.
private actor TranslateStub {
    private(set) var calls: [String] = []
    let failing: Set<String>
    let failingBack: Set<String>

    init(failing: Set<String> = [], failingBack: Set<String> = []) {
        self.failing = failing
        self.failingBack = failingBack
    }

    func translate(_ text: String, _ target: String) -> String? {
        calls.append(target)
        if failing.contains(target) { return nil }
        if failingBack.contains(target) { return nil }
        return "[\(target)] \(text)"
    }
}

@Suite("Reply preview")
struct ReplyPreviewTests {
    private func said(_ text: String, by sender: String) -> SummaryMessage {
        SummaryMessage(text: text, sender: sender, isFromCurrentUser: false, messageType: .text)
    }

    private func build(
        text: String, members: [String], recent: [SummaryMessage] = [], siri: String = "en",
        known: [String: String] = [:], stub: TranslateStub
    ) async -> ReplyPreview {
        await ReplyPreviewBuilder.build(
            text: text, members: members, recent: recent, siriLanguage: siri,
            knownLanguage: { known[$0] }, translate: { await stub.translate($0, $1) }
        )
    }

    @Test func senderLanguageComesFromTheText() {
        #expect(ReplyPreviewBuilder.senderLanguage(of: "펜션 예약했어요!", siriLanguage: "en") == "ko")
    }

    @Test func shortTextFallsBackToSiri() {
        #expect(ReplyPreviewBuilder.senderLanguage(of: "👍", siriLanguage: "ja") == "ja")
    }

    @Test func sameLanguageReadsAsWritten() async {
        let stub = TranslateStub()
        let recent = [said("펜션 예약 확인했어요 감사합니다", by: "한서연"), said("저도 내일 가능합니다 같이 가요", by: "강민재")]
        let preview = await build(text: "펜션 예약했어요!", members: ["한서연", "강민재"], recent: recent, stub: stub)
        #expect(preview.lines == [.init(language: "ko", members: ["한서연", "강민재"], reading: .asWritten)])
        #expect(await stub.calls.isEmpty)
    }

    @Test func otherLanguageIsTranslatedAndBack() async {
        let stub = TranslateStub()
        let recent = [said("I booked the pension yesterday, see you there", by: "Emma Kang")]
        let preview = await build(text: "펜션 예약했어요!", members: ["Emma Kang"], recent: recent, stub: stub)
        #expect(preview.lines == [.init(language: "en", members: ["Emma Kang"], reading: .translated("[en] 펜션 예약했어요!", back: "[ko] [en] 펜션 예약했어요!"))])
    }

    @Test func twoLanguagesTwoLines() async {
        let stub = TranslateStub()
        let recent = [
            said("昨日はありがとうございました、また今度行きましょう", by: "佐藤ゆき"),
            said("Gracias por la invitación, nos vemos pronto en la casa", by: "Lucía García"),
        ]
        let preview = await build(text: "See you at the pension tomorrow!", members: ["佐藤ゆき", "Lucía García"], recent: recent, stub: stub)
        #expect(preview.lines.map(\.language) == ["es", "ja"])
        #expect(preview.lines.allSatisfy { if case .translated = $0.reading { true } else { false } })
    }

    @Test func untranslatableIsFlagged() async {
        let stub = TranslateStub(failing: ["en"])
        let recent = [said("I booked the pension yesterday, see you there", by: "Emma Kang")]
        let preview = await build(text: "펜션 예약했어요!", members: ["Emma Kang"], recent: recent, stub: stub)
        #expect(preview.lines == [.init(language: "en", members: ["Emma Kang"], reading: .untranslatable)])
    }

    @Test func backTranslationFailureKeepsTheTranslation() async {
        let stub = TranslateStub(failingBack: ["ko"])
        let recent = [said("I booked the pension yesterday, see you there", by: "Emma Kang")]
        let preview = await build(text: "펜션 예약했어요!", members: ["Emma Kang"], recent: recent, stub: stub)
        #expect(preview.lines.first?.reading == .translated("[en] 펜션 예약했어요!", back: nil))
    }

    @Test func unknownLanguageMember() async {
        let stub = TranslateStub()
        let preview = await build(text: "펜션 예약했어요!", members: ["Nobody"], stub: stub)
        #expect(preview.lines == [.init(language: nil, members: ["Nobody"], reading: .unknownLanguage)])
        #expect(await stub.calls.isEmpty)
    }

    @Test func knownLanguageFallback() async {
        let stub = TranslateStub()
        let preview = await build(text: "펜션 예약했어요!", members: ["Emma Kang"], known: ["Emma Kang": "en"], stub: stub)
        #expect(preview.lines.first?.language == "en")
        #expect(preview.lines.first?.reading == .translated("[en] 펜션 예약했어요!", back: "[ko] [en] 펜션 예약했어요!"))
    }

    @Test func noMembersNoLines() async {
        let preview = await build(text: "펜션 예약했어요!", members: [], stub: TranslateStub())
        #expect(preview.lines.isEmpty)
    }

    @Test func moreReadersComeFirst() async {
        let stub = TranslateStub()
        let known = ["佐藤ゆき": "ja", "田中ひろし": "ja", "Lucía García": "es"]
        let preview = await build(
            text: "See you at the pension tomorrow!", members: ["Lucía García", "佐藤ゆき", "田中ひろし"],
            known: known, stub: stub
        )
        #expect(preview.lines.map(\.language) == ["ja", "es"], "two readers of Japanese before one of Spanish")
        #expect(preview.lines.first?.members == ["佐藤ゆき", "田中ひろし"])
    }

    @Test func linesAreOrderedTranslatedThenAsWrittenThenUnknown() async {
        let stub = TranslateStub()
        let recent = [
            said("펜션 예약 확인했어요 감사합니다", by: "한서연"),
            said("I booked the pension yesterday, see you there", by: "Emma Kang"),
        ]
        let preview = await build(text: "펜션 예약했어요!", members: ["Nobody", "한서연", "Emma Kang"], recent: recent, stub: stub)
        #expect(preview.lines.map(\.language) == ["en", "ko", nil])
    }
}

@Suite("Chat draft hand-off")
@MainActor
struct ChatDraftHandoffTests {

    @Test("A draft is taken once")
    func takeDraftOnce() {
        let handoff = ChatDraftHandoff()
        let room = UUID()

        handoff.hand("Draft from Siri", to: room)

        #expect(handoff.pending?.roomID == room)
        #expect(handoff.takeDraft(for: room) == "Draft from Siri")
        #expect(handoff.takeDraft(for: room) == nil)
        #expect(handoff.pending == nil)
    }

    @Test("Another chat can't take the draft, and it stays for its own")
    func takeDraftOnlyForItsRoom() {
        let handoff = ChatDraftHandoff()
        let room = UUID()

        handoff.hand("Draft from Siri", to: room)

        #expect(handoff.takeDraft(for: UUID()) == nil)
        #expect(handoff.pending?.roomID == room)
        #expect(handoff.takeDraft(for: room) == "Draft from Siri")
    }

    @Test("A draft fills an empty field, and joins unsent text on a new line", arguments: [
        ("", "Draft from Siri"),
        ("  \n", "Draft from Siri"),
        ("Running late", "Running late\nDraft from Siri"),
        ("Running late\n", "Running late\nDraft from Siri"),
    ])
    func draftMergesIntoTheField(field: String, expected: String) {
        #expect(ChatDraftHandoff.merged("Draft from Siri", into: field) == expected)
    }

    @Test("A newer draft replaces the one not taken yet")
    func newerDraftReplacesOlder() {
        let handoff = ChatDraftHandoff()
        let first = UUID()
        let second = UUID()

        handoff.hand("First", to: first)
        handoff.hand("Second", to: second)

        #expect(handoff.takeDraft(for: first) == nil)
        #expect(handoff.takeDraft(for: second) == "Second")
    }
}

@MainActor
@Suite("Pinned chats and favorite friends")
struct PinsAndFavoritesTests {
    private func makeContext() throws -> ModelContext {
        let container = try ModelContainer(
            for: Message.self, ChatRoom.self, User.self, Friendship.self,
            configurations: ModelConfiguration(isStoredInMemoryOnly: true)
        )
        return ModelContext(container)
    }

    private func room(_ name: String, minutesAgo: Double, in context: ModelContext) -> ChatRoom {
        let room = ChatRoom(name: name)
        room.timestamp = Date(timeIntervalSince1970: 1_000_000 - minutesAgo * 60)
        context.insert(room)
        return room
    }

    @Test("Pinned chats come first in the order they were pinned, the rest by their last message")
    func pinnedChatsComeFirst() async throws {
        let context = try makeContext()
        let repo = LocalChatRoomRepository(modelContext: context)
        let newest = room("Newest", minutesAgo: 1, in: context)
        let older = room("Older", minutesAgo: 5, in: context)
        let oldest = room("Oldest", minutesAgo: 60, in: context)
        let quiet = room("Quiet", minutesAgo: 120, in: context)
        #expect(try await repo.setPinned(true, of: oldest) == .applied)
        #expect(try await repo.setPinned(true, of: quiet) == .applied)

        let order = ChatRoom.listOrder([newest, older, oldest, quiet]).map(\.name)
        #expect(order == ["Oldest", "Quiet", "Newest", "Older"])
    }

    @Test("A fourth pin is refused and changes nothing")
    func fourthPinIsRefused() async throws {
        let context = try makeContext()
        let repo = LocalChatRoomRepository(modelContext: context)
        let rooms = (0..<4).map { room("Room \($0)", minutesAgo: Double($0), in: context) }
        for pinned in rooms.prefix(3) {
            #expect(try await repo.setPinned(true, of: pinned) == .applied)
        }

        #expect(try await repo.setPinned(true, of: rooms[3]) == .limitReached)
        #expect(!rooms[3].isPinned)
        #expect(rooms.filter(\.isPinned).count == PinLimits.chats)

        let theirs = ChatRoom(name: "Theirs", ownerUserId: "other")
        context.insert(theirs)
        #expect(try await repo.setPinned(true, of: theirs) == .applied, "each account has its own three")
    }

    @Test("Unpinning frees a place, and pinning a pinned chat keeps its place")
    func unpinFreesAPlace() async throws {
        let context = try makeContext()
        let repo = LocalChatRoomRepository(modelContext: context)
        let rooms = (0..<4).map { room("Room \($0)", minutesAgo: Double($0), in: context) }
        for pinned in rooms.prefix(3) { _ = try await repo.setPinned(true, of: pinned) }
        let firstPinnedAt = rooms[0].pinnedAt

        #expect(try await repo.setPinned(true, of: rooms[0]) == .applied)
        #expect(rooms[0].pinnedAt == firstPinnedAt)
        #expect(try await repo.setPinned(false, of: rooms[1]) == .applied)
        #expect(!rooms[1].isPinned)
        #expect(try await repo.setPinned(true, of: rooms[3]) == .applied)
    }

    private func friend(_ name: String, owner: String, favorite: Bool = false, in context: ModelContext) -> Friendship {
        let friendship = Friendship(userId: owner, friendId: UUID().uuidString, friendName: name, friendEmail: "\(name)@example.com", status: .accepted)
        friendship.isFavorite = favorite
        context.insert(friendship)
        return friendship
    }

    @Test("A fourth favorite is refused; removing one always works")
    func fourthFavoriteIsRefused() throws {
        let context = try makeContext()
        let repo = LocalFriendshipRepository(modelContext: context)
        let friends = (0..<4).map { friend("F\($0)", owner: "me", in: context) }
        for favorite in friends.prefix(3) {
            #expect(try repo.setFavorite(true, of: favorite) == .applied)
        }

        #expect(try repo.setFavorite(true, of: friends[3]) == .limitReached)
        #expect(!friends[3].isFavorite)
        #expect(try repo.setFavorite(false, of: friends[0]) == .applied)
        #expect(try repo.setFavorite(true, of: friends[3]) == .applied)
    }

    @Test("Only the owner's own favorites count toward the limit")
    func limitIsPerOwner() throws {
        let context = try makeContext()
        let repo = LocalFriendshipRepository(modelContext: context)
        for i in 0..<3 { _ = friend("Theirs \(i)", owner: "someone else", favorite: true, in: context) }
        let mine = friend("Mine", owner: "me", in: context)

        #expect(try repo.setFavorite(true, of: mine) == .applied)
    }

    @Test("Favorites made before the limit stay, but no new one is added past it")
    func olderFavoritesStay() throws {
        let context = try makeContext()
        let repo = LocalFriendshipRepository(modelContext: context)
        let old = (0..<5).map { friend("Old \($0)", owner: "me", favorite: true, in: context) }
        let new = friend("New", owner: "me", in: context)

        #expect(old.allSatisfy { $0.isFavorite })
        #expect(try repo.setFavorite(true, of: new) == .limitReached)
        #expect(try repo.setFavorite(false, of: old[0]) == .applied)
        #expect(try repo.setFavorite(true, of: new) == .limitReached, "still four favorites")
    }
}

// MARK: - Following the newest message

@Suite("Following the newest message")
struct NewestMessageFollowerTests {
    @Test("A chat opens following its newest message")
    func startsFollowing() {
        #expect(NewestMessageFollower().isFollowing)
    }

    @Test("A finger on the chat stops the following", arguments: [ScrollPhase.tracking, .interacting, .decelerating])
    func userScrollStopsFollowing(phase: ScrollPhase) {
        var follower = NewestMessageFollower()
        follower.scrollPhaseChanged(to: phase, distanceToEnd: 0)
        #expect(!follower.isFollowing)
    }

    @Test("Where a scroll ends decides whether it follows again", arguments: [
        (CGFloat(-200), true), (0, true), (NewestMessageFollower.tolerance, true), (NewestMessageFollower.tolerance + 1, false), (500, false)
    ])
    func restingPlaceDecides(distance: CGFloat, follows: Bool) {
        var follower = NewestMessageFollower()
        follower.scrollPhaseChanged(to: .interacting, distanceToEnd: distance)
        follower.scrollPhaseChanged(to: .idle, distanceToEnd: distance)
        #expect(follower.isFollowing == follows)
    }

    @Test("The app's own scrolling changes nothing")
    func programmaticScrollKeepsState() {
        var follower = NewestMessageFollower()
        follower.scrollPhaseChanged(to: .animating, distanceToEnd: 300)
        #expect(follower.isFollowing)

        follower.scrollPhaseChanged(to: .interacting, distanceToEnd: 300)
        follower.scrollPhaseChanged(to: .animating, distanceToEnd: 300)
        #expect(!follower.isFollowing)
    }

    @Test("At its end a chat has nothing left to scroll, whatever covers its top and bottom", arguments: [
        // Measured at the end of a chat: on an iPhone upright and sideways, and on an iPad.
        (ConversationLayout(contentHeight: 745, containerHeight: 624, topInset: 116, bottomInset: 134), CGFloat(5)),
        (ConversationLayout(contentHeight: 545, containerHeight: 250, topInset: 78, bottomInset: 74), CGFloat(217)),
        (ConversationLayout(contentHeight: 572, containerHeight: 539.5, topInset: 64, bottomInset: 120.5), CGFloat(-31.5))
    ])
    func nothingLeftAtTheEnd(layout: ConversationLayout, offset: CGFloat) {
        #expect(layout.distanceToEnd(atOffset: offset) == 0)
        #expect(layout.distanceToEnd(atOffset: offset - 80) == 80)
    }

    @Test("A chat that fits the screen is at its end")
    func shortChatIsAtItsEnd() {
        let short = ConversationLayout(contentHeight: 548, containerHeight: 586, topInset: 64, bottomInset: 74)
        #expect(short.distanceToEnd(atOffset: -64) < 0)
    }

    private func message(_ seconds: Double, mine: Bool = false) -> NewestMessage {
        NewestMessage(id: UUID(), timestamp: Date(timeIntervalSince1970: seconds), isFromCurrentUser: mine)
    }

    @Test("A new message scrolls the chat only for a reader at the end, or when it is their own")
    func newMessagesScroll() {
        var follower = NewestMessageFollower()
        let last = message(100)
        #expect(follower.shouldShow(last, after: nil), "the chat has just loaded")
        #expect(follower.shouldShow(message(200), after: last))

        follower.scrollPhaseChanged(to: .interacting, distanceToEnd: 900)
        #expect(!follower.shouldShow(message(200), after: last))
        #expect(follower.shouldShow(message(200, mine: true), after: last))
    }

    @Test("Older messages loading, or the newest one going away, doesn't scroll the chat")
    func otherChangesDontScroll() {
        let follower = NewestMessageFollower()
        let last = message(100, mine: true)
        #expect(!follower.shouldShow(last, after: last))
        #expect(!follower.shouldShow(message(50, mine: true), after: last))
        #expect(!follower.shouldShow(nil, after: last))
    }
}

// MARK: - Scheduled messages

@Suite("Sending scheduled messages")
@MainActor
struct ScheduledMessageSenderTests {
    private let context: ModelContext
    private let room = ChatRoom(name: "Mina", ownerUserId: "me")
    private let openChats = OpenChats()
    private let responder = RecordingAutoResponder()
    private let now = Date()

    init() throws {
        let container = try ModelContainer(
            for: Message.self, ChatRoom.self,
            configurations: ModelConfiguration(isStoredInMemoryOnly: true)
        )
        context = ModelContext(container)
        context.insert(room)
        try context.save()
    }

    private var sender: ScheduledMessageSender {
        ScheduledMessageSender(
            messageRepository: LocalMessageRepository(modelContext: context),
            chatRoomRepository: LocalChatRoomRepository(modelContext: context),
            autoResponder: responder,
            openChats: openChats
        )
    }

    @discardableResult
    private func schedule(_ text: String, in room: ChatRoom, dueIn seconds: Double) throws -> Message {
        let message = Message(text: text, isFromCurrentUser: true, chatRoomId: room.id.uuidString)
        message.scheduledFor = now.addingTimeInterval(seconds)
        message.isPendingScheduled = true
        context.insert(message)
        try context.save()
        return message
    }

    @Test("A due message goes out in a chat that isn't open: timer, time, preview and an answer")
    func sendsWithTheChatClosed() async throws {
        room.disappearingDuration = 60
        let due = try schedule("good morning", in: room, dueIn: -1)
        let later = try schedule("good night", in: room, dueIn: 3600)

        await sender.sendDueMessages(ownedBy: "me", now: now)

        #expect(!due.isPendingScheduled && due.scheduledFor == nil)
        #expect(due.timestamp == now)
        #expect(due.isDisappearing && due.disappearAfterSeconds == 60)
        #expect(room.lastMessage == "good morning")
        #expect(room.timestamp == now)
        #expect(later.isPendingScheduled)
        #expect(await eventually { responder.lastMessageWhenAsked.count == 1 })
    }

    @Test("An open chat is handed what went out, in the order it was scheduled for, and answers itself")
    func handsOverToAnOpenChat() async throws {
        let screen = FakeOpenChat(roomID: room.id)
        openChats.register(screen)
        try schedule("second", in: room, dueIn: -10)
        try schedule("first", in: room, dueIn: -20)

        await sender.sendDueMessages(ownedBy: "me", now: now)

        #expect(screen.sent.map(\.text) == ["first", "second"])
        #expect(room.lastMessage == "second")
        #expect(responder.lastMessageWhenAsked.isEmpty)
    }

    @Test("Another account's scheduled message waits until they sign in")
    func leavesOtherAccountsAlone() async throws {
        let theirs = ChatRoom(name: "Theirs", ownerUserId: "other")
        context.insert(theirs)
        let message = try schedule("hi", in: theirs, dueIn: -1)

        await sender.sendDueMessages(ownedBy: "me", now: now)

        #expect(message.isPendingScheduled)
    }
}

// MARK: - Blocking

@Suite("Blocking from a chat")
@MainActor
struct BlockListTests {
    private let repository: LocalFriendshipRepository
    private var blockList: BlockList { BlockList(friendships: repository) }

    init() throws {
        let container = try ModelContainer(
            for: Message.self, ChatRoom.self, User.self, Friendship.self,
            configurations: ModelConfiguration(isStoredInMemoryOnly: true)
        )
        repository = LocalFriendshipRepository(modelContext: ModelContext(container))
    }

    @Test("Someone who is only a name can be blocked and unblocked without becoming a friend")
    func strangerByName() throws {
        let room = ChatRoom(name: "Mina", ownerUserId: "me")
        #expect(!blockList.isBlocked("Mina", in: room))

        try blockList.block("Mina", in: room)
        #expect(blockList.isBlocked("Mina", in: room))
        #expect(try repository.friendships(ownedBy: "me").map(\.status) == [.blocked])

        try blockList.unblock("Mina", in: room)
        #expect(!blockList.isBlocked("Mina", in: room))
        #expect(try repository.statusesByName(ownedBy: "me") == ["Mina": .stranger])

        try blockList.block("Mina", in: room)
        #expect(try repository.friendships(ownedBy: "me").count == 1, "blocking again uses the same record")
    }

    @Test("A friend is found by account when the chat knows it, and is a friend again after unblocking")
    func friendByAccount() throws {
        let friend = Friendship(userId: "me", friendId: "mina-id", friendName: "Mina Kim", friendEmail: "", status: .accepted)
        try repository.addFriendships([friend])
        let room = ChatRoom(name: "Mina", ownerUserId: "me")
        room.otherUserId = "mina-id"

        try blockList.block("Mina", in: room)
        #expect(friend.status == .blocked && blockList.isBlocked("Mina", in: room))
        try blockList.unblock("Mina", in: room)
        #expect(friend.status == .accepted)
    }

    @Test("In a group only the member is blocked, and only for the account that blocked them")
    func groupMember() throws {
        let group = ChatRoom(name: "Family", ownerUserId: "me")
        group.memberNames = ["Jisoo", "Minho"]
        let theirs = ChatRoom(name: "Family", ownerUserId: "other")
        theirs.memberNames = ["Jisoo"]

        try blockList.block("Jisoo", in: group)

        #expect(blockList.isBlocked("Jisoo", in: group))
        #expect(!blockList.isBlocked("Minho", in: group))
        #expect(!blockList.isBlocked("Jisoo", in: theirs))
    }
}

// MARK: - Location

@Suite("Reading the location to share")
@MainActor
struct LocationManagerTests {
    private final class FakeSource: LocationSource {
        weak var delegate: (any CLLocationManagerDelegate)?
        var authorizationStatus: CLAuthorizationStatus
        private(set) var asked = 0
        private(set) var reads = 0

        init(_ status: CLAuthorizationStatus) { authorizationStatus = status }
        func requestWhenInUseAuthorization() { asked += 1 }
        func requestLocation() { reads += 1 }
    }

    private let system = CLLocationManager()

    @Test("Nothing is read until the user shares, even when it is allowed")
    func readsNothingOnItsOwn() {
        let source = FakeSource(.authorizedWhenInUse)
        let manager = LocationManager(source: source)
        manager.locationManagerDidChangeAuthorization(system)
        #expect(source.reads == 0)
    }

    @Test("Every share reads the location again")
    func readsAfreshEachTime() async {
        let source = FakeSource(.authorizedWhenInUse)
        let manager = LocationManager(source: source)
        for (index, latitude) in [37.5, 40.7].enumerated() {
            async let reading = manager.currentLocation()
            #expect(await eventually { source.reads == index + 1 })
            manager.locationManager(system, didUpdateLocations: [CLLocation(latitude: latitude, longitude: 0)])
            guard case .located(let location) = await reading else { Issue.record("no location"); return }
            #expect(location.coordinate.latitude == latitude)
        }
    }

    @Test("Permission is asked for first; allowing reads the location, refusing says so")
    func asksForPermission() async {
        for (answer, allowed) in [(CLAuthorizationStatus.authorizedWhenInUse, true), (.denied, false)] {
            let source = FakeSource(.notDetermined)
            let manager = LocationManager(source: source)
            async let reading = manager.currentLocation()
            #expect(await eventually { source.asked == 1 })
            manager.locationManagerDidChangeAuthorization(system)
            #expect(source.reads == 0, "not answered yet")
            source.authorizationStatus = answer
            manager.locationManagerDidChangeAuthorization(system)
            if allowed { manager.locationManager(system, didUpdateLocations: [CLLocation(latitude: 1, longitude: 2)]) }
            switch await reading {
            case .located: #expect(allowed)
            case .denied: #expect(!allowed)
            default: Issue.record("unexpected reading")
            }
        }
    }

    @Test("A failed reading is reported, and a second share during one is ignored")
    func failureAndOverlap() async {
        let source = FakeSource(.authorizedWhenInUse)
        let manager = LocationManager(source: source)
        async let reading = manager.currentLocation()
        #expect(await eventually { source.reads == 1 })
        if await manager.currentLocation() != nil { Issue.record("a second reading started") }
        manager.locationManager(system, didFailWithError: CLError(.locationUnknown))
        guard case .failed = await reading else { Issue.record("expected a failure"); return }
    }
}
