import XCTest
@testable import HermesMobile

final class FileReferenceTests: XCTestCase {
    private let root = "/Users/hermes/projects/app"

    private func parse(_ destination: String, root: String? = nil) -> FileReference? {
        FileReference.parse(destination, workspaceRoot: root ?? self.root)
    }

    func testFileURLWithGitHubStyleFragment() {
        XCTAssertEqual(
            parse("file:///Users/hermes/projects/app/README.md#L8C2"),
            FileReference(path: "README.md", line: 8, column: 2)
        )
        XCTAssertEqual(parse("file:///Users/hermes/projects/app/README.md#l8"), FileReference(path: "README.md", line: 8, column: nil))
    }

    func testSandboxLinkIsItsAbsolutePath() {
        XCTAssertEqual(
            parse("sandbox:/Users/hermes/projects/app/out/report.html"),
            FileReference(path: "out/report.html", line: nil, column: nil)
        )
    }

    func testDotRelativePaths() {
        XCTAssertEqual(parse("./Package.swift"), FileReference(path: "Package.swift", line: nil, column: nil))
        XCTAssertEqual(parse("./Sources/../Tests/AppTests.swift:2"), FileReference(path: "Tests/AppTests.swift", line: 2, column: nil))
    }

    func testTildeExpandsToTheHomeTheWorkspaceSitsIn() {
        XCTAssertEqual(parse("~/projects/app/docs/guide.md"), FileReference(path: "docs/guide.md", line: nil, column: nil))
        XCTAssertEqual(
            parse("~/app/main.py", root: "/home/hermes/app"),
            FileReference(path: "main.py", line: nil, column: nil)
        )
    }

    func testPercentEncodedAndQueryDestinations() {
        XCTAssertEqual(parse("./docs/release%20notes.md?x=1#L3"), FileReference(path: "docs/release notes.md", line: 3, column: nil))
        XCTAssertEqual(parse("<file:///Users/hermes/projects/app/a%20b.txt>"), FileReference(path: "a b.txt", line: nil, column: nil))
    }

    func testWorkspaceRootToleratesTrailingSlashAndWhitespace() {
        XCTAssertEqual(parse("./a.swift", root: " /Users/hermes/projects/app/ "), FileReference(path: "a.swift", line: nil, column: nil))
    }

    func testSurvivesTheURLRoundTripTheTranscriptRendererApplies() throws {
        let cases: [(destination: String, expected: FileReference)] = [
            ("./docs/release notes.md:3", FileReference(path: "docs/release notes.md", line: 3, column: nil)),
            ("~/projects/app/docs/guide.md#L4C2", FileReference(path: "docs/guide.md", line: 4, column: 2)),
            ("/Users/hermes/projects/app/Sources/Main.swift:40:7", FileReference(path: "Sources/Main.swift", line: 40, column: 7)),
            ("file:///Users/hermes/projects/app/a%20b.txt#L9", FileReference(path: "a b.txt", line: 9, column: nil)),
            ("file:///Users/hermes/projects/app/Sources/ChatView.swift:12:3", FileReference(path: "Sources/ChatView.swift", line: 12, column: 3)),
        ]
        for (destination, expected) in cases {
            let url = try XCTUnwrap(URL(string: destination), destination)
            XCTAssertEqual(parse(url.absoluteString), expected, destination)
        }
        XCTAssertEqual(FileReference(path: "Sources/ChatView.swift", line: 12, column: 3).label, "ChatView.swift:12:3")
    }

    func testOneLetterSchemesAreNotDrivesInPOSIXWorkspaces() throws {
        let raw = "x:/foo/bar.png"
        let url = try XCTUnwrap(URL(string: raw))
        for folder in ["/Users/me/app", "/"] {
            XCTAssertNil(FileReference.resolvedLocalFile(raw, workspaceRoot: folder))
            XCTAssertNil(FileReference.localLinkPath(url, workspaceRoot: folder))
        }
        XCTAssertEqual(FileReference.resolvedLocalFile(raw, workspaceRoot: "X:/foo")?.display, "bar.png")
    }

    func testWindowsMediaCannotInheritAnUnspecifiedDrive() {
        let folder = #"C:\Repo\app"#
        let token = #"MEDIA:\Windows\secret.png"#
        XCTAssertEqual(TranscriptMediaParser.segments(in: token, workspaceRoot: folder), [.text(token)])
        for path in [#"\Windows\secret.png"#, "%5CWindows%5Csecret.png"] {
            XCTAssertNil(FileReference.absoluteMediaPath(path, workspaceRoot: folder))
            XCTAssertNil(FileReference.absoluteMediaPath(path, workspaceRoot: folder, resolvesBarePaths: true))
            let markdown = "![x](<\(path)>)"
            XCTAssertEqual(TranscriptMediaParser.segments(in: markdown, workspaceRoot: folder), [.text(markdown)])
        }
    }

    func testLocalNamesUseOnlyHostSeparators() async throws {
        let path = #"/tmp/a\b.png"#
        let name = #"a\b.png"#
        XCTAssertEqual(FileReference(path: path, line: nil, column: nil).name, name)
        XCTAssertEqual(FileReference.resolvedLocalFile(path, workspaceRoot: "/tmp")?.display, name)
        XCTAssertEqual(TranscriptMediaReference(rawReference: path).displayName, name)
        XCTAssertEqual(MessageAttachment.hermesReferences(in: "@file:\"\(path)\"").attachments.first?.name, name)
        let bytes = Data([1])
        XCTAssertEqual(try BotAttachmentUpload.prepare(data: bytes, filename: path).name, name)
        let preview = try await QuickLookTemporaryFile.write(data: bytes, name: path)
        XCTAssertEqual(preview.url.lastPathComponent, name)

        XCTAssertNil(FileReference.resolvedLocalFile(#"docs\."#, workspaceRoot: #"C:\Repo"#))
        let clip = TranscriptMediaReference(rawReference: #"C:\v1.0\clip"#)
        XCTAssertNil(clip.exportFileExtension)
        XCTAssertEqual(TranscriptMediaExportSupport.videoFile(for: clip, named: nil).filename, "clip.mp4")
        XCTAssertNil(BinaryFilePreview(path: #"C:\v1.0\.pdf"#))
    }

    func testDriveLinksStayInsideTheWorkspaceAndKeepTheirLineNumber() {
        let root = #"C:\Repo\내 작업"#
        XCTAssertEqual(parse(#"c:/repo/내 작업\문서\새 파일.txt#L8"#, root: root),
                       FileReference(path: "문서/새 파일.txt", line: 8, column: nil))
        for link in [#"..\비밀.txt"#, #".\문서\..\..\비밀.txt"#, "./%2e%2e%5C비밀.txt",
                     "C:/Repo/내 작업2/비밀.txt", "D:/Repo/내 작업/비밀.txt", #"\\host\share\비밀.txt"#,
                     "file://host/C:/Repo/내%20작업/비밀.txt", "C:비밀.txt", "x://host/비밀.txt"] {
            XCTAssertNil(parse(link, root: root), link)
        }
        XCTAssertNil(parse("/repo/내 작업/비밀.txt", root: "/Repo/내 작업"))
    }

    func testRejectsTraversalOutOfTheWorkspace() {
        XCTAssertNil(parse("../secrets.env"))
        XCTAssertNil(parse("./src/../../other/file.swift"))
        XCTAssertNil(parse("file:///Users/hermes/projects/app/../app2/file.swift"))
        XCTAssertNil(parse("/Users/hermes/projects/app-other/file.swift"))
        XCTAssertNil(parse("~/other/file.swift"))
    }

    func testRejectsTheWorkspaceItselfAndTheFilesystemRoot() {
        XCTAssertNil(parse("/Users/hermes/projects/app"))
        XCTAssertNil(parse("./"))
        XCTAssertNil(parse("/"))
    }

    func testNestedMarkdownLinksCanNameAWorkspaceDocumentWithoutADotPrefix() throws {
        let url = try XCTUnwrap(URL(string: "Maps/Trail notes.md#L5"))
        XCTAssertEqual(parse(url.absoluteString), FileReference(path: "Maps/Trail notes.md", line: 5, column: nil))
        XCTAssertNil(parse("Maps/%2e%2e/%2e%2e/notes.md"))
        XCTAssertNil(parse("example.org/maps/notes.md"))
        XCTAssertNil(parse("//example.org/maps/notes.md"))
    }

    func testWorkspaceMentionsPreserveTheDraftAndCannotInsertAnotherInstruction() throws {
        let mention = try XCTUnwrap(WorkspaceFileMention(path: "Maps/Legend.json"))
        let draft = mention.appending(to: "Compare this")
        XCTAssertEqual(ComposerChipTokenizer.fileReferenceCandidates(in: draft), ["Maps/Legend.json"])
        XCTAssertTrue(draft.hasPrefix("Compare this "))
        XCTAssertNil(WorkspaceFileMention(path: "Maps/notes.md\n@private"))
        XCTAssertNil(WorkspaceFileMention(path: "Maps/../outside.txt"))
        XCTAssertNil(WorkspaceFileMention(path: "diff.patch"))
        XCTAssertNil(WorkspaceFileMention(path: "staged/notes.md"))
        XCTAssertNotNil(WorkspaceFileMention(path: "diffs/notes.md"))
    }

    func testRejectsWebAndAmbiguousRelativeLinks() {
        XCTAssertNil(parse("https://example.com/Users/hermes/projects/app/a.swift"))
        XCTAssertNil(parse("mailto:hermes@example.com"))
        XCTAssertNil(parse("Sources/Main.swift:12"))
        XCTAssertNil(parse("README.md"))
    }

    func testRejectsTildeWhenTheWorkspaceIsNotUnderAHome() {
        XCTAssertNil(parse("~/app/a.swift", root: "/srv/app"))
    }

    func testRejectsWithoutAWorkspaceRoot() {
        XCTAssertNil(parse("./a.swift", root: ""))
        XCTAssertNil(FileReference.parse("./a.swift", workspaceRoot: nil))
        XCTAssertNil(parse("./a.swift", root: "relative/root"))
    }
}
