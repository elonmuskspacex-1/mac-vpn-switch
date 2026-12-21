import Foundation

/// The only place the app version is defined. Packaging stamps Info.plist from these constants.
public enum AppVersion {
    public static let short = "0.3.0"
    public static let build = "3"
    public static let display = "v\(short) (\(build))"
}
