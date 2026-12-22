//
//  BlockList.swift
//  TalkMVP
//
//  Who the owner of a chat has blocked
//  Copyright © 2025–2026 David Song. All rights reserved.
//

import Foundation

/// Blocking for the people in a chat. A room that knows the other person's account finds them by
/// it; a sample room and a group know people only by name.
@MainActor
struct BlockList {
    let friendships: FriendshipRepositoryProtocol

    func isBlocked(_ name: String, in room: ChatRoom) -> Bool {
        let records = (try? records(for: name, in: room)) ?? []
        return records.contains { $0.status == .blocked } && !records.contains { $0.status == .accepted }
    }

    /// Blocks the person, who doesn't have to be a friend.
    func block(_ name: String, in room: ChatRoom) throws {
        guard let owner = room.ownerUserId else { throw RepositoryError.updateFailed(NSError(domain: "ChatRoom has no owner", code: 404)) }
        let known = try records(for: name, in: room)
        for record in known { try friendships.setStatus(.blocked, of: record) }
        guard known.isEmpty else { return }
        let stranger = Friendship(
            userId: owner,
            friendId: accountID(in: room) ?? UUID().uuidString,
            friendName: name,
            friendEmail: accountID(in: room) == nil ? "" : room.otherUserEmail ?? "",
            status: .blocked
        )
        stranger.isBlockOnly = true
        try friendships.addFriendships([stranger])
    }

    func unblock(_ name: String, in room: ChatRoom) throws {
        for record in try records(for: name, in: room) where record.status == .blocked {
            try friendships.unblock(record)
        }
    }

    private func records(for name: String, in room: ChatRoom) throws -> [Friendship] {
        guard let owner = room.ownerUserId else { return [] }
        if let accountID = accountID(in: room) {
            return try friendships.friendships(ownedBy: owner, friendId: accountID)
        }
        return try friendships.friendship(ownedBy: owner, named: name).map { [$0] } ?? []
    }

    /// The account of the one person a one-to-one chat is with, when the room knows it.
    private func accountID(in room: ChatRoom) -> String? {
        room.isGroup ? nil : room.otherUserId
    }
}
