//
//  ChatViewSupportingViews.swift
//  TalkMVP
//
//  Created by Claude Code
//  Copyright © 2025–2026 David Song. All rights reserved.
//

import SwiftUI
import SwiftData
import Combine
import PhotosUI
import UniformTypeIdentifiers
import LinkPresentation
import CoreLocation
import os

private let supportingViewsLogger = Logger(subsystem: Bundle.main.bundleIdentifier ?? "TalkMVP", category: "ChatView.Supporting")

// MARK: - Document Picker

struct DocumentPicker: UIViewControllerRepresentable {
    let onDocumentPicked: (URL) -> Void

    func makeUIViewController(context: Context) -> UIDocumentPickerViewController {
        let picker = UIDocumentPickerViewController(forOpeningContentTypes: [
            .pdf, .plainText, .image, .audio, .video, .data
        ])
        picker.delegate = context.coordinator
        return picker
    }

    func updateUIViewController(_ uiViewController: UIDocumentPickerViewController, context: Context) {}

    func makeCoordinator() -> Coordinator {
        Coordinator(onDocumentPicked: onDocumentPicked)
    }

    class Coordinator: NSObject, UIDocumentPickerDelegate {
        let onDocumentPicked: (URL) -> Void

        init(onDocumentPicked: @escaping (URL) -> Void) {
            self.onDocumentPicked = onDocumentPicked
        }

        func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
            guard let url = urls.first else { return }
            onDocumentPicked(url)
        }
    }
}

// MARK: - Photo Picker

struct PhotoPickerView: UIViewControllerRepresentable {
    let onComplete: ([PHPickerResult]) -> Void

    func makeUIViewController(context: Context) -> PHPickerViewController {
        var config = PHPickerConfiguration()
        config.filter = .any(of: [.images, .videos])
        config.selectionLimit = 1

        let picker = PHPickerViewController(configuration: config)
        picker.delegate = context.coordinator
        return picker
    }

    func updateUIViewController(_ uiViewController: PHPickerViewController, context: Context) {}

    func makeCoordinator() -> Coordinator {
        Coordinator(self)
    }

    class Coordinator: NSObject, PHPickerViewControllerDelegate {
        let parent: PhotoPickerView

        init(_ parent: PhotoPickerView) {
            self.parent = parent
        }

        func picker(_ picker: PHPickerViewController, didFinishPicking results: [PHPickerResult]) {
            picker.dismiss(animated: true)
            parent.onComplete(results)
        }
    }
}

// MARK: - Reaction Picker View

struct ReactionPickerView: View {
    @Environment(LanguageManager.self) private var languageManager

    let message: Message?
    let onReactionSelected: (String) -> Void

    private let reactions = ["👍", "❤️", "😂", "😮", "😢", "😡", "👏", "🎉"]
    @ScaledMetric(relativeTo: .largeTitle) private var emojiSize: CGFloat = 32

    var body: some View {
        VStack(spacing: 16) {
            Text(languageManager.string("Add Reaction"))
                .font(.headline)
                .foregroundStyle(Color.secondary)

            LazyVGrid(columns: Array(repeating: GridItem(.flexible()), count: 4), spacing: 16) {
                ForEach(reactions, id: \.self) { emoji in
                    Button(action: {
                        onReactionSelected(emoji)
                    }) {
                        Text(emoji)
                            .font(.system(size: emojiSize))
                            .frame(width: emojiSize * 1.9, height: emojiSize * 1.9)
                            .glassEffect(.regular.interactive(), in: .circle)
                    }
                    .buttonStyle(PlainButtonStyle())
                    .accessibilityLabel(languageManager.string("Reaction: \(emoji)"))
                }
            }
        }
        .padding()
        .glassEffect(.regular, in: .rect(cornerRadius: 20))
        .padding()
    }
}

// MARK: - Link Preview View

struct LinkPreviewView: UIViewRepresentable {
    let url: URL

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIView(context: Context) -> LPLinkView {
        let view = LPLinkView(url: url)
        view.setContentHuggingPriority(.defaultHigh, for: .vertical)
        view.setContentHuggingPriority(.defaultHigh, for: .horizontal)
        view.setContentCompressionResistancePriority(.defaultLow, for: .vertical)
        view.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        context.coordinator.fetch(url: url, into: view)
        return view
    }

    func updateUIView(_ uiView: LPLinkView, context: Context) {}

    final class Coordinator {
        private var fetch: Task<Void, Never>?

        deinit { fetch?.cancel() }

        func fetch(url: URL, into view: LPLinkView) {
            fetch = Task {
                guard let metadata = try? await LPMetadataProvider().startFetchingMetadata(for: url) else { return }
                view.metadata = metadata
            }
        }
    }
}

// MARK: - Translated Text View

/// How a received message is translated: into which language, and whether its own language is
/// detected or assumed.
nonisolated struct MessageTranslation: Equatable {
    let autoDetect: Bool
    let target: String
}

/// Where a message's translation stands. The bubble shows exactly this, so it never says a message
/// is translated before it is, or after nothing could translate it.
nonisolated enum TranslationState: Equatable {
    case translating
    case translated(String)
    case failed
}

/// A message's translation, as the lower half of its bubble. A finished translation reads as the
/// message, behind a small translate glyph; only the exceptions, translating and failing, are
/// spelled out, and a failure can be tried again.
struct TranslatedTextView: View {
    @Environment(LanguageManager.self) private var languageManager

    let text: String
    let autoDetect: Bool
    let target: String
    /// Hears how translating ended: with a translation, or failed.
    var onResult: ((TranslationState) -> Void)?

    @State private var state = TranslationState.translating
    @State private var attempt: Task<Void, Never>?

    var body: some View {
        content
            .fixedSize(horizontal: false, vertical: true)
            .onAppear(perform: translate)
            .onChange(of: text) { _, _ in translate() }
            .onDisappear { attempt?.cancel() }
    }

    @ViewBuilder
    private var content: some View {
        switch state {
        case .translating:
            HStack(spacing: 6) {
                ProgressView()
                    .controlSize(.mini)
                Text(languageManager.string("Translating..."))
            }
            .font(.caption)
            .foregroundStyle(Color.secondary)
            .accessibilityElement(children: .combine)
        case .translated(let translation):
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Image(systemName: "translate")
                    .font(.caption)
                    .foregroundStyle(Color.secondary)
                Text(translation)
            }
            .accessibilityElement(children: .ignore)
            // A String, not a literal: the label is already localized and isn't a catalog key.
            .accessibilityLabel(String("\(translatedLabel): \(translation)"))
        case .failed:
            HStack(spacing: 8) {
                Label(unavailableText, systemImage: "exclamationmark.bubble")
                    .foregroundStyle(Color.secondary)
                Button(languageManager.string(LocalizedStringResource("Try Again", comment: "Button in a message bubble that tries translating the message again after it failed.")), action: translate)
                    .foregroundStyle(.appPrimaryText)
                    .fontWeight(.semibold)
                    .minimumHitTarget(visibleSize: 20)
            }
            .font(.caption)
        }
    }

    private var translatedLabel: String {
        languageManager.string(LocalizedStringResource("Translated", comment: "Says a message is shown translated"))
    }

    private var unavailableText: String {
        languageManager.string("Couldn't translate")
    }

    private func translate() {
        attempt?.cancel()
        state = .translating
        attempt = Task {
            let result = await AIService.shared.translate(text, autoDetect: autoDetect, target: target)
            guard !Task.isCancelled else { return }
            state = result.map(TranslationState.translated) ?? .failed
            onResult?(state)
        }
    }
}

// MARK: - Mini Profile Sheet

struct MiniProfileSheet: View {
    @Environment(LanguageManager.self) private var languageManager
    @Environment(\.dismiss) private var dismiss

    let name: String
    /// How the user stands with this person.
    var standing: FriendStanding?
    var onAddFriend: (() throws -> Void)?

    @State private var requestSent = false

    var body: some View {
        NavigationStack {
            VStack(spacing: 16) {
                SenderAvatarView(name: name, size: 80)
                    .padding(.top, 20)
                    .accessibilityHidden(true)
                Text(name)
                    .font(.title2)
                    .fontWeight(.semibold)
                if standing == .requested || requestSent {
                    Text(FriendBannerView.requestSentText(languageManager))
                        .font(.subheadline)
                        .foregroundStyle(Color.secondary)
                } else if standing == .stranger, let onAddFriend {
                    Button(languageManager.string("Add Friend"), systemImage: "person.badge.plus") {
                        do {
                            try onAddFriend()
                            requestSent = true
                        } catch {
                            // Not sent: the button stays, so it can be tried again.
                        }
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(.appPrimaryStrong)
                    .controlSize(.large)
                }
                Spacer()
            }
            .padding()
            .navigationTitle(languageManager.string("Profile"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button(languageManager.string("Close")) { dismiss() }
                }
            }
        }
    }
}

// MARK: - Attachment Preview View

struct AttachmentPreviewView: View {
    @ScaledMetric(relativeTo: .body) private var sendButtonSize: CGFloat = 36
    let attachment: PendingAttachment?
    /// Gets the caption, empty when none was typed.
    let onSend: (String) -> Void
    let onCancel: () -> Void

    @Environment(LanguageManager.self) private var languageManager
    @State private var captionText: String = ""
    @FocusState private var isCaptionFocused: Bool

    var body: some View {
        ZStack {
            // 배경 (검정색)
            Color.black.ignoresSafeArea()

            VStack(spacing: 0) {
                // 상단 네비게이션
                HStack {
                    Button(action: onCancel) {
                        Image(systemName: "xmark")
                            .font(.title2)
                            .foregroundStyle(.white)
                            .frame(width: 44, height: 44)
                    }
                    .accessibilityLabel(languageManager.string("Cancel attachment"))

                    Spacer()
                }
                .padding(.horizontal)
                .padding(.top, 8)

                // 중앙 컨텐츠 (사진/동영상/파일)
                if let attachment = attachment {
                    Spacer()

                    GeometryReader { geometry in
                        attachmentContentView(attachment, geometry: geometry)
                    }

                    Spacer()

                    // 하단 입력 영역
                    bottomInputView
                } else {
                    Spacer()
                    Text(languageManager.string("No Attachment"))
                        .foregroundStyle(.white.opacity(0.7))
                    Spacer()
                }
            }
        }
        .preferredColorScheme(.dark)
    }

    @ViewBuilder
    private func attachmentContentView(_ attachment: PendingAttachment, geometry: GeometryProxy) -> some View {
        switch attachment {
        case .image(let image):
            Image(uiImage: image)
                .resizable()
                .aspectRatio(contentMode: .fit)
                .frame(width: geometry.size.width, height: geometry.size.height)
                .clipped()

        case .video:
            ZStack {
                Color.black.opacity(0.5)

                VStack(spacing: 20) {
                    Image(systemName: "play.circle.fill")
                        .font(.system(size: 80))
                        .foregroundStyle(.white)

                    Text(languageManager.string(LocalizedStringResource("Video", comment: "Names a video message or attachment")))
                        .font(.title2)
                        .foregroundStyle(.white)
                }
            }
            .frame(width: geometry.size.width, height: geometry.size.height)

        case .document(_, let fileName, let fileSize, let ext):
            ZStack {
                Color.black.opacity(0.8)

                VStack(spacing: 24) {
                    Image(systemName: AttachmentHandler.fileIcon(for: ext ?? ""))
                        .font(.system(size: 100))
                        .foregroundStyle(.white)

                    VStack(spacing: 12) {
                        Text(fileName)
                            .font(.title3)
                            .fontWeight(.semibold)
                            .foregroundStyle(.white)
                            .multilineTextAlignment(.center)
                            .lineLimit(2)

                        Text(AttachmentHandler.formatFileSize(fileSize))
                            .font(.subheadline)
                            .foregroundStyle(.white.opacity(0.7))
                    }
                }
                .padding(.horizontal, 40)
            }
            .frame(width: geometry.size.width, height: geometry.size.height)
        }
    }

    private var bottomInputView: some View {
        VStack(spacing: 0) {
            // 구분선
            Divider()
                .background(Color.white.opacity(0.2))

            HStack(alignment: .bottom, spacing: 12) {
                // 텍스트 입력 필드
                ZStack(alignment: .leading) {
                    if captionText.isEmpty {
                        Text(languageManager.string("Add a caption..."))
                            .foregroundStyle(.white.opacity(0.5))
                            .padding(.horizontal, 16)
                            .padding(.vertical, 12)
                    }

                    TextField("", text: $captionText)
                        .focused($isCaptionFocused)
                        .foregroundStyle(.white)
                        .padding(.horizontal, 16)
                        .padding(.vertical, 12)
                        .background(
                            RoundedRectangle(cornerRadius: 20)
                                .fill(Color.white.opacity(0.15))
                        )
                }

                // 보내기 버튼
                Button {
                    onSend(captionText)
                } label: {
                    Image(systemName: "arrow.up.circle.fill")
                        .font(.system(size: sendButtonSize))
                        .foregroundStyle(.appPrimaryText)
                }
                .frame(width: 44, height: 44)
                .accessibilityLabel(languageManager.string("Send attachment"))
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .background(Color.black.opacity(0.9))
        }
    }
}

// MARK: - Summary Paragraph Card

struct SummaryParagraphCard: View {
    let text: String

    private var renderedText: Text {
        // Inline-only parsing keeps line breaks; full Markdown folds a section's bullet lines
        // into one line ("Key Topics: • Weather • Well-being • Weekend plans").
        if let attr = try? AttributedString(markdown: text, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace)) {
            return Text(attr)
        }
        return Text(text)
    }

    var body: some View {
        renderedText
            .font(.body)
            .foregroundStyle(Color.primary)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(14)
            .background(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(Color(UIColor.secondarySystemBackground))
            )
    }
}
