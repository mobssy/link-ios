//
//  ChatRoom.swift
//  TalkMVP
//
//  Created by David Song on 9/26/25.
//  Copyright © 2025–2026 David Song. All rights reserved.
//

import Foundation
import SwiftData

@Model
class ChatRoom {
    @Attribute(.unique) var id: UUID
    var name: String
    var lastMessage: String
    var timestamp: Date
    var unreadCount: Int
    var profileImage: String
    // Messages point back to their room via `Message.chatRoomId`; deleting a room
    // goes through `ChatRoomRepository.deleteChatRoom`, which deletes them too.

    /// The account this chat belongs to: several can sign in on one device, and each sees only
    /// its own chats. Nil only in a room saved before chats had owners, until the next account
    /// to sign in takes it over (`AuthManager`).
    var ownerUserId: String?

    // MARK: - 상대방 정보 (1:1 채팅용)
    var otherUserId: String?  // 상대방 User ID
    var otherUserEmail: String?  // 상대방 이메일

    // MARK: - 알림 설정
    var notificationsEnabled: Bool = true  // 채팅방 알림 활성화 여부

    /// When the chat was pinned to the top of the list; nil when it isn't pinned.
    var pinnedAt: Date?
    var isPinned: Bool { pinnedAt != nil }

    /// The order of the chat list: pinned chats first, in the order they were pinned, so they
    /// keep their places as messages arrive; then every other chat, most recent first.
    static func listOrder(_ rooms: [ChatRoom]) -> [ChatRoom] {
        let pinned = rooms.filter(\.isPinned).sorted { ($0.pinnedAt ?? .distantPast) < ($1.pinnedAt ?? .distantPast) }
        let others = rooms.filter { !$0.isPinned }.sorted { $0.timestamp > $1.timestamp }
        return pinned + others
    }

    // MARK: - 사라지는 메시지 설정
    var disappearingDuration: Int = 0  // 0=off, 60=1분, 3600=1시간, 86400=1일

    // MARK: - 배경/테마 커스터마이징
    var backgroundImageData: Data?  // 채팅방 배경 이미지
    var backgroundColor: String?  // 배경색 (hex 코드)
    var backgroundType: String = "default"  // "default", "color", "image", "gradient"
    var gradientStartColor: String?  // 그라디언트 시작 색
    var gradientEndColor: String?  // 그라디언트 끝 색

    // MARK: - 조직방 확장 속성들
    var isOrganizationRoom: Bool = false

    // 브랜드 커스텀
    var orgName: String?
    var orgLogoData: Data?
    var brandColorHex: String?

    // 역할 관리: userId -> role(rawValue)
    var roles: [String: String] = [:]
    // 공지 고정
    var pinnedAnnouncementId: UUID?

    // 타임락(근무 시간) 설정 - 간단 버전 (별도 구조체 없이 저장)
    var workingDays: [Int] = []

    // 근무 시간 외 허용 역할 (긴급 메시지)
    var emergencyAllowedRoles: [String] = []

    // 근무 시간 설정
    var workStartHour: Int
    var workStartMinute: Int
    var workEndHour: Int
    var workEndMinute: Int
    var timeZoneIdentifier: String

    /// The other people in a group chat, by name. Empty in a one-to-one chat, where the other
    /// person goes by the room's name.
    var memberNames: [String] = []

    /// Whether this chat translates messages, when it was turned on or off for this chat alone;
    /// nil follows the app's Translation setting.
    var translatesMessages: Bool? = nil

    /// The SF Symbols a room shows: one person, or a group.
    static let personSymbol = "person.circle.fill"
    static let groupSymbol = "person.2.circle.fill"

    init(name: String, profileImage: String = ChatRoom.personSymbol, ownerUserId: String? = nil) {
          self.id = UUID()
          self.ownerUserId = ownerUserId
          self.name = name
          self.lastMessage = ""
          self.timestamp = Date()
          self.unreadCount = 0
          self.profileImage = profileImage

          // 조직방 확장 기본값 설정
          self.disappearingDuration = 0
          self.isOrganizationRoom = false
          self.roles = [:]
          self.workingDays = [2, 3, 4, 5, 6]
          self.workStartHour = 9
          self.workStartMinute = 0
          self.workEndHour = 18
          self.workEndMinute = 0
          self.timeZoneIdentifier = TimeZone.current.identifier
          self.emergencyAllowedRoles = ["admin", "oncall"]  // 직접 문자열 사용
      }
}

extension ChatRoom {
    /// Who a message from the other side comes from: one of the members in a group chat, the
    /// room's name in a one-to-one chat. Nil when everyone who could write is blocked.
    func otherSideSender(
        excluding isBlocked: (String) -> Bool = { _ in false },
        pickingFrom pick: ([String]) -> String? = { $0.randomElement() }
    ) -> String? {
        guard !memberNames.isEmpty else { return isBlocked(name) ? nil : name }
        return pick(memberNames.filter { !isBlocked($0) })
    }

    /// A chat with more than one other person, including a group nobody has joined yet: it has
    /// no one person to add as a friend.
    var isGroup: Bool {
        !memberNames.isEmpty || profileImage == Self.groupSymbol || isOrganizationRoom
    }
}
