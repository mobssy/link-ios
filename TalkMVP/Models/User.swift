//
//  User.swift
//  TalkMVP
//
//  Created by David Song on 9/26/25.
//  Copyright © 2025–2026 David Song. All rights reserved.
//

import Foundation
import SwiftData

@Model
class User {
    @Attribute(.unique) var id: UUID
    var username: String
    var displayName: String
    var email: String
    var profileImageData: Data?
    var statusMessage: String
    var isCurrentUser: Bool
    var createdAt: Date
    var lastActiveAt: Date
    /// For an account made by signing in with Apple or Google: the provider ("apple", "google")
    /// and its full, stable user ID. Nil for username-and-password accounts.
    var ssoProvider: String?
    var ssoSubject: String?

    // 친구 관계
    @Relationship(deleteRule: .cascade) var friendships: [Friendship] = []

    init(username: String, displayName: String, email: String, statusMessage: String = "", isCurrentUser: Bool = false) {
        self.id = UUID()
        self.username = username
        self.displayName = displayName
        self.email = email
        self.profileImageData = nil
        self.statusMessage = statusMessage
        self.isCurrentUser = isCurrentUser
        self.createdAt = Date()
        self.lastActiveAt = Date()
    }
}

// 친구 관계 모델
@Model
class Friendship {
    @Attribute(.unique) var id: UUID
    var userId: String // User ID
    var friendId: String // Friend User ID
    var friendName: String
    var friendEmail: String
    var status: FriendshipStatus
    var createdAt: Date
    var ownerUserId: String
    var isFavorite: Bool = false // 즐겨찾기 여부
    var notificationsEnabled: Bool = true // 알림 활성화 여부
    /// Whether the record exists only because the user blocked someone who wasn't a friend, so
    /// unblocking doesn't make them one.
    var isBlockOnly: Bool = false

    init(userId: String, friendId: String, friendName: String, friendEmail: String, status: FriendshipStatus = .pending) {
        self.id = UUID()
        self.userId = userId
        self.friendId = friendId
        self.friendName = friendName
        self.friendEmail = friendEmail
        self.status = status
        self.createdAt = Date()
        self.ownerUserId = userId
        self.isFavorite = false
        self.notificationsEnabled = true
    }

    /// The id of the person on the other side. A request the user sent (or a test-mode
    /// friend) has them in `friendId`; a request the user received has the user there and
    /// the sender in `userId`.
    func otherUserId(currentUserId: String) -> String {
        friendId == currentUserId ? userId : friendId
    }

    /// A request its owner sent, still waiting for the other person.
    var isSentRequest: Bool { status == .pending && userId == ownerUserId }

    /// A request its owner received and hasn't answered.
    var isReceivedRequest: Bool { status == .pending && friendId == ownerUserId }
}

enum FriendshipStatus: String, Codable, CaseIterable {
    case pending = "pending"
    case accepted = "accepted"
    case hidden = "hidden"
    case blocked = "blocked"
    /// No relation: someone who wasn't a friend, blocked and then unblocked.
    case stranger = "stranger"
}

/// How the signed-in user stands with someone, as the chat screens show it: hidden and blocked
/// people, like strangers, get the offer to add them.
enum FriendStanding: Equatable {
    case stranger, requested, friend

    init(_ status: FriendshipStatus?) {
        switch status {
        case .accepted: self = .friend
        case .pending: self = .requested
        case .blocked, .hidden, .stranger, nil: self = .stranger
        }
    }
}
