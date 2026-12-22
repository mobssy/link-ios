//
//  AccountRecords.swift
//  TalkMVP
//
//  Which stored friendships and chats belong to an account
//  Copyright © 2025–2026 David Song. All rights reserved.
//

import Foundation
import SwiftData

/// The records that go when an account does. Several accounts can share a device, so removing
/// one must leave the others' friends and chats alone.
@MainActor
enum AccountRecords {
    /// Deletes the friendships and chats of the accounts with these ids, but not the chats'
    /// messages. Does not save.
    /// - Returns: The ids of the deleted chats, by which their messages are found.
    @discardableResult
    static func delete(of accountIDs: Set<String>, in context: ModelContext) throws -> Set<UUID> {
        for friendship in try context.fetch(FetchDescriptor<Friendship>())
        where accountIDs.contains(friendship.ownerUserId) || accountIDs.contains(friendship.userId) || accountIDs.contains(friendship.friendId) {
            context.delete(friendship)
        }
        let rooms = try context.fetch(FetchDescriptor<ChatRoom>())
            .filter { $0.ownerUserId.map(accountIDs.contains) ?? false }
        let roomIDs = Set(rooms.map(\.id))
        rooms.forEach(context.delete)
        return roomIDs
    }
}
