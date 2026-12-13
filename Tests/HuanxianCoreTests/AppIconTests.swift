import XCTest

final class AppIconTests: XCTestCase {
    func testBundlePointsAtTheArtworkIcon() throws {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let plist = try String(contentsOf: root.appendingPathComponent("Info.plist"), encoding: .utf8)
        XCTAssertTrue(plist.contains("<key>CFBundleIconFile</key>"))
        XCTAssertTrue(plist.contains("<string>AppIcon</string>"))
        let makefile = try String(contentsOf: root.appendingPathComponent("Makefile"), encoding: .utf8)
        XCTAssertTrue(makefile.contains("Contents/Resources"))
        XCTAssertTrue(makefile.contains("Resources/AppIcon.icns"))
        let data = try Data(contentsOf: root.appendingPathComponent("Resources/AppIcon.icns"))
        XCTAssertEqual(String(data: data.prefix(4), encoding: .ascii), "icns")
        let bytes = [UInt8](data)
        var types: [String] = []
        var index = 8
        while index + 8 <= bytes.count {
            let type = String(bytes: bytes[index..<index+4], encoding: .ascii) ?? ""
            let length = Int(bytes[index+4]) << 24 | Int(bytes[index+5]) << 16 | Int(bytes[index+6]) << 8 | Int(bytes[index+7])
            XCTAssertGreaterThan(length, 8)
            let start = index + 8
            let end = index + length
            XCTAssertLessThanOrEqual(end, bytes.count)
            XCTAssertEqual(Array(bytes[start..<start+4]), [0x89, 0x50, 0x4E, 0x47])
            types.append(type)
            index = end
        }
        XCTAssertEqual(index, bytes.count)
        for required in ["icp4", "icp5", "icp6", "ic07", "ic08", "ic09", "ic10", "ic11", "ic12", "ic13", "ic14"] {
            XCTAssertTrue(types.contains(required), required)
        }
    }
}
