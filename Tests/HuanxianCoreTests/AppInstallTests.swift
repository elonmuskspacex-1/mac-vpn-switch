import XCTest
@testable import HuanxianCore

final class AppInstallTests: XCTestCase {
    func testOverwriteReplacesTheAppAndLeavesSupportFiles() throws {
        let root = makeTempDir()
        let source = try bundle(root.appendingPathComponent("dist/换线.app"), version: "0.3.0")
        let destination = root.appendingPathComponent("Applications/换线.app")
        _ = try bundle(destination, version: "0.2.0")
        let other = root.appendingPathComponent("Applications/其他.app")
        try FileManager.default.createDirectory(at: other, withIntermediateDirectories: true)
        let support = root.appendingPathComponent("Library/Application Support/换线")
        try FileManager.default.createDirectory(at: support, withIntermediateDirectories: true)
        let config = support.appendingPathComponent("clients.json")
        try "keep".write(to: config, atomically: true, encoding: .utf8)

        let outcome = AppInstall.replace(source: source, destination: destination, supportDirectory: support)
        XCTAssertTrue(outcome.ok, outcome.message)
        XCTAssertEqual(outcome.relaunch?.lastPathComponent, "换线.app")
        let installed = try String(contentsOf: destination.appendingPathComponent("Contents/Info.plist"), encoding: .utf8)
        XCTAssertTrue(installed.contains("0.3.0"))
        XCTAssertEqual(try String(contentsOf: config, encoding: .utf8), "keep")
        XCTAssertTrue(FileManager.default.fileExists(atPath: other.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: root.appendingPathComponent("Applications/换线.app.incoming").path))
    }

    func testSameLocationDoesNotReplaceOrTouchSupport() throws {
        let root = makeTempDir()
        let destination = try bundle(root.appendingPathComponent("Applications/换线.app"), version: "0.2.0")
        let support = root.appendingPathComponent("Library/Application Support/换线")
        try FileManager.default.createDirectory(at: support, withIntermediateDirectories: true)
        let config = support.appendingPathComponent("config.json")
        try "same".write(to: config, atomically: true, encoding: .utf8)
        let outcome = AppInstall.replace(source: destination, destination: destination, supportDirectory: support)
        XCTAssertTrue(outcome.ok)
        XCTAssertNil(outcome.relaunch)
        XCTAssertTrue(outcome.message.contains("已经装在应用程序文件夹"))
        XCTAssertTrue(try String(contentsOf: destination.appendingPathComponent("Contents/Info.plist"), encoding: .utf8).contains("0.2.0"))
        XCTAssertEqual(try String(contentsOf: config, encoding: .utf8), "same")
    }

    func testRefusesToInstallIntoTheSupportDirectory() throws {
        let root = makeTempDir()
        let support = root.appendingPathComponent("Library/Application Support/换线")
        let source = try bundle(root.appendingPathComponent("dist/换线.app"), version: "0.3.0")
        let inside = support.appendingPathComponent("换线.app")
        let outcome = AppInstall.replace(source: source, destination: inside, supportDirectory: support)
        XCTAssertFalse(outcome.ok)
        XCTAssertTrue(outcome.message.contains("支持目录"))
        XCTAssertFalse(FileManager.default.fileExists(atPath: inside.path))
    }

    private func bundle(_ url: URL, version: String) throws -> URL {
        let plist = url.appendingPathComponent("Contents/Info.plist")
        try FileManager.default.createDirectory(at: plist.deletingLastPathComponent(), withIntermediateDirectories: true)
        try "CFBundleShortVersionString \(version)".write(to: plist, atomically: true, encoding: .utf8)
        return url
    }
}
