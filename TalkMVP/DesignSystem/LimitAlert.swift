//
//  LimitAlert.swift
//  TalkMVP
//  Copyright © 2025–2026 David Song. All rights reserved.
//

import SwiftUI

extension View {
    /// The note shown when something with a limit (pinned chats, favorite friends) is refused:
    /// a title saying the limit, one line on what to do, and OK.
    func limitAlert(_ title: LocalizedStringResource, message: LocalizedStringResource, isPresented: Binding<Bool>) -> some View {
        modifier(LimitAlert(title: title, message: message, isPresented: isPresented))
    }
}

private struct LimitAlert: ViewModifier {
    @Environment(LanguageManager.self) private var languageManager
    let title: LocalizedStringResource
    let message: LocalizedStringResource
    @Binding var isPresented: Bool

    func body(content: Content) -> some View {
        content.alert(languageManager.string(title), isPresented: $isPresented) {
            Button(languageManager.string("OK"), role: .cancel) {}
        } message: {
            Text(languageManager.string(message))
        }
    }
}
