import AppKit
import ColdfallCore

/// Keeps Coldfall Desks (see Keeper in the core) running while there are held
/// desks to start: the copy in this bundle is put beside the holders, outside
/// the app, and opened from there.
enum KeeperHost {
    private static let queue = DispatchQueue(label: "coldfall.keeper")
    private static var opening = Date.distantPast

    static let source: String? = {
        let p = Bundle.main.bundlePath + "/Contents/Helpers/Coldfall Desks.app"
        return FileManager.default.fileExists(atPath: p + "/Contents/MacOS/Coldfall Desks") ? p : nil
    }()

    /// Only with a signature that stays the same from build to build. An ad
    /// hoc one is a new identity each time, so macOS would ask for every
    /// permission again for the keeper, and once more for the app after it.
    static let available: Bool = source.map { signedToLast($0) } ?? false

    private static func signedToLast(_ path: String) -> Bool {
        var code: SecStaticCode?
        guard SecStaticCodeCreateWithPath(URL(fileURLWithPath: path) as CFURL, [], &code) == errSecSuccess, let c = code else { return false }
        var info: CFDictionary?
        guard SecCodeCopySigningInformation(c, SecCSFlags(rawValue: kSecCSSigningInformation), &info) == errSecSuccess,
              let d = info as? [String: Any], let flags = d[kSecCodeInfoFlags as String] as? UInt32 else { return false }
        return flags & 0x2 == 0        // kSecCodeSignatureAdhoc
    }

    /// Start one unless one answers. Quick when it's there; never on the main thread.
    static func ensure() {
        guard available else { return }
        queue.async {
            if Holder.ensureRoot(), Holder.ensureRoot(Keeper.dir()), Keeper.appPath(in: Keeper.dir()) != Bundle.main.bundlePath {
                Keeper.note(appPath: Bundle.main.bundlePath, in: Keeper.dir())
            }
            guard Date().timeIntervalSince(opening) > 5, Keeper.pid() == nil, let app = place() else { return }
            opening = Date()
            let c = NSWorkspace.OpenConfiguration()
            c.activates = false; c.addsToRecentItems = false; c.hides = true
            c.createsNewApplicationInstance = true      // it shares Coldfall's identity
            c.arguments = ["--root", Holder.root]
            NSWorkspace.shared.openApplication(at: URL(fileURLWithPath: app), configuration: c) { _, e in
                if let e { NSLog("Coldfall Desks didn't start: \(e.localizedDescription)") }
            }
        }
    }

    /// The copy to run, named for what's in it, so a new version never
    /// overwrites one that is running.
    private static func place() -> String? {
        guard let src = source, Holder.ensureRoot(), Holder.ensureRoot(Keeper.dir()) else { return nil }
        let fm = FileManager.default
        let parts = ["Coldfall Desks", "coldfall-holder"].compactMap { fm.contents(atPath: src + "/Contents/MacOS/" + $0) }
            + [fm.contents(atPath: src + "/Contents/_CodeSignature/CodeResources") ?? Data()]
        let folder = Keeper.dir() + "/app-" + Keeper.fingerprint(parts)
        let app = folder + "/Coldfall Desks.app"
        if fm.fileExists(atPath: app) { return app }
        // Nothing held: no older copy is in use.
        if Holder.held().isEmpty {
            for f in (try? fm.contentsOfDirectory(atPath: Keeper.dir())) ?? [] where f.hasPrefix("app-") { try? fm.removeItem(atPath: Keeper.dir() + "/" + f) }
        }
        let tmp = Keeper.dir() + "/new-" + UUID().uuidString
        do {
            try fm.createDirectory(atPath: tmp, withIntermediateDirectories: true)
            try fm.copyItem(atPath: src, toPath: tmp + "/Coldfall Desks.app")
            try fm.moveItem(atPath: tmp, toPath: folder)
            return app
        } catch {
            try? fm.removeItem(atPath: tmp)
            NSLog("Coldfall Desks couldn't be put in place: \(error.localizedDescription)")
            return nil
        }
    }
}
