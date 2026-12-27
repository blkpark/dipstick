import AppKit
import CryptoKit

/// Finds a newer release on GitHub and puts it in place: the app and, with it,
/// the CLI it reads from, since the two only work as a pair.
///
/// The app is ad-hoc signed, so there is no developer signature to check. What
/// is checked: HTTPS to this one repository, the SHA-256 GitHub publishes for the
/// file, the bundle's identity and seal, and that it is the version announced.
final class Updater: ObservableObject {
    enum State: Equatable {
        case idle, checking, current, installing
        case available(String)
        case failed(String)
    }

    private struct Release: Decodable {
        struct Asset: Decodable {
            let name: String
            let digest: String?
            let browser_download_url: URL
        }
        let tag_name: String
        let assets: [Asset]
    }

    private struct Problem: LocalizedError {
        let errorDescription: String?
        init(_ s: String) { errorDescription = s }
    }

    private static let feed = URL(string: "https://api.github.com/repos/blkpark/dipstick/releases/latest")!
    private static let downloads = "https://github.com/blkpark/dipstick/releases/download/"
    static let version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "0"

    @Published private(set) var state = State.idle { didSet { if state != oldValue { onChange() } } }
    var onChange: () -> Void = {}
    /// Whether an unasked-for restart would go unnoticed right now.
    var isQuiet: () -> Bool = { false }
    private var found: Release.Asset?
    private var timer: Timer?

    var checks: Bool {
        get { UserDefaults.standard.object(forKey: "updateCheck") as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: "updateCheck"); objectWillChange.send(); tick() }
    }
    var installs: Bool {
        get { UserDefaults.standard.bool(forKey: "updateInstall") }
        set { UserDefaults.standard.set(newValue, forKey: "updateInstall"); objectWillChange.send(); tick() }
    }

    func start() {
        // Hourly look at the clock, daily look at GitHub: a day-long timer would
        // not count the hours a laptop sleeps.
        timer = Timer.scheduledTimer(withTimeInterval: 3600, repeats: true) { [weak self] _ in self?.tick() }
        DispatchQueue.main.asyncAfter(deadline: .now() + 20) { [weak self] in self?.tick() }
    }

    private func tick() {
        guard checks else { return }
        let last = UserDefaults.standard.object(forKey: "updateChecked") as? Date ?? .distantPast
        if case .available = state { return autoInstall() }
        if abs(last.timeIntervalSinceNow) > 86_400 { check() }
    }

    private func autoInstall() {
        if checks, installs, isQuiet() { install() }
    }

    func check(asked: Bool = false) {
        guard state != .checking, state != .installing else { return }
        state = .checking
        Task { @MainActor in
            do {
                var request = URLRequest(url: Self.feed, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 20)
                request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
                let (data, response) = try await URLSession.shared.data(for: request)
                guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw Problem("GitHub did not answer") }
                let release = try JSONDecoder().decode(Release.self, from: data)
                UserDefaults.standard.set(Date(), forKey: "updateChecked")
                let v = String(release.tag_name.drop { $0 == "v" })
                guard v.range(of: #"^\d+(\.\d+)+$"#, options: .regularExpression) != nil,
                      v.compare(Self.version, options: .numeric) == .orderedDescending,
                      let zip = release.assets.first(where: { $0.name == "Dipstick-\(v).zip" }) else {
                    state = .current
                    return
                }
                found = zip
                state = .available(v)
                if !asked { autoInstall() }
            } catch {
                // Offline is no news; only someone who asked needs to hear.
                state = asked ? .failed(error.localizedDescription) : .idle
            }
        }
    }

    func install() {
        guard case .available(let v) = state, let zip = found else { return }
        state = .installing
        Task { @MainActor in
            do {
                try await Self.replace(with: zip, version: v)
                // Through LaunchServices, not as a child: launchd would end a child
                // together with the login agent that started this copy.
                let how = NSWorkspace.OpenConfiguration()
                how.createsNewApplicationInstance = true
                _ = try await NSWorkspace.shared.openApplication(at: Bundle.main.bundleURL, configuration: how)
                NSApp.terminate(nil)
            } catch {
                state = .failed(error.localizedDescription)
            }
        }
    }

    // MARK: putting it in place

    private static func replace(with zip: Release.Asset, version: String) async throws {
        let fm = FileManager.default
        let app = Bundle.main.bundleURL
        guard app.pathExtension == "app", !app.path.contains("/AppTranslocation/"),
              fm.isWritableFile(atPath: app.deletingLastPathComponent().path) else {
            throw Problem("Move Dipstick to the Applications folder first")
        }
        guard zip.browser_download_url.absoluteString.hasPrefix(downloads),
              let digest = zip.digest, digest.hasPrefix("sha256:") else { throw Problem("The release has no checksum") }

        let (file, response) = try await URLSession.shared.download(from: zip.browser_download_url)
        defer { try? fm.removeItem(at: file) }
        guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw Problem("The download failed") }
        let sum = SHA256.hash(data: try Data(contentsOf: file)).map { String(format: "%02x", $0) }.joined()
        guard digest == "sha256:" + sum else { throw Problem("The download does not match its checksum") }

        // On the app's own volume, so the swap at the end is a rename.
        let stage = try fm.url(for: .itemReplacementDirectory, in: .userDomainMask, appropriateFor: app, create: true)
        defer { try? fm.removeItem(at: stage) }
        // A zip, not the DMG: macOS keeps an app from reading a disk image it mounts.
        try await run("/usr/bin/ditto", "-x", "-k", file.path, stage.path)
        let fresh = stage.appendingPathComponent("Dipstick.app")
        let tools = installedTools().map { (new: stage.appendingPathComponent("CLI/\($0.0)"), old: $0.1) }
        guard tools.allSatisfy({ fm.isExecutableFile(atPath: $0.new.path) }) else { throw Problem("The download is incomplete") }

        try await run("/usr/bin/codesign", "--verify", "--deep", "--strict", fresh.path)
        let info = NSDictionary(contentsOf: fresh.appendingPathComponent("Contents/Info.plist"))
        guard info?["CFBundleIdentifier"] as? String == Bundle.main.bundleIdentifier,
              info?["CFBundleShortVersionString"] as? String == version else { throw Problem("The download is not Dipstick \(version)") }

        // Tools first, each with a way back: a new app over an old CLI is broken.
        var undo: [(URL, Data)] = []
        do {
            for t in tools {
                undo.append((t.old, try Data(contentsOf: t.old)))
                _ = try fm.replaceItemAt(t.old, withItemAt: t.new)
            }
            _ = try fm.replaceItemAt(app, withItemAt: fresh)
        } catch {
            for (url, data) in undo {
                try? data.write(to: url, options: .atomic)
                try? fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: url.path)
            }
            throw error
        }
    }

    /// The CLI and the MCP server where they are installed as files, or linked by
    /// Homebrew to its copy. Any other link leads to someone's checkout, which is
    /// theirs to update.
    private static func installedTools() -> [(String, URL)] {
        guard let cli = CLI.installed else { return [] }
        let dir = URL(fileURLWithPath: cli).deletingLastPathComponent()
        return ["dipstick", "dipstick-mcp"].compactMap { name in
            var url = dir.appendingPathComponent(name)
            let real = url.resolvingSymlinksInPath()
            if real.path.contains("/Caskroom/dipstick/") { url = real }
            let kind = try? FileManager.default.attributesOfItem(atPath: url.path)[.type] as? FileAttributeType
            return kind == .typeRegular ? (name, url) : nil
        }
    }

    private static func run(_ tool: String, _ args: String...) async throws {
        try await withCheckedThrowingContinuation { (done: CheckedContinuation<Void, Error>) in
            let p = Process()
            p.executableURL = URL(fileURLWithPath: tool)
            p.arguments = args
            p.standardOutput = FileHandle.nullDevice
            p.standardError = FileHandle.nullDevice
            p.terminationHandler = {
                $0.terminationStatus == 0 ? done.resume() : done.resume(throwing: Problem("\(URL(fileURLWithPath: tool).lastPathComponent) failed"))
            }
            do { try p.run() } catch { done.resume(throwing: error) }
        }
    }
}
