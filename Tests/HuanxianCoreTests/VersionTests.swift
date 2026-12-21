import Foundation
import XCTest
@testable import HuanxianCore

final class VersionTests: XCTestCase {
    func testVersionConstantsAndStatusAgree() throws {
        XCTAssertEqual(AppVersion.short, "0.3.0")
        XCTAssertEqual(AppVersion.build, "3")
        XCTAssertEqual(AppVersion.display, "v0.3.0 (3)")

        let (engine, _, _, _, _) = makeEngine()
        let snap = engine.snapshot()
        XCTAssertEqual(snap.version, AppVersion.short)
        XCTAssertEqual(snap.build, AppVersion.build)

        let token = engine.apiToken()
        let status = APIRouter.response(
            to: HTTPRequest(method: "GET", path: "/v1/status", headers: ["authorization": "Bearer \(token)"], body: Data()),
            engine: engine,
            token: token
        )
        XCTAssertEqual(status.status, 200)
        let body = try JSONCoders.decoder().decode(AppSnapshot.self, from: status.body)
        XCTAssertEqual(body.version, "0.3.0")
        XCTAssertEqual(body.build, "3")
        let json = try XCTUnwrap(JSONSerialization.jsonObject(with: status.body) as? [String: Any])
        XCTAssertEqual(json["version"] as? String, AppVersion.short)
        XCTAssertEqual(json["build"] as? String, AppVersion.build)
    }

    func testPackagingReadsTheSameVersion() throws {
        let root = repoRoot()
        let plist = try String(contentsOf: root.appendingPathComponent("Info.plist"), encoding: .utf8)
        XCTAssertEqual(plistValue(plist, key: "CFBundleShortVersionString"), AppVersion.short)
        XCTAssertEqual(plistValue(plist, key: "CFBundleVersion"), AppVersion.build)

        let makefile = try String(contentsOf: root.appendingPathComponent("Makefile"), encoding: .utf8)
        XCTAssertTrue(makefile.contains("scripts/stamp-version.py"))
        let script = try String(contentsOf: root.appendingPathComponent("scripts/stamp-version.py"), encoding: .utf8)
        XCTAssertTrue(script.contains("AppVersion.swift"))

        let stamped = FileManager.default.temporaryDirectory.appendingPathComponent("huanxian-version-\(UUID().uuidString).plist")
        try plist.replacingOccurrences(of: AppVersion.short, with: "0.0.0")
            .replacingOccurrences(of: "<string>\(AppVersion.build)</string>", with: "<string>0</string>")
            .write(to: stamped, atomically: true, encoding: .utf8)
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/python3")
        process.arguments = [root.appendingPathComponent("scripts/stamp-version.py").path, stamped.path]
        try process.run()
        process.waitUntilExit()
        XCTAssertEqual(process.terminationStatus, 0)
        let written = try String(contentsOf: stamped, encoding: .utf8)
        XCTAssertEqual(plistValue(written, key: "CFBundleShortVersionString"), AppVersion.short)
        XCTAssertEqual(plistValue(written, key: "CFBundleVersion"), AppVersion.build)
        try? FileManager.default.removeItem(at: stamped)
    }

    private func repoRoot() -> URL {
        URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
    }

    private func plistValue(_ text: String, key: String) -> String? {
        let pattern = "<key>\(key)</key>\\s*<string>([^<]*)</string>"
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return nil }
        let range = NSRange(text.startIndex..<text.endIndex, in: text)
        guard let match = regex.firstMatch(in: text, range: range), let value = Range(match.range(at: 1), in: text) else { return nil }
        return String(text[value])
    }
}
