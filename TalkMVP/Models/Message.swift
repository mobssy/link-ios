//
//  Message.swift
//  TalkMVP
//
//  Created by David Song on 9/26/25.
//  Copyright © 2025–2026 David Song. All rights reserved.
//

import Foundation
import SwiftData

enum MessageType: String, Codable {
    case text
    case image
    case video
    case file
    case audio
    case deleted // 사라지는 메시지로 삭제된 메시지
    case location
}

@Model
class Message {
    @Attribute(.unique) var id: UUID
    var text: String
    var isFromCurrentUser: Bool
    var timestamp: Date
    var sender: String
    var chatRoomId: String
    var messageType: MessageType
    var imageData: Data? // 이미지 데이터
    /// What the photo shows, in a sentence written on device after sending (iOS 27 and later).
    var imageDescription: String?
    var fileName: String? // 파일명
    var fileExtension: String? // 파일 확장자
    var fileSize: Int? // 파일 크기 (바이트)

    // 새로운 필드들
    var reactions: [String: [String]] = [:] // [이모지: [사용자ID]]
    var replyToMessageId: UUID? // 답장하는 메시지의 ID
    var isEdited: Bool = false // 편집 여부
    var editedAt: Date? // 편집 시간

    // 사라지는 메시지 관련 필드들
    var isDisappearing: Bool = false // 사라지는 메시지 여부
    var disappearAfterSeconds: Int = 0 // 몇 초 후 사라질지
    var attachmentURL: String? // 첨부 파일 URL (삭제용)

    // 북마크
    var isBookmarked: Bool = false

    // 예약 발송
    var scheduledFor: Date? = nil
    var isPendingScheduled: Bool = false

    // 읽음 확인 및 첨부 파일 관련 필드
    var isRead: Bool = false // 읽음 확인
    var videoData: Data? // 동영상 데이터 (작은 동영상용)
    var videoURL: String? // 동영상 로컬 파일 경로 (큰 동영상용)
    var fileURL: String? // 파일 로컬 경로

    // 음성 메시지
    var audioData: Data?
    var audioDuration: Double = 0
    /// What was said, written down on device after sending; nil until then, or if it couldn't be.
    var transcript: String?

    // 위치 공유
    var locationLatitude: Double? = nil
    var locationLongitude: Double? = nil

    init(text: String, isFromCurrentUser: Bool, sender: String = "나", chatRoomId: String = "default", messageType: MessageType = .text, replyToMessageId: UUID? = nil) {
        self.id = UUID()
        self.text = text
        self.isFromCurrentUser = isFromCurrentUser
        self.timestamp = Date()
        self.sender = sender
        self.chatRoomId = chatRoomId
        self.messageType = messageType
        self.imageData = nil
        self.fileName = nil
        self.fileExtension = nil
        self.fileSize = nil
        self.reactions = [:]
        self.replyToMessageId = replyToMessageId
        self.isEdited = false
        self.editedAt = nil
    }

    // 이미지 메시지용 초기화
    init(imageData: Data, isFromCurrentUser: Bool, sender: String = "나", chatRoomId: String = "default") {
        self.id = UUID()
        self.text = "📷"
        self.isFromCurrentUser = isFromCurrentUser
        self.timestamp = Date()
        self.sender = sender
        self.chatRoomId = chatRoomId
        self.messageType = .image
        self.imageData = imageData
        self.fileName = nil
        self.fileExtension = nil
        self.fileSize = nil
        self.reactions = [:]
        self.replyToMessageId = nil
        self.isEdited = false
        self.editedAt = nil
    }

    // 파일 메시지용 초기화
    init(fileName: String, fileExtension: String, fileSize: Int, isFromCurrentUser: Bool, sender: String = "나", chatRoomId: String = "default") {
        self.id = UUID()
        self.text = "\(fileName).\(fileExtension)"
        self.isFromCurrentUser = isFromCurrentUser
        self.timestamp = Date()
        self.sender = sender
        self.chatRoomId = chatRoomId
        self.messageType = .file
        self.imageData = nil
        self.fileName = fileName
        self.fileExtension = fileExtension
        self.fileSize = fileSize
        self.reactions = [:]
        self.replyToMessageId = nil
        self.isEdited = false
        self.editedAt = nil
    }

    // 음성 메시지용 초기화
    init(audioData: Data, duration: Double, isFromCurrentUser: Bool, sender: String = "나", chatRoomId: String = "default") {
        self.id = UUID()
        self.text = "🎤"
        self.isFromCurrentUser = isFromCurrentUser
        self.timestamp = Date()
        self.sender = sender
        self.chatRoomId = chatRoomId
        self.messageType = .audio
        self.audioData = audioData
        self.audioDuration = duration
        self.imageData = nil
        self.fileName = nil
        self.fileExtension = nil
        self.fileSize = nil
        self.reactions = [:]
        self.replyToMessageId = nil
        self.isEdited = false
        self.editedAt = nil
    }

    // 위치 메시지용 초기화
    init(latitude: Double, longitude: Double, isFromCurrentUser: Bool, sender: String = "나", chatRoomId: String = "default") {
        self.id = UUID()
        self.text = "📍"
        self.isFromCurrentUser = isFromCurrentUser
        self.timestamp = Date()
        self.sender = sender
        self.chatRoomId = chatRoomId
        self.messageType = .location
        self.locationLatitude = latitude
        self.locationLongitude = longitude
        self.imageData = nil
        self.fileName = nil
        self.fileExtension = nil
        self.fileSize = nil
        self.reactions = [:]
        self.replyToMessageId = nil
        self.isEdited = false
        self.editedAt = nil
    }

    /// Applies the chat's options to a message going out in it. Currently that's the
    /// disappearing-message timer, which covers every message type sent while it is on.
    func applyOptions(of room: ChatRoom) {
        guard room.disappearingDuration > 0 else { return }
        isDisappearing = true
        disappearAfterSeconds = room.disappearingDuration
    }

    /// Whether this is a disappearing message whose time is up. It is deleted soon after, and
    /// until then nothing should show it.
    func hasExpired(at now: Date = Date()) -> Bool {
        guard isDisappearing, disappearAfterSeconds > 0 else { return false }
        return now >= timestamp.addingTimeInterval(TimeInterval(disappearAfterSeconds))
    }

    /// What the chat list shows when this is the newest message: the text, or for anything else
    /// what kind of message it is, in the app's language.
    var previewText: String {
        switch messageType {
        case .image: AppLocalization.string("Photo sent")
        case .audio: AppLocalization.string("Voice message")
        case .file: AppLocalization.string("Sent a file")
        case .video: AppLocalization.string("Sent a video")
        case .location: AppLocalization.string(LocalizedStringResource(
            "preview.locationShared", defaultValue: "Location shared",
            comment: "Chat list preview after the user shares their location"
        ))
        case .text, .deleted: text
        }
    }

    // 반응 관련 메서드들
    func addReaction(_ emoji: String, from userId: String) {
        var users = reactions[emoji] ?? []
        guard !users.contains(userId) else { return }
        users.append(userId)
        reactions[emoji] = users
    }

    func removeReaction(_ emoji: String, from userId: String) {
        reactions[emoji]?.removeAll { $0 == userId }
        if reactions[emoji]?.isEmpty == true {
            reactions[emoji] = nil
        }
    }

    func hasReaction(_ emoji: String, from userId: String) -> Bool {
        return reactions[emoji]?.contains(userId) == true
    }
}
