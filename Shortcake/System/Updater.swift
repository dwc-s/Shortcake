// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright © 2026 dwc-s

import AppKit
import CryptoKit
import Security

/// Finds newer Shortcake releases on GitHub and installs them.
///
/// It checks quietly at launch and once a day; the menu then offers the new version.
/// Installing downloads the release's disk image, checks it against the checksum in
/// the release notes and Apple's notarization, checks that the app inside is signed
/// the same way as this one, puts it in place of this app and reopens it.
@Observable
final class Updater {
    nonisolated struct Release: Equatable, Sendable {
        var version: String
        /// The release notes, as written on GitHub (Markdown).
        var notes: String
        var diskImage: URL
        var page: URL
        /// From the notes' "SHA-256 (Shortcake-x.dmg) = …" line, if there is one.
        var checksum: String?
    }

    enum Phase: Equatable {
        case idle
        case checking
        case upToDate
        /// Downloading or installing; the text says which step.
        case working(String)
        case failed(String)
    }

    private(set) var phase: Phase = .idle
    /// A newer release than this one, once a check has found it.
    private(set) var newest: Release?

    static let currentVersion = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "0"

    @ObservationIgnored private var dailyCheck: Task<Void, Never>?
    private static let lastCheckKey = "LastUpdateCheck"
    private static let feed = URL(string: "https://api.github.com/repos/dwc-s/Shortcake/releases?per_page=30")!

    /// Checks at launch (a little after, to stay out of the way) and then once a day.
    func start() {
        dailyCheck?.cancel()
        dailyCheck = Task { [weak self] in
            try? await Task.sleep(for: .seconds(10))
            while !Task.isCancelled {
                await self?.check(userAsked: false)
                try? await Task.sleep(for: .seconds(24 * 3600))
            }
        }
    }

    /// After the Mac wakes up: checks if the last check was more than a day ago.
    func checkIfDue() {
        let last = UserDefaults.standard.object(forKey: Self.lastCheckKey) as? Date ?? .distantPast
        guard Date().timeIntervalSince(last) > 24 * 3600 else { return }
        Task { await check(userAsked: false) }
    }

    /// A check the user asked for, shown in the Software Update window from the start.
    func checkNow() {
        if case .working = phase { return }
        phase = .checking
        Task { await check(userAsked: true) }
    }

    /// Looks for a newer release. An automatic check that fails stays quiet; one the user
    /// asked for says what went wrong.
    func check(userAsked: Bool) async {
        if case .working = phase { return }
        if userAsked { phase = .checking }
        do {
            var request = URLRequest(url: Self.feed, timeoutInterval: 20)
            request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
            request.setValue("Shortcake/\(Self.currentVersion)", forHTTPHeaderField: "User-Agent")
            let (data, response) = try await URLSession.shared.data(for: request)
            guard (response as? HTTPURLResponse)?.statusCode == 200 else {
                throw UpdateError("GitHub answered with an error (\((response as? HTTPURLResponse)?.statusCode ?? 0)).")
            }
            newest = try ReleaseFeed.newest(after: Self.currentVersion, in: data)
            UserDefaults.standard.set(Date(), forKey: Self.lastCheckKey)
            if userAsked || phase == .checking { phase = newest == nil ? .upToDate : .idle }
        } catch {
            if userAsked { phase = .failed("Couldn't check for updates: \(error.localizedDescription)") }
        }
    }

    /// Downloads, checks and installs `newest`, then quits so the new version can open.
    func install() async {
        guard let release = newest else { return }
        if case .working = phase { return }
        let target = Bundle.main.bundleURL
        let work = FileManager.default.temporaryDirectory.appending(path: "Shortcake-update-\(UUID().uuidString)", directoryHint: .isDirectory)
        do {
            try FileManager.default.createDirectory(at: work, withIntermediateDirectories: true)
            phase = .working("Downloading Shortcake \(release.version)…")
            let (download, response) = try await URLSession.shared.download(from: release.diskImage)
            guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw UpdateError("The download failed.") }
            let diskImage = work.appending(path: release.diskImage.lastPathComponent)
            try FileManager.default.moveItem(at: download, to: diskImage)

            phase = .working("Checking the download…")
            try await Task.detached(priority: .userInitiated) {
                try Installer.checkDownload(diskImage, checksum: release.checksum)
            }.value

            // Where this copy can't replace itself, hand over the disk image instead.
            guard Installer.canReplace(target) else {
                NSWorkspace.shared.open(diskImage)
                phase = .failed("Shortcake can't replace itself where it is (\(target.deletingLastPathComponent().path)). The new version's disk image is open: quit Shortcake and drag the new one into Applications.")
                return
            }

            phase = .working("Opening the disk image…")
            let staged = try await Task.detached(priority: .userInitiated) { try Installer.copyApp(from: diskImage, into: work) }.value

            phase = .working("Checking the new app's signature…")
            let requirement = try Installer.ownRequirement()
            try await Task.detached(priority: .userInitiated) {
                try Installer.checkApp(staged, version: release.version, requirement: requirement)
            }.value

            phase = .working("Installing…")
            try await Task.detached(priority: .userInitiated) {
                _ = try FileManager.default.replaceItemAt(target, withItemAt: staged)
            }.value

            phase = .working("Restarting…")
            try Installer.reopenAfterQuitting(target, cleaningUp: work)
            NSApp.terminate(nil)
        } catch {
            try? FileManager.default.removeItem(at: work)
            phase = .failed("Couldn't install Shortcake \(release.version): \(error.localizedDescription)")
        }
    }

    /// Back to showing the update (or nothing) after a message was dismissed.
    func clearMessage() {
        if case .working = phase { return }
        phase = .idle
    }
}

struct UpdateError: LocalizedError {
    let errorDescription: String?
    init(_ message: String) { errorDescription = message }
}

/// Reads GitHub's list of releases.
nonisolated enum ReleaseFeed {
    private struct GitHubRelease: Decodable {
        struct Asset: Decodable {
            let name: String
            let browser_download_url: URL
        }
        let tag_name: String
        let body: String?
        let draft: Bool
        let html_url: URL
        let assets: [Asset]
    }

    /// The newest release after `current` that has a Shortcake-<version>.dmg, if any.
    /// Betas count: every release so far is one.
    static func newest(after current: String, in data: Data) throws -> Updater.Release? {
        var best: Updater.Release?
        for release in try JSONDecoder().decode([GitHubRelease].self, from: data) where !release.draft {
            let version = release.tag_name.hasPrefix("v") ? String(release.tag_name.dropFirst()) : release.tag_name
            guard isNewer(version, than: best?.version ?? current),
                  let diskImage = release.assets.first(where: { $0.name == "Shortcake-\(version).dmg" })
            else { continue }
            let notes = release.body ?? ""
            best = Updater.Release(
                version: version, notes: notes, diskImage: diskImage.browser_download_url,
                page: release.html_url, checksum: checksum(in: notes))
        }
        return best
    }

    /// 0.9.10 is newer than 0.9.9.
    static func isNewer(_ version: String, than other: String) -> Bool {
        version.compare(other, options: .numeric) == .orderedDescending
    }

    static func checksum(in notes: String) -> String? {
        let pattern = /SHA-256 \(Shortcake-[0-9.]+\.dmg\) = ([0-9a-fA-F]{64})/
        return notes.firstMatch(of: pattern).map { String($0.output.1).lowercased() }
    }
}

/// The file work of installing, off the main thread.
nonisolated enum Installer {
    /// The checksum from the release notes, and Apple's notarization (stapled to the disk image).
    static func checkDownload(_ diskImage: URL, checksum: String?) throws {
        if let checksum {
            let digest = SHA256.hash(data: try Data(contentsOf: diskImage, options: .mappedIfSafe))
            let hex = digest.map { String(format: "%02x", $0) }.joined()
            guard hex == checksum else { throw UpdateError("The download doesn't match the checksum in the release notes.") }
        }
        guard run("/usr/sbin/spctl", ["--assess", "--type", "open", "--context", "context:primary-signature", diskImage.path]).status == 0 else {
            throw UpdateError("Apple's notarization check didn't accept the download.")
        }
    }

    /// Whether this app can be replaced where it is (not read-only, not run from a disk image
    /// or from the temporary place macOS moves unopened downloads to).
    static func canReplace(_ app: URL) -> Bool {
        let path = app.path
        guard !path.contains("/AppTranslocation/"), !path.hasPrefix("/Volumes/") else { return false }
        return FileManager.default.isWritableFile(atPath: app.deletingLastPathComponent().path)
            && FileManager.default.isWritableFile(atPath: path)
    }

    /// Mounts the disk image privately, copies the app out of it, and unmounts it.
    static func copyApp(from diskImage: URL, into folder: URL) throws -> URL {
        let mountPoint = folder.appending(path: "mount", directoryHint: .isDirectory)
        let attach = run("/usr/bin/hdiutil", ["attach", diskImage.path, "-nobrowse", "-readonly", "-noautoopen", "-mountpoint", mountPoint.path])
        guard attach.status == 0 else { throw UpdateError("Couldn't open the disk image (\(attach.output)).") }
        defer { _ = run("/usr/bin/hdiutil", ["detach", mountPoint.path, "-force"]) }
        let staged = folder.appending(path: "Shortcake.app", directoryHint: .isDirectory)
        let copy = run("/usr/bin/ditto", [mountPoint.appending(path: "Shortcake.app").path, staged.path])
        guard copy.status == 0 else { throw UpdateError("Couldn't copy the new app out of the disk image.") }
        return staged
    }

    /// This app's designated requirement: who signed it and its identifier. The new
    /// version must meet it, so only a build signed with the same certificate is accepted.
    static func ownRequirement() throws -> String {
        var code: SecCode?
        var staticCode: SecStaticCode?
        var requirement: SecRequirement?
        var text: CFString?
        guard SecCodeCopySelf([], &code) == errSecSuccess, let code,
              SecCodeCopyStaticCode(code, [], &staticCode) == errSecSuccess, let staticCode,
              SecCodeCopyDesignatedRequirement(staticCode, [], &requirement) == errSecSuccess,
              let requirement,
              SecRequirementCopyString(requirement, [], &text) == errSecSuccess, let text
        else { throw UpdateError("Couldn't read this app's own signature.") }
        return text as String
    }

    static func checkApp(_ app: URL, version: String, requirement: String) throws {
        var code: SecStaticCode?
        var compiled: SecRequirement?
        guard SecStaticCodeCreateWithPath(app as CFURL, [], &code) == errSecSuccess, let code,
              SecRequirementCreateWithString(requirement as CFString, [], &compiled) == errSecSuccess, let compiled
        else { throw UpdateError("Couldn't read the new app's signature.") }
        let flags = SecCSFlags(rawValue: kSecCSCheckAllArchitectures | kSecCSStrictValidate | kSecCSCheckNestedCode)
        guard SecStaticCodeCheckValidity(code, flags, compiled) == errSecSuccess else {
            throw UpdateError("The new app isn't signed the same way as this one.")
        }
        let info = Bundle(url: app)?.infoDictionary
        guard info?["CFBundleShortVersionString"] as? String == version,
              info?["CFBundleIdentifier"] as? String == Bundle.main.bundleIdentifier
        else { throw UpdateError("The disk image holds a different version than the release says.") }
    }

    /// Opens the new version once this process has quit, then removes the downloads.
    static func reopenAfterQuitting(_ app: URL, cleaningUp folder: URL) throws {
        let script = """
            while /bin/kill -0 "$1" 2>/dev/null; do /bin/sleep 0.2; done
            /usr/bin/open "$2"
            /bin/rm -rf "$3"
            """
        let process = Process()
        process.executableURL = URL(filePath: "/bin/sh")
        process.arguments = ["-c", script, "sh", String(ProcessInfo.processInfo.processIdentifier), app.path, folder.path]
        try process.run()
    }

    @discardableResult
    static func run(_ tool: String, _ arguments: [String]) -> (status: Int32, output: String) {
        let process = Process()
        process.executableURL = URL(filePath: tool)
        process.arguments = arguments
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = pipe
        do { try process.run() } catch { return (-1, error.localizedDescription) }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        let output = String(data: data, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return (process.terminationStatus, output)
    }
}
