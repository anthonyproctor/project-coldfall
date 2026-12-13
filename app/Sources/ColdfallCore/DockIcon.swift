import Foundation

/// Whether this run of Coldfall gets a Dock icon.
///
/// The installed app always does. A bare build (`.build/release/Coldfall`, run by a test,
/// the soak script or another desk) does not: started from a desk's shell it joins that
/// desk's process group as macOS counts it, and after it quits the Dock keeps a stale
/// "exec" icon for as long as the desk runs, which for a held desk can be weeks.
/// `COLDFALL_DOCK=1` gives a bare build its icon anyway.
public enum DockIcon {
    public static func shows(bundlePath: String, env: [String: String]) -> Bool {
        if env["COLDFALL_DOCK"] == "1" { return true }
        let path = bundlePath.hasSuffix("/") ? String(bundlePath.dropLast()) : bundlePath
        return path.hasSuffix(".app")
    }
}
