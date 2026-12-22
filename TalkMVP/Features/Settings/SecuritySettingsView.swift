//
//  Copyright © 2025–2026 David Song. All rights reserved.
//

import SwiftUI

struct SecuritySettingsView: View {
    @Environment(LanguageManager.self) private var languageManager
    @Environment(AppLockManager.self) private var appLock
    @Environment(\.scenePhase) private var scenePhase
    @AppStorage(AppLockManager.enabledKey) private var appLockEnabled = false
    @State private var isAvailable = true

    var body: some View {
        Form {
            Section {
                Toggle(isOn: Binding(get: { appLockEnabled }, set: appLock.setEnabled)) {
                    Label {
                        Text(languageManager.string("App Lock"))
                    } icon: {
                        Image(systemName: "lock.fill")
                            .foregroundStyle(.purple)
                    }
                }
                .accessibilityHint(languageManager.string("Require Face ID/Touch ID to unlock the app"))
                // One left on can still be turned off.
                .disabled(!isAvailable && !appLockEnabled)
            } footer: {
                if !isAvailable {
                    Text(languageManager.string("To use App Lock, first set a passcode for this device in the Settings app."))
                }
            }
        }
        // Again on coming back from the Settings app, where the passcode is set.
        .onChange(of: scenePhase, initial: true) { isAvailable = appLock.isAvailable }
        // The same name as the Settings row that opens it.
        .navigationTitle(languageManager.string("App Lock"))
        .navigationBarTitleDisplayMode(.inline)
    }
}
