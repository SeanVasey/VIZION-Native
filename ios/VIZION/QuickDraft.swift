import SwiftUI
import UIKit
import UniformTypeIdentifiers

/// A single local scratchpad, independent of the account and the web editor.
@MainActor @Observable
final class QuickDraftStore {
    static let limit = 20_000 // MAX_INPUT_CHARS in src/lib/constants.ts, measured by JS String.length.
    private static let folder = URL.applicationSupportDirectory.appending(path: "QuickDraft", directoryHint: .isDirectory)
    private static let filename = "draft.txt"
    static var hasDraft: Bool {
        let url = folder.appending(path: filename)
        let size = try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize
        return (size ?? 0) > 0
    }

    private let file: URL
    private var saved = ""
    private(set) var readFailed = false
    private(set) var savingFailed = false
    private(set) var inserting = false
    private(set) var guidance: String?
    var text = "" {
        didSet { guidance = nil }
    }
    var dirty: Bool { !text.utf8.elementsEqual(saved.utf8) }
    var pendingClear: Bool { text.isEmpty && !saved.isEmpty }
    var count: Int { text.utf16.count }
    var canInsert: Bool {
        !readFailed && !inserting && count <= Self.limit &&
            !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    init(directory: URL = QuickDraftStore.folder) {
        file = directory.appending(path: Self.filename)
        do {
            saved = try String(contentsOf: file, encoding: .utf8)
            text = saved
        } catch CocoaError.fileReadNoSuchFile {
            // First use, or the last draft was explicitly cleared.
        } catch {
            // Never let an unreadable draft be overwritten with a blank one.
            readFailed = true
        }
    }

    @discardableResult
    func save() -> Bool {
        // A select-all cut, followed by backgrounding, should never erase
        // the last saved copy. Only clear() discards that copy.
        guard !readFailed, !pendingClear else { return false }
        do {
            if dirty {
                var folder = file.deletingLastPathComponent()
                try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                var flags = URLResourceValues()
                flags.isExcludedFromBackup = true
                try folder.setResourceValues(flags)
                // Exclude the directory before writing. An atomic replacement
                // creates a fresh inode, so mark the resulting file too.
                try Data(text.utf8).write(to: file, options: [.atomic, .completeFileProtection])
                var url = file
                try url.setResourceValues(flags)
                saved = text
            }
            savingFailed = false
            return true
        } catch {
            savingFailed = true
            return false
        }
    }

    func restore() {
        text = saved
        savingFailed = false
    }

    func clear() {
        guard !readFailed, !inserting else { return }
        do {
            try FileManager.default.removeItem(at: file)
        } catch CocoaError.fileNoSuchFile {
            // A draft cleared before the first autosave has no file yet.
        } catch {
            guidance = "Couldn’t clear the saved draft. Try again."
            return
        }
        text = ""
        saved = ""
        savingFailed = false
    }

    func insert(using action: @MainActor (String) async -> String?) async -> Bool {
        guard canInsert, save() else { return false }
        inserting = true
        defer { inserting = false }
        guidance = await action(text)
        return guidance == nil
    }
}

struct QuickDraft: View {
    let onInsert: @MainActor (String) async -> String?

    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var scheme
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var draft = QuickDraftStore()
    @State private var confirmingClear = false
    @State private var copied = false
    @FocusState private var focused: Bool

    private let laser = Color(red: 199 / 255, green: 253 / 255, blue: 38 / 255)
    private let ink = Color(red: 14 / 255, green: 16 / 255, blue: 19 / 255)
    private var canvas: Color {
        scheme == .dark ? Color("LaunchBackground") : Color(red: 238 / 255, green: 240 / 255, blue: 244 / 255)
    }

    var body: some View {
        VStack(spacing: 0) {
            header
            if draft.readFailed {
                ContentUnavailableView(
                    "Draft unavailable", systemImage: "lock.doc",
                    description: Text("Unlock your iPhone and reopen Quick Draft. Your saved text is unchanged.")
                )
            } else {
                Group {
                    if typeSize.isAccessibilitySize {
                        ScrollView { editor.padding(16) }
                    } else {
                        editor.padding(16)
                    }
                }
                .disabled(draft.inserting)
            }
        }
        .background(canvas.ignoresSafeArea())
        .interactiveDismissDisabled(draft.dirty || draft.inserting)
        .task(id: draft.text) {
            copied = false
            guard draft.dirty else { return }
            do { try await Task.sleep(for: .milliseconds(250)) } catch { return }
            draft.save()
        }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.willResignActiveNotification)) { _ in
            draft.save()
        }
        .onDisappear { draft.save() }
    }

    private var header: some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text("VIZION").font(.caption.bold()).tracking(1.6)
                Text("QUICK DRAFT").font(.title.bold().width(.condensed))
                    .accessibilityAddTraits(.isHeader)
            }
            Spacer()
            Button("Done") {
                if draft.pendingClear {
                    confirmingClear = true
                } else if draft.readFailed || draft.save() {
                    dismiss()
                }
            }
            .font(.headline)
            .tint(ink)
            .frame(minWidth: 52, minHeight: 44)
            .disabled(draft.inserting)
        }
        .foregroundStyle(ink)
        .padding(.horizontal, 20)
        .padding(.vertical, 14)
        .background(laser, in: UnevenRoundedRectangle(bottomLeadingRadius: 22, bottomTrailingRadius: 22))
    }

    private var editor: some View {
        VStack(alignment: .leading, spacing: 10) {
            Label(storageStatus, systemImage: "lock")
                .font(.footnote)
                .foregroundStyle(.secondary)
            TextEditor(text: $draft.text)
                .focused($focused)
                .frame(minHeight: typeSize.isAccessibilitySize ? 240 : 80)
                .scrollContentBackground(.hidden)
                .scrollDismissesKeyboard(.interactively)
                .padding(10)
                .background(scheme == .dark ? Color(red: 43 / 255, green: 45 / 255, blue: 51 / 255) : .white,
                            in: RoundedRectangle(cornerRadius: 18))
                .overlay(alignment: .topLeading) {
                    if draft.text.isEmpty {
                        Text("Start a prompt…")
                            .foregroundStyle(.secondary)
                            .padding(.leading, 15).padding(.top, 18)
                            .allowsHitTesting(false)
                            .accessibilityHidden(true)
                    }
                }
                .accessibilityLabel("Prompt draft")
                .privacySensitive()
                .onAppear { focused = true }
            tools
            if let message {
                Text(message)
                    .font(.callout)
                    .fixedSize(horizontal: false, vertical: true)
                    .onChange(of: message, initial: true) { _, value in
                        AccessibilityNotification.Announcement(value).post()
                    }
            }
            Button {
                focused = false
                Task {
                    if await draft.insert(using: onInsert) { dismiss() }
                }
            } label: {
                Label(draft.inserting ? "Inserting…" : "Insert into Enhance", systemImage: "arrow.up.right")
                    .font(.headline)
                    .frame(maxWidth: .infinity, minHeight: 52)
                    .foregroundStyle(ink)
                    .background(laser, in: Capsule())
            }
            .disabled(!draft.canInsert)
            .opacity(draft.canInsert || draft.inserting ? 1 : 0.5)
            .accessibilityHint("Keeps this local draft and places a copy in the prompt editor.")
        }
    }

    private var storageStatus: String {
        if draft.pendingClear { return "Restore or clear the saved draft" }
        if draft.savingFailed { return "Unsaved changes" }
        if draft.text.isEmpty { return "Write offline on this iPhone" }
        return draft.dirty ? "Saving on this iPhone…" : "Saved on this iPhone"
    }

    private var message: String? {
        if draft.savingFailed { return "Couldn’t save. Copy your text before leaving, or tap Done to retry." }
        if draft.count > QuickDraftStore.limit { return "Shorten this draft to 20,000 characters to insert it." }
        return draft.guidance
    }

    private var tools: some View {
        HStack(spacing: 14) {
            if draft.pendingClear {
                Button("Restore", systemImage: "arrow.uturn.backward") { draft.restore() }
                    .frame(minHeight: 44)
            } else {
                Button {
                    UIPasteboard.general.setItems(
                        [[UTType.utf8PlainText.identifier: draft.text]], options: [.localOnly: true]
                    )
                    copied = true
                    AccessibilityNotification.Announcement("Copied").post()
                } label: {
                    Label(copied ? "Copied" : "Copy", systemImage: copied ? "checkmark" : "doc.on.doc")
                        .frame(minHeight: 44)
                }
                .disabled(draft.text.isEmpty)
            }
            Button(role: .destructive) { confirmingClear = true } label: {
                Image(systemName: "trash").frame(width: 44, height: 44)
            }
            .accessibilityLabel("Clear draft")
            .disabled(draft.text.isEmpty && !draft.pendingClear)
            .confirmationDialog("Clear this draft from your iPhone?", isPresented: $confirmingClear, titleVisibility: .visible) {
                Button("Clear draft", role: .destructive) { draft.clear() }
                Button("Cancel", role: .cancel) {}
            }
            Spacer(minLength: 0)
            Text("\(draft.count.formatted()) / \(QuickDraftStore.limit.formatted())")
                .font(.footnote.monospacedDigit())
                .foregroundStyle(.secondary)
                .accessibilityLabel("\(draft.count) of \(QuickDraftStore.limit) characters")
        }
        .font(.subheadline.weight(.medium))
        .tint(.primary)
    }
}
