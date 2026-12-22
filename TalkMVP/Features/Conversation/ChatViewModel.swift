//
//  ChatViewModel.swift
//  TalkMVP
//
//  Created by David Song on 9/26/25.
//  Copyright © 2025–2026 David Song. All rights reserved.
//

import Foundation
import SwiftData
import UIKit
import SwiftUI
import os

private let vmLogger = Logger(subsystem: Bundle.main.bundleIdentifier ?? "TalkMVP", category: "ChatViewModel")

@MainActor
@Observable
class ChatViewModel: OpenChat {
    var messages: [Message] = []
    /// The last message, for the conversation to notice a new one by.
    var newestMessage: NewestMessage? {
        messages.last.map { NewestMessage(id: $0.id, timestamp: $0.timestamp, isFromCurrentUser: $0.isFromCurrentUser) }
    }
    var newMessageText: String = ""
    var otherUserTyping = false
    var replyingToMessage: Message?
    var errorMessage: String?
    /// Replies the user can pick instead of typing; empty unless the other side spoke last.
    private(set) var replySuggestions: [String] = []
    /// Voice messages being written down right now. The first one in a language can take a
    /// while, since the speech model is downloaded then.
    private(set) var transcribingMessageIDs: Set<UUID> = []
    /// Words related to the current search, looked up on device; empty when searching by meaning is off.
    private(set) var relatedSearchTerms: [String] = []
    private(set) var isExpandingSearch = false

    // MARK: - Pagination
    private static let pageSize = 50
    private(set) var hasMoreMessages = true
    private var isLoadingMore = false

    // Dependencies injected via constructor (Dependency Inversion Principle)
    /// Messages that loaded replies answer, further back than what is loaded.
    private var olderAnsweredMessages: [UUID: Message] = [:]
    private let messageRepository: MessageRepositoryProtocol
    private let chatRoomRepository: ChatRoomRepositoryProtocol
    private let autoResponder: AutoResponding
    private let replySuggester: ReplySuggesting
    private let voiceTranscriber: VoiceTranscribing
    private let photoDescriber: PhotoDescribing
    private let searchExpander: SearchQueryExpanding
    private let searchByMeaningEnabled: () -> Bool
    /// Bumped by every search, so a lookup that returns after a newer one started is ignored.
    private var searchGeneration = 0
    private let replySuggestionsEnabled: () -> Bool
    @ObservationIgnored private var suggestionTask: Task<Void, Never>?
    private var chatRoom: ChatRoom
    let roomID: UUID
    /// Whether the user is looking at this chat; set by its screen.
    private(set) var isOnScreen = false
    private var chatService: ChatServiceProtocol?

    init(
        messageRepository: MessageRepositoryProtocol,
        chatRoomRepository: ChatRoomRepositoryProtocol,
        chatRoom: ChatRoom,
        chatService: ChatServiceProtocol? = nil,
        autoResponder: AutoResponding,
        openChats: OpenChats? = nil,
        replySuggester: ReplySuggesting = OnDeviceReplySuggester(),
        replySuggestionsEnabled: @escaping () -> Bool = { AIFeatureSettings.replySuggestions.isOn },
        voiceTranscriber: VoiceTranscribing = OnDeviceVoiceTranscriber(),
        photoDescriber: PhotoDescribing = OnDevicePhotoDescriber(),
        searchExpander: SearchQueryExpanding = OnDeviceSearchExpander(),
        searchByMeaningEnabled: @escaping () -> Bool = { AIFeatureSettings.search.isOn }
    ) {
        self.messageRepository = messageRepository
        self.chatRoomRepository = chatRoomRepository
        self.autoResponder = autoResponder
        self.replySuggester = replySuggester
        self.replySuggestionsEnabled = replySuggestionsEnabled
        self.voiceTranscriber = voiceTranscriber
        self.photoDescriber = photoDescriber
        self.searchExpander = searchExpander
        self.searchByMeaningEnabled = searchByMeaningEnabled
        self.chatRoom = chatRoom
        self.roomID = chatRoom.id
        self.chatService = chatService
        (openChats ?? .shared).register(self)

        Task {
            await loadMessages()
        }
        Task {
            await markAsRead()
        }
    }

    /// The chat came in front of the user, on opening or back from another tab: whatever arrived
    /// meanwhile has now been seen.
    func appeared() {
        isOnScreen = true
        Task { await markAsRead() }
    }

    func disappeared() {
        isOnScreen = false
    }

    // Convenience initializer for existing code (backward compatibility)
    convenience init(modelContext: ModelContext, chatRoom: ChatRoom, chatService: ChatServiceProtocol? = nil) {
        #if DEBUG
        let replySuggester = DelayedReplySuggester.wrapping(OnDeviceReplySuggester())
        #else
        let replySuggester = OnDeviceReplySuggester()
        #endif
        self.init(
            messageRepository: LocalMessageRepository(modelContext: modelContext),
            chatRoomRepository: LocalChatRoomRepository(modelContext: modelContext),
            chatRoom: chatRoom,
            chatService: chatService,
            autoResponder: AutoResponseService.standard(modelContext: modelContext),
            replySuggester: replySuggester
        )
    }

    deinit {
        suggestionTask?.cancel()
    }

    func loadMessages() async {
        do {
            let fetched = try await messageRepository.fetchMessages(
                for: chatRoom.id.uuidString,
                limit: Self.pageSize,
                before: nil
            )
            messages = fetched
            hasMoreMessages = fetched.count == Self.pageSize
            await loadAnsweredMessages()
            refreshReplySuggestions()
        } catch {
            vmLogger.error("Failed to load messages: \(error.localizedDescription, privacy: .public)")
            errorMessage = AppLocalization.string("Failed to load messages.")
        }
    }

    func loadMoreMessages() async {
        guard hasMoreMessages, !isLoadingMore else { return }
        isLoadingMore = true
        defer { isLoadingMore = false }

        let oldestTimestamp = messages.first?.timestamp
        do {
            let older = try await messageRepository.fetchMessages(
                for: chatRoom.id.uuidString,
                limit: Self.pageSize,
                before: oldestTimestamp
            )
            // Prepend older messages; avoid duplicates at the seam
            let existingIds = Set(messages.map { $0.id })
            let unique = older.filter { !existingIds.contains($0.id) }
            messages = unique + messages
            hasMoreMessages = older.count == Self.pageSize
            await loadAnsweredMessages()
        } catch {
            vmLogger.error("Failed to load more messages: \(error.localizedDescription, privacy: .public)")
        }
    }

    // MARK: - Replies

    /// The message a reply answers, or nil for a message that isn't a reply or answers one that
    /// has been deleted or has disappeared.
    func original(answeredBy message: Message) -> Message? {
        guard let id = message.replyToMessageId else { return nil }
        let original = messages.first { $0.id == id } ?? olderAnsweredMessages[id]
        return original?.hasExpired() == true ? nil : original
    }

    /// Fetches the messages that loaded replies answer but that are further back than what is
    /// loaded. Starts over each time, so one that has since been loaded is no longer kept here.
    private func loadAnsweredMessages() async {
        let missing = Set(messages.compactMap(\.replyToMessageId)).subtracting(messages.map(\.id))
        guard !missing.isEmpty else {
            olderAnsweredMessages = [:]
            return
        }
        do {
            let found = try await messageRepository.fetchMessages(withIDs: missing)
            olderAnsweredMessages = Dictionary(found.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        } catch {
            vmLogger.error("Failed to load answered messages: \(error.localizedDescription, privacy: .public)")
        }
    }

    // MARK: - Sending

    @discardableResult
    func sendMessage() -> Task<Void, Never>? {
        guard !newMessageText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }

        let message = Message(
            text: newMessageText,
            isFromCurrentUser: true,
            chatRoomId: chatRoom.id.uuidString,
            replyToMessageId: replyingToMessage?.id
        )
        newMessageText = ""
        replyingToMessage = nil

        return deliver(
            message,
            failureMessage: AppLocalization.string("Failed to send message.")
        )
    }

    /// Sends what was typed under a photo, video or file as a message of its own, right after it.
    /// Sending the attachment already has the other side answer, once they can see both.
    @discardableResult
    func sendCaption(_ text: String) -> Task<Void, Never>? {
        let caption = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !caption.isEmpty else { return nil }
        return deliver(
            Message(text: caption, isFromCurrentUser: true, chatRoomId: chatRoom.id.uuidString),
            failureMessage: AppLocalization.string("Failed to send message."),
            requestsReply: false
        )
    }

    /// Sends the photo, then has it described on device (iOS 27 and later) for VoiceOver,
    /// search and the other side's reply, which waits for the description.
    @discardableResult
    func sendImage(_ imageData: Data) -> Task<Void, Never> {
        let describer = photoDescriber
        let language = AppLocalization.languageCode()
        return deliver(
            Message(imageData: imageData, isFromCurrentUser: true, chatRoomId: chatRoom.id.uuidString),
            failureMessage: AppLocalization.string("Failed to send image."),
            thenWorkOut: { message in
                message.imageDescription = await describer.describe(imageData, languageCode: language)
            }
        )
    }

    /// Sends the recording, then writes down what was said. The other side answers only once
    /// the transcript is in, so its reply can be about the words rather than "a voice message".
    @discardableResult
    func sendVoiceMessage(audioData: Data, duration: Double) -> Task<Void, Never> {
        // Spoken most likely in the language this chat is written in.
        let language = ConversationLanguage.code(for: SummaryMessage.conversation(messages), fallbackCode: AppLocalization.languageCode())
        let transcriber = voiceTranscriber
        return deliver(
            Message(audioData: audioData, duration: duration, isFromCurrentUser: true, chatRoomId: chatRoom.id.uuidString),
            failureMessage: AppLocalization.string("Failed to send voice message."),
            thenWorkOut: { [weak self] message in
                self?.transcribingMessageIDs.insert(message.id)
                message.transcript = await transcriber.transcribe(audioData, languageCode: language)
                self?.transcribingMessageIDs.remove(message.id)
            }
        )
    }

    @discardableResult
    func sendFile(fileName: String, fileExtension: String, fileSize: Int, fileURL: String? = nil) -> Task<Void, Never> {
        let message = Message(
            fileName: fileName,
            fileExtension: fileExtension,
            fileSize: fileSize,
            isFromCurrentUser: true,
            chatRoomId: chatRoom.id.uuidString
        )
        message.fileURL = fileURL
        return deliver(
            message,
            failureMessage: AppLocalization.string("Failed to send file.")
        )
    }

    @discardableResult
    func sendVideo(_ videoData: Data, fileExtension: String = AttachmentPreviewer.fallbackVideoExtension) -> Task<Void, Never> {
        let message = Message(
            text: AppLocalization.string("Sent a video"),
            isFromCurrentUser: true,
            chatRoomId: chatRoom.id.uuidString,
            messageType: .video
        )
        message.videoData = videoData
        // Playing it back needs the container format, which the raw data does not carry.
        message.fileExtension = fileExtension
        return deliver(
            message,
            failureMessage: AppLocalization.string("Failed to send video.")
        )
    }

    @discardableResult
    func sendLocationMessage(latitude: Double, longitude: Double) -> Task<Void, Never> {
        deliver(
            Message(latitude: latitude, longitude: longitude, isFromCurrentUser: true, chatRoomId: chatRoom.id.uuidString),
            failureMessage: AppLocalization.string("Failed to send location."),
            requestsReply: false
        )
    }

    /// The one path every outgoing message takes: apply the room's options, persist it,
    /// show it, update the chat list preview and hand it to the real-time service, then
    /// (unless the caller opts out) trigger the simulated reply. If persisting fails the
    /// message is taken back out of the conversation and `errorMessage` is set.
    private func deliver(
        _ message: Message,
        failureMessage: String,
        requestsReply: Bool = true
    ) -> Task<Void, Never> {
        message.applyOptions(of: chatRoom)
        // Once the user has answered, the suggestions for the previous message are moot.
        clearReplySuggestions()

        let task = Task {
            do {
                try await messageRepository.saveMessage(message)
                messages.append(message)
                try await chatRoomRepository.updateChatRoom(chatRoom, lastMessage: message.previewText, timestamp: Date())
                chatService?.sendMessage(message, to: chatRoom)
            } catch {
                vmLogger.error("Failed to send \(message.messageType.rawValue, privacy: .public) message: \(error.localizedDescription, privacy: .public)")
                errorMessage = failureMessage
                if let index = messages.lastIndex(where: { $0.id == message.id }) {
                    messages.remove(at: index)
                }
            }
        }

        if requestsReply {
            sendAutoResponse()
        }
        return task
    }

    /// Delivers a message whose content the app works out on device afterwards (what a voice
    /// message says, what a photo shows), saves what `workOut` found, and only then has the other
    /// side answer, so the reply can be about it.
    private func deliver(
        _ message: Message,
        failureMessage: String,
        thenWorkOut workOut: @escaping (Message) async -> Void
    ) -> Task<Void, Never> {
        let delivery = deliver(message, failureMessage: failureMessage, requestsReply: false)
        return Task {
            await delivery.value
            guard messages.contains(where: { $0.id == message.id }) else { return } // not delivered
            await workOut(message)
            do {
                try await messageRepository.updateMessage(message)
            } catch {
                vmLogger.error("Failed to save what was worked out about a message: \(error.localizedDescription, privacy: .public)")
            }
            sendAutoResponse()
        }
    }

    private func sendAutoResponse() {
        // Capture the dependencies up front so the pending reply (a few seconds away)
        // doesn't keep this view model alive after the chat screen has closed. The reply itself
        // comes back through `receive`, to whichever screen shows the chat by then.
        let responder = autoResponder
        let room = chatRoom
        Task { [weak self] in
            do {
                try await responder.generateResponse(for: room, onTypingChange: { typing in self?.otherUserTyping = typing })
            } catch {
                vmLogger.error("Auto response failed: \(error.localizedDescription, privacy: .public)")
            }
        }
    }

    func receive(_ message: Message) {
        markSentMessagesAsRead()
        // The first load can have picked it up already, in a chat opened just now.
        guard !messages.contains(where: { $0.id == message.id }) else { return }
        messages.append(message)
        refreshReplySuggestions()
    }

    // MARK: - Summary

    /// The latest `limit` messages from the store, oldest first, rather than just the page on
    /// screen, so a summary can cover more than what has been scrolled through.
    func recentConversation(limit: Int) async -> [SummaryMessage] {
        do {
            return SummaryMessage.conversation(
                try await messageRepository.fetchMessages(for: chatRoom.id.uuidString, limit: limit, before: nil)
            )
        } catch {
            vmLogger.error("Failed to load messages for a summary: \(error.localizedDescription, privacy: .public)")
            return SummaryMessage.conversation(messages)
        }
    }

    // MARK: - Search

    /// The messages a search finds: those with the query's words and, when searching by meaning,
    /// those with the related terms looked up for it.
    func searchResults(for query: String) -> [Message] {
        MessageSearch.filter(messages, query: query, relatedTerms: relatedSearchTerms)
    }

    /// Looks up words related to `query` on device once typing pauses, so search also finds
    /// messages that say the same thing differently ("저녁 약속" finds "dinner tonight"). Call it
    /// whenever the query changes.
    func expandSearch(for query: String, after pause: Duration = .milliseconds(400)) async {
        searchGeneration += 1
        let generation = searchGeneration
        relatedSearchTerms = []
        isExpandingSearch = false
        let query = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard searchByMeaningEnabled(), query.count >= 2 else { return }
        try? await Task.sleep(for: pause)
        guard generation == searchGeneration, !Task.isCancelled else { return }
        isExpandingSearch = true
        let terms = await searchExpander.relatedTerms(for: query, in: SummaryMessage.conversation(messages.suffix(100)))
        guard generation == searchGeneration else { return }
        relatedSearchTerms = terms
        isExpandingSearch = false
    }

    // MARK: - Reply suggestions

    /// Asks for new suggestions when the other side has the last word, and clears them
    /// otherwise. A request still running is cancelled, so stale suggestions never land.
    /// - Returns: The request, for tests to await; nil when nothing was asked for.
    @discardableResult
    func refreshReplySuggestions() -> Task<Void, Never>? {
        clearReplySuggestions()
        guard replySuggestionsEnabled(), case let conversation = SummaryMessage.conversation(messages.suffix(10)),
              let last = conversation.last, !last.isFromCurrentUser else { return nil }
        let suggester = replySuggester
        let task = Task { [weak self] in
            let suggestions = await suggester.suggestions(for: conversation)
            guard !Task.isCancelled else { return }
            self?.replySuggestions = suggestions
        }
        suggestionTask = task
        return task
    }

    func clearReplySuggestions() {
        suggestionTask?.cancel()
        suggestionTask = nil
        if !replySuggestions.isEmpty { replySuggestions = [] }
    }

    func markSentMessagesAsRead() {
        let unread = messages.filter { $0.isFromCurrentUser && !$0.isRead && !$0.isPendingScheduled }
        guard !unread.isEmpty else { return }
        unread.forEach { $0.isRead = true }
        Task {
            for msg in unread {
                try? await messageRepository.updateMessage(msg)
            }
        }
    }

    private func markAsRead() async {
        do {
            try await chatRoomRepository.updateUnreadCount(for: chatRoom.id, count: 0)
            chatService?.markAsRead(chatRoom: chatRoom)
        } catch {
            vmLogger.error("Failed to mark as read: \(error.localizedDescription, privacy: .public)")
        }
    }

    // MARK: - 답장 관련 메서드들

    func setReplyMessage(_ message: Message?) {
        replyingToMessage = message
    }

    // MARK: - 메시지 편집/삭제 메서드들

    @discardableResult
    func editMessage(_ message: Message, newText: String) -> Task<Void, Never>? {
        guard message.isFromCurrentUser else { return nil }

        message.text = newText
        message.isEdited = true
        message.editedAt = Date()

        return Task {
            do {
                try await messageRepository.updateMessage(message)
                try await chatRoomRepository.refreshPreview(of: chatRoom)
                chatService?.editMessage(message, in: chatRoom)
            } catch {
                vmLogger.error("Failed to edit message: \(error.localizedDescription, privacy: .public)")
            }
        }
    }

    // MARK: - Reactions & bookmarks

    /// Adds the user's reaction, or takes it back if it is already there.
    @discardableResult
    func toggleReaction(_ emoji: String, on message: Message, from userId: String) -> Task<Void, Never> {
        if message.hasReaction(emoji, from: userId) {
            message.removeReaction(emoji, from: userId)
        } else {
            message.addReaction(emoji, from: userId)
        }
        return persist(message, failureLog: "reaction")
    }

    @discardableResult
    func toggleBookmark(_ message: Message) -> Task<Void, Never> {
        message.isBookmarked.toggle()
        return persist(message, failureLog: "bookmark")
    }

    private func persist(_ message: Message, failureLog: StaticString) -> Task<Void, Never> {
        Task {
            do {
                try await messageRepository.updateMessage(message)
            } catch {
                vmLogger.error("Failed to save \(failureLog): \(error.localizedDescription, privacy: .public)")
            }
        }
    }

    // MARK: - Scheduled send

    /// Saves `text` to go out at `date`. Until then it sits in the conversation marked as
    /// scheduled; `ScheduledMessageSender` sends it.
    @discardableResult
    func scheduleMessage(_ text: String, sendAt date: Date) -> Task<Void, Never>? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        let message = Message(text: trimmed, isFromCurrentUser: true, chatRoomId: chatRoom.id.uuidString)
        message.scheduledFor = date
        message.isPendingScheduled = true

        // Shown once saved, like `deliver`, so the initial load cannot overwrite it.
        return Task {
            do {
                try await messageRepository.saveMessage(message)
                messages.append(message)
                messages.sort { $0.timestamp < $1.timestamp }
            } catch {
                vmLogger.error("Failed to save scheduled message: \(error.localizedDescription, privacy: .public)")
                errorMessage = AppLocalization.string("Failed to schedule the message.")
            }
        }
    }

    /// Moves scheduled messages that have just gone out to their place in the conversation, and
    /// has the other side answer them.
    func showSent(_ scheduled: [Message]) {
        let shown = Set(messages.map(\.id))
        messages += scheduled.filter { !shown.contains($0.id) }
        messages.sort { $0.timestamp < $1.timestamp }
        clearReplySuggestions()
        sendAutoResponse()
    }

    /// Disappearing messages whose time is up, including older ones that are only quoted.
    func expiredMessages(at now: Date = Date()) -> [Message] {
        let loaded = Set(messages.map(\.id))
        let quoted = olderAnsweredMessages.values.filter { !loaded.contains($0.id) }
        return (messages + quoted).filter { $0.hasExpired(at: now) }
    }

    /// Drops disappearing messages whose time is up, from the conversation and the store.
    /// Callers that animate the removal may already have taken them out of `messages`.
    @discardableResult
    func deleteExpiredMessages(_ expired: [Message]) -> Task<Void, Never> {
        let expiredIds = Set(expired.map(\.id))
        messages.removeAll { expiredIds.contains($0.id) }
        olderAnsweredMessages = olderAnsweredMessages.filter { !expiredIds.contains($0.key) }
        return Task {
            do {
                try await messageRepository.deleteMessages(expired)
                try await chatRoomRepository.refreshPreview(of: chatRoom)
            } catch {
                vmLogger.error("Failed to delete expired messages: \(error.localizedDescription, privacy: .public)")
            }
        }
    }

    /// Moves the chat list preview off a message that is gone. The deletion itself went through by
    /// then, so a failure here is only logged: undoing it would bring back a deleted message.
    private func refreshPreview() async {
        do {
            try await chatRoomRepository.refreshPreview(of: chatRoom)
        } catch {
            vmLogger.error("Failed to refresh the chat list preview: \(error.localizedDescription, privacy: .public)")
        }
    }

    /// 메시지 삭제
    /// - Parameter message: 삭제할 메시지
    /// - Parameter forEveryone: true면 완전 삭제, false면 본인만 숨김 처리
    @discardableResult
    func deleteMessage(_ message: Message, forEveryone: Bool = false) -> Task<Void, Never> {
        // 본인 메시지는 완전 삭제 가능
        if message.isFromCurrentUser {
            if forEveryone {
                // 완전 삭제 (모든 사용자에게서 삭제)
                return deleteMessageCompletely(message)
            } else {
                // 본인만 숨김 처리
                return hideMessageForCurrentUser(message)
            }
        } else {
            // 상대방 메시지는 본인만 숨김 처리
            return hideMessageForCurrentUser(message)
        }
    }
    
    /// 메시지를 완전히 삭제 (발신자만 가능)
    private func deleteMessageCompletely(_ message: Message) -> Task<Void, Never> {
        let deletedId = message.id
        if let index = messages.firstIndex(where: { $0.id == deletedId }) {
            messages.remove(at: index)
        }

        // Clear reply references in UI immediately so reply previews don't show a ghost
        let orphans = messages.filter { $0.replyToMessageId == deletedId }
        orphans.forEach { $0.replyToMessageId = nil }

        return Task {
            do {
                // Persist cleared reply references before deleting the parent
                for orphan in orphans {
                    try await messageRepository.updateMessage(orphan)
                }
                try await messageRepository.deleteMessage(message)
                await refreshPreview()
                chatService?.deleteMessage(message, in: chatRoom)
            } catch {
                vmLogger.error("Failed to delete message: \(error.localizedDescription, privacy: .public)")
                errorMessage = AppLocalization.string("Failed to delete message.")
                messages.append(message)
                messages.sort { $0.timestamp < $1.timestamp }
            }
        }
    }
    
    /// 메시지를 본인만 숨김 처리 (로컬에서만 삭제)
    private func hideMessageForCurrentUser(_ message: Message) -> Task<Void, Never> {
        if let index = messages.firstIndex(where: { $0.id == message.id }) {
            messages.remove(at: index)
        }

        return Task {
            do {
                // 로컬에서만 삭제 (실제로는 숨김 플래그를 설정하는 것이 더 나을 수 있음)
                try await messageRepository.deleteMessage(message)
                await refreshPreview()

                // 서버에는 숨김 처리 요청 전송 (실제 구현 시)
                // chatService?.hideMessage(message, for: currentUserId, in: chatRoom)
            } catch {
                vmLogger.error("Failed to hide message: \(error.localizedDescription, privacy: .public)")
                errorMessage = AppLocalization.string("Failed to hide message.")
                // Rollback UI
                messages.append(message)
                messages.sort { $0.timestamp < $1.timestamp }
            }
        }
    }
}
