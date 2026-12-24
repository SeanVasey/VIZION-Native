import Foundation
import Testing
@testable import VIZION

@MainActor
struct QuickDraftTests {
    private let directory = URL.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)

    @Test func preservesTextAndProtectionAcrossAtomicReplacements() throws {
        defer { try? FileManager.default.removeItem(at: directory) }
        let draft = QuickDraftStore(directory: directory)
        #expect(!draft.readFailed)
        #expect(!draft.dirty)
        let file = directory.appending(path: "draft.txt")

        for text in ["First draft", "  line 1\n🌙 — & ? / #\n  "] {
            draft.text = text
            #expect(draft.dirty)
            #expect(draft.save())
            #expect(!draft.dirty)
            #expect(QuickDraftStore(directory: directory).text == text)
            let resources = try file.resourceValues(forKeys: [.isExcludedFromBackupKey])
            #expect(resources.isExcludedFromBackup == true)
            #if !targetEnvironment(simulator)
            let attributes = try FileManager.default.attributesOfItem(atPath: file.path)
            #expect(attributes[.protectionKey] as? FileProtectionType == .complete)
            #endif
        }
        let original = draft.text
        draft.text = ""
        #expect(draft.pendingClear)
        #expect(!draft.save())
        #expect(QuickDraftStore(directory: directory).text == original)
        draft.restore()
        #expect(draft.text == original)
        draft.clear()
        #expect(draft.text.isEmpty)
        #expect(!draft.dirty)
        #expect(!FileManager.default.fileExists(atPath: file.path))
    }

    @Test func transfersOnlyNonblankTextWithinTheWebEditorsUTF16Limit() async {
        defer { try? FileManager.default.removeItem(at: directory) }
        let draft = QuickDraftStore(directory: directory)
        let limit = String(repeating: "🌙", count: 10_000)
        for invalid in ["", "  \t\n", limit + "a"] {
            draft.text = invalid
            let accepted = await draft.insert { _ in
                Issue.record("Invalid text reached the web composer")
                return nil
            }
            #expect(!accepted)
        }
        draft.text = limit
        #expect(draft.count == 20_000)
        #expect(draft.canInsert)
    }

    @Test func keepsTheLocalCopyAfterFailureAndSuccess() async {
        defer { try? FileManager.default.removeItem(at: directory) }
        let draft = QuickDraftStore(directory: directory)
        let prompt = "  A prompt\nwith a second line.\n"
        draft.text = prompt
        let failed = await draft.insert { value in
            #expect(value == prompt)
            #expect(!draft.canInsert)
            return "Open Enhance first."
        }
        #expect(!failed)
        #expect(draft.guidance == "Open Enhance first.")
        #expect(draft.text == prompt)
        #expect(QuickDraftStore(directory: directory).text == prompt)
        let succeeded = await draft.insert { value in
            #expect(value == prompt)
            return nil
        }
        #expect(succeeded)
        #expect(draft.guidance == nil)
        #expect(QuickDraftStore(directory: directory).text == prompt)
    }

    @Test func preventsAccidentalOverwriteWhenReadFails() throws {
        defer { try? FileManager.default.removeItem(at: directory) }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let file = directory.appending(path: "draft.txt")
        let invalid = Data([0xFF, 0xFE, 0xFF])
        try invalid.write(to: file)
        let draft = QuickDraftStore(directory: directory)
        #expect(draft.readFailed)
        draft.text = "Do not overwrite"
        #expect(!draft.save())
        draft.clear()
        let retained = try Data(contentsOf: file)
        #expect(retained == invalid)
    }
}
