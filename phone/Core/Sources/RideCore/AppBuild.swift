import Foundation

/// Whose build this is: the app's id, the group it shares with its widgets and its lock, and the iCloud container it
/// may use. `App.xcconfig` sets them, and every bundle carries them in its Info.plist.
public enum AppBuild {
    /// The iPhone app's id. Its extensions and the Watch app have the same one here, not their own longer ids.
    public static let id = text("GymAppID") ?? "org.example.pelotonal"
    public static let group = text("GymAppGroup") ?? "group." + id
    /// Nil in a build without a container of its own: nothing about iCloud runs or shows then.
    public static let cloudContainer = text("GymCloudContainer")

    private static func text(_ key: String) -> String? {
        guard let text = Bundle.main.object(forInfoDictionaryKey: key) as? String, !text.isEmpty, !text.hasPrefix("$(") else { return nil }
        return text
    }
}
