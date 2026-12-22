//
//  DelayedReplySuggester.swift
//  TalkMVP
//  Copyright © 2025–2026 David Song. All rights reserved.
//

#if DEBUG
import Foundation

/// Holds suggestions back for a moment, so a UI test can do something before they arrive
/// instead of racing the on-device model.
nonisolated struct DelayedReplySuggester: ReplySuggesting {
    /// Launch argument UI tests pass, followed by the delay in seconds.
    static let delayKey = "UITestingReplySuggestionDelay"

    let base: ReplySuggesting
    let delay: Duration

    func suggestions(for conversation: [SummaryMessage]) async -> [String] {
        do {
            try await Task.sleep(for: delay)
        } catch {
            return []
        }
        return await base.suggestions(for: conversation)
    }

    /// The suggester with the delay the launch arguments ask for, or unchanged without one.
    static func wrapping(_ base: ReplySuggesting, defaults: UserDefaults = .standard) -> ReplySuggesting {
        let seconds = defaults.double(forKey: delayKey)
        return seconds > 0 ? DelayedReplySuggester(base: base, delay: .seconds(seconds)) : base
    }
}
#endif
