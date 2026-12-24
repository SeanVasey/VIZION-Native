import Testing
import UIKit
@testable import VIZION

struct SharingTests {
    @Test func acceptsVIZIONExports() throws {
        for (mime, name) in [
            ("application/json", "vizion-export.json"),
            ("application/json", "vizion-target.json"),
            ("text/plain", "vizion-polish.txt"),
            ("text/markdown", "vizion-clarify.md"),
        ] {
            let file = try TemporaryExport(mime: mime, suggestedFilename: name)
            defer { file.remove() }
            #expect(file.url.lastPathComponent == name)
            #expect(FileManager.default.fileExists(atPath: file.url.deletingLastPathComponent().path))
            #expect(!FileManager.default.fileExists(atPath: file.url.path))
        }
    }

    @Test func rejectsUnrelatedContent() {
        for mime in ["text/html", "image/svg+xml", "application/octet-stream", nil] {
            #expect(throws: TemporaryExport.ExportError.unsupportedType) {
                try TemporaryExport(mime: mime, suggestedFilename: "vizion-polish.md")
            }
        }
    }

    @Test func neverUsesArbitraryNamesOrExtensions() throws {
        for name in ["../vizion-polish.md", "/tmp/path.md", "vizion-clarify.json", "file.md.exe", ""] {
            let file = try TemporaryExport(mime: "text/markdown", suggestedFilename: name)
            defer { file.remove() }
            #expect(file.url.lastPathComponent == "vizion-export.md")
        }
    }

    @Test func cleanupIsIsolatedPerShare() throws {
        let first = try TemporaryExport(mime: "text/plain", suggestedFilename: "vizion-polish.txt")
        let second = try TemporaryExport(mime: "text/plain", suggestedFilename: "vizion-polish.txt")
        defer { second.remove() }
        #expect(first.url != second.url)
        try Data("First".utf8).write(to: first.url)
        try Data("Second".utf8).write(to: second.url)
        first.remove()
        #expect(!FileManager.default.fileExists(atPath: first.url.deletingLastPathComponent().path))
        #expect(try String(contentsOf: second.url, encoding: .utf8) == "Second")
    }

    @MainActor @Test func missingPresenterAndEmptyTextReportFailureOnce() {
        let sharing = autoreleasepool { Sharing(presenter: UIViewController()) }
        var results = [Bool]()
        sharing.share("Prompt") { results.append($0) }
        sharing.share("  \n") { results.append($0) }
        #expect(results == [false, false])
    }
}
