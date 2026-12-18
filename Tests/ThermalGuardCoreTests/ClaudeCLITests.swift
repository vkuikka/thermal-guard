import XCTest
@testable import ThermalGuardCore

final class ClaudeCLITests: XCTestCase {
    var folder: URL!

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: folder)
    }

    /// Writes a script that stands in for `claude`.
    func fakeClaude(_ body: String) throws -> String {
        let path = folder.appendingPathComponent("claude").path
        try "#!/bin/sh\n\(body)\n".write(toFile: path, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: path)
        return path
    }

    func testParsesLoginStatus() {
        XCTAssertTrue(ClaudeCLI.parseLoggedIn(#"{"loggedIn": true, "authMethod": "claude.ai"}"#))
        XCTAssertFalse(ClaudeCLI.parseLoggedIn(#"{"loggedIn": false}"#))
        XCTAssertFalse(ClaudeCLI.parseLoggedIn("Not logged in"))
    }

    func testFindsClaudeInHomeFolder() throws {
        let bin = folder.appendingPathComponent(".local/bin")
        try FileManager.default.createDirectory(at: bin, withIntermediateDirectories: true)
        _ = try fakeClaude("")
        try FileManager.default.moveItem(atPath: folder.appendingPathComponent("claude").path, toPath: bin.appendingPathComponent("claude").path)
        XCTAssertEqual(ClaudeCLI.find(home: folder.path), bin.appendingPathComponent("claude").path)
    }

    func testIsLoggedInRunsAuthStatus() throws {
        let claude = try fakeClaude(#"[ "$1 $2" = "auth status" ] && echo '{"loggedIn": true}'"#)
        XCTAssertTrue(ClaudeCLI.isLoggedIn(claude: claude))
    }

    func testParseReadsEachLabel() {
        let text = "PURPOSE: Syncs contacts.\nOWNER: macOS\nDISABLING: Cannot be stopped; Contacts needs it.\nFIX: Quit Contacts.\nFIX: Restart the Mac."
        XCTAssertEqual(ClaudeCLI.parse(text), .init(purpose: "Syncs contacts.", owner: "macOS",
                                                    disabling: "Cannot be stopped; Contacts needs it.",
                                                    fixes: ["Quit Contacts.", "Restart the Mac."]))
    }

    func testParseKeepsTextWithoutTheFormat() {
        XCTAssertEqual(ClaudeCLI.parse("It is a daemon.\n"), .init(purpose: "It is a daemon."))
        XCTAssertEqual(ClaudeCLI.parse("**PURPOSE:** Syncs.").purpose, "Syncs.")
    }

    func testExplainSendsTheNameAndPathWithoutMCPServers() throws {
        // The script writes its arguments to a file and answers in the format of the prompt.
        let log = folder.appendingPathComponent("args").path
        let claude = try fakeClaude("""
            printf '%s\\n' "$@" > '\(log)'
            echo 'PURPOSE: Syncs contacts.'
            echo 'FIX: Quit Contacts.'
            """)
        let answer = try ClaudeCLI.explain(name: "contactsd", path: "/usr/libexec/contactsd", claude: claude).get()
        XCTAssertEqual(answer, .init(purpose: "Syncs contacts.", fixes: ["Quit Contacts."]))
        let args = try String(contentsOfFile: log, encoding: .utf8)
        XCTAssertTrue(args.contains("\"contactsd\" (/usr/libexec/contactsd)"))
        for a in ["--strict-mcp-config", "haiku", "--effort\nlow"] { XCTAssertTrue(args.contains(a), a) }
    }

    func testExplainReportsAnError() throws {
        let claude = try fakeClaude("echo 'Invalid API key' >&2; exit 1")
        XCTAssertEqual(ClaudeCLI.explain(name: "x", path: nil, claude: claude), .failure(.init(message: "Invalid API key")))
    }

    func testExplainStopsAfterTimeout() throws {
        let claude = try fakeClaude("exec sleep 5")
        XCTAssertEqual(ClaudeCLI.explain(name: "x", path: nil, claude: claude, timeout: 0.5),
                       .failure(.init(message: "Claude did not answer in 1 s.")))
    }
}
