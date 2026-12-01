import Foundation

public enum AppInstall {
    public static let bundleName = "换线.app"

    public struct Outcome: Equatable {
        public var ok: Bool
        public var message: String
        /// Set when a different bundle was copied into place and the caller should open it.
        public var relaunch: URL?

        public init(ok: Bool, message: String, relaunch: URL? = nil) {
            self.ok = ok
            self.message = message
            self.relaunch = relaunch
        }
    }

    public static func destination(home: String) -> URL {
        URL(fileURLWithPath: home, isDirectory: true)
            .appendingPathComponent("Applications", isDirectory: true)
            .appendingPathComponent(bundleName, isDirectory: true)
    }

    /// Replace `~/Applications/换线.app` with another 换线.app. User support files are not touched.
    public static func replace(source: URL, destination: URL, supportDirectory: URL, fileManager: FileManager = .default) -> Outcome {
        let sourceURL = source.standardizedFileURL
        let destinationURL = destination.standardizedFileURL
        let supportURL = supportDirectory.standardizedFileURL
        guard sourceURL.lastPathComponent == bundleName, destinationURL.lastPathComponent == bundleName else {
            return Outcome(ok: false, message: "只能覆盖安装换线.app。")
        }
        guard !isInside(destinationURL, supportURL), !isInside(sourceURL, supportURL) else {
            return Outcome(ok: false, message: "不能把 App 装进支持目录。配置没有改。")
        }
        let marker = sourceURL.appendingPathComponent("Contents/Info.plist")
        guard fileManager.fileExists(atPath: marker.path) else {
            return Outcome(ok: false, message: "这不是换线.app，没有安装。")
        }
        if sourceURL.path == destinationURL.path {
            return Outcome(ok: true, message: "已经装在应用程序文件夹。支持目录里的配置没有动。")
        }
        let parent = destinationURL.deletingLastPathComponent()
        do {
            try fileManager.createDirectory(at: parent, withIntermediateDirectories: true)
            let incoming = parent.appendingPathComponent("换线.app.incoming", isDirectory: true)
            if fileManager.fileExists(atPath: incoming.path) {
                try fileManager.removeItem(at: incoming)
            }
            try fileManager.copyItem(at: sourceURL, to: incoming)
            if fileManager.fileExists(atPath: destinationURL.path) {
                let aside = parent.appendingPathComponent("换线.app.replaced", isDirectory: true)
                if fileManager.fileExists(atPath: aside.path) {
                    try fileManager.removeItem(at: aside)
                }
                try fileManager.moveItem(at: destinationURL, to: aside)
                do {
                    try fileManager.moveItem(at: incoming, to: destinationURL)
                } catch {
                    try? fileManager.moveItem(at: aside, to: destinationURL)
                    throw error
                }
                try? fileManager.removeItem(at: aside)
            } else {
                try fileManager.moveItem(at: incoming, to: destinationURL)
            }
        } catch {
            return Outcome(ok: false, message: "覆盖安装失败。原来的 App 还在，配置没有改。")
        }
        let installedMarker = destinationURL.appendingPathComponent("Contents/Info.plist")
        guard fileManager.fileExists(atPath: installedMarker.path) else {
            return Outcome(ok: false, message: "覆盖安装没有完成。配置没有改。")
        }
        return Outcome(ok: true, message: "已覆盖安装到应用程序文件夹。支持目录里的配置没有动。", relaunch: destinationURL)
    }

    private static func isInside(_ url: URL, _ directory: URL) -> Bool {
        let path = url.path
        let root = directory.path
        return path == root || path.hasPrefix(root.hasSuffix("/") ? root : root + "/")
    }
}
