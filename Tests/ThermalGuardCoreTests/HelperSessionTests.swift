import XCTest
@testable import ThermalGuardCore

final class HelperSessionTests: XCTestCase {
    var folder: URL!

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: folder)
    }

    /// A stand-in for `tg-helper serve`. It writes one line to `starts` each time it starts, and each command to
    /// `commands`. It answers "error bad" to `set 9 0` and "ok" to the rest.
    func fakeHelper(extra: String = "") throws -> (path: String, starts: String, commands: String) {
        let starts = folder.appendingPathComponent("starts").path
        let commands = folder.appendingPathComponent("commands").path
        let path = folder.appendingPathComponent("helper").path
        try """
            #!/bin/sh
            echo start >> '\(starts)'
            while read line; do
              echo "$line" >> '\(commands)'
              \(extra)
              if [ "$line" = "set 9 0" ]; then echo "error bad"; else echo ok; fi
            done
            """.write(toFile: path, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: path)
        return (path, starts, commands)
    }

    func lines(_ path: String) -> [String] {
        ((try? String(contentsOfFile: path, encoding: .utf8)) ?? "").split(separator: "\n").map(String.init)
    }

    func testSendsAllCommandsToOneHelper() throws {
        let h = try fakeHelper()
        let session = HelperSession(executable: h.path, arguments: [])
        session.setOn(true)
        XCTAssertEqual(session.send(["set", "0", "4200"]), .done)
        XCTAssertEqual(session.send(["set", "1", "4550"]), .done)
        XCTAssertEqual(session.send(["auto"]), .done)
        XCTAssertEqual(lines(h.starts).count, 1)
        XCTAssertEqual(lines(h.commands), ["set 0 4200", "set 1 4550", "auto"])
        session.setOn(false)
    }

    func testReportsTheErrorOfTheHelper() throws {
        let h = try fakeHelper()
        let session = HelperSession(executable: h.path, arguments: [])
        session.setOn(true)
        XCTAssertEqual(session.send(["set", "9", "0"]), .failed("bad"))
        session.setOn(false)
    }

    func testDoesNothingWhileOff() throws {
        let h = try fakeHelper()
        let session = HelperSession(executable: h.path, arguments: [])
        XCTAssertEqual(session.send(["auto"]), .notSent)
        XCTAssertTrue(lines(h.starts).isEmpty)
    }

    func testStartsAgainAfterTheHelperEnded() throws {
        // The helper ends after its first answer.
        let h = try fakeHelper(extra: #"[ "$line" = "max" ] && { echo ok; exit 0; }"#)
        let session = HelperSession(executable: h.path, arguments: [])
        session.setOn(true)
        XCTAssertEqual(session.send(["max"]), .done)
        // Give the helper time to end.
        Thread.sleep(forTimeInterval: 0.3)
        XCTAssertEqual(session.send(["auto"]), .done)
        XCTAssertEqual(lines(h.starts).count, 2)
        session.setOn(false)
    }

    func testFallsBackWhenTheHelperCannotStart() {
        let session = HelperSession(executable: "/nonexistent/helper", arguments: [])
        session.setOn(true)
        XCTAssertEqual(session.send(["auto"]), .notSent)
    }
}
