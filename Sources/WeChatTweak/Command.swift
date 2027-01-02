//
//  Command.swift
//
//  Created by Sunny Young.
//

import Foundation
import ArgumentParser

struct Command {
    enum Error: @unchecked Sendable, LocalizedError {
        case unreadableInfoPlist(path: String)
        case keeptipUnavailable(version: String)
        case revokeUnavailable(version: String)
        case nothingApplied([String])
        case restoreUnavailable(version: String, targets: [String])
        case updateOriginalsUnavailable(backup: String)

        var errorDescription: String? {
            switch self {
            case let .unreadableInfoPlist(path):
                return "cannot read \(path): is this a WeChat.app bundle?"
            case let .keeptipUnavailable(version):
                return """
                    config.json has no `revoke-keeptip` patch point for WeChat build \(version) yet.
                    On a matching parseRevokeXML signature, let the tool find it itself:
                        sudo wechattweak patch --variant keeptip --auto-locate
                    or curate it into config.json first:
                        python3 tools/locate_revoke.py --append && swift build -c release
                    """
            case let .updateOriginalsUnavailable(backup):
                return "the updater's original code is unknown: \(backup) is missing or was made after patching. Reinstall WeChat from https://mac.weixin.qq.com to get its updater back."
            case let .restoreUnavailable(version, targets):
                return """
                    Cannot restore WeChat build \(version): config.json records no original bytes for \
                    \(targets.joined(separator: ", ")), so there is nothing to write back — and guessing \
                    would corrupt the binary. Those entries predate the `expected` field (WeChat 3.8.x only).
                    Reinstall WeChat from https://mac.weixin.qq.com to get a pristine bundle.
                    """
            case let .revokeUnavailable(version):
                return "config.json has no anti-revoke patch point for WeChat build \(version)."
            case let .nothingApplied(lines):
                return "Nothing was patched:\n" + lines.map { "  " + $0 }.joined(separator: "\n")
            }
        }
    }

    /// Revoke targets that are mutually exclusive by variant. Non-revoke targets
    /// (updaters, multi-instance) are always applied regardless of variant.
    static let silentRevokeIdentifier = "revoke"
    static let keeptipRevokeIdentifier = "revoke-keeptip"
    /// Lifts the single-instance check, so that `open -n` starts a second WeChat from the same bundle.
    static let multiInstanceIdentifier = "multiInstance"
    /// 4.x: one target with all eight update patch points (fzlzjerry's naming).
    static let updateIdentifier = "update"
    /// 3.8.x (upstream config): the same XAppUpdateManager methods, one target each, in the main binary.
    static let legacyUpdateIdentifiers: Set<String> = [
        "startUpdater", "startBackgroundUpdatesCheck", "checkForUpdates", "enableAutoUpdate",
        "automaticallyDownloadsUpdates", "canCheckForUpdate",
    ]
    static func isUpdateTarget(_ identifier: String) -> Bool {
        identifier == updateIdentifier || legacyUpdateIdentifiers.contains(identifier)
    }
    static let dylibBinary = "Contents/Resources/wechat.dylib"
    /// Mac App Store installs carry a receipt; their updates come from the App Store, and the
    /// App Store build of 269602 ships without WeChat's own updater class (issues #1, #3).
    static func isAppStoreInstall(app: URL) -> Bool {
        FileManager.default.fileExists(atPath: app.appendingPathComponent("Contents/_MASReceipt/receipt").path)
    }
    /// The in-app updater is absent *because* this is an App Store install — nothing to block.
    /// Only the exact "class not found" case qualifies: anything else (ambiguous class, changed
    /// code) still fails loudly, and a direct-download build without the class still fails too,
    /// since that is how the patch used to get silently reverted.
    static func updaterAbsentOnAppStore(app: URL, error: Swift.Error) -> Bool {
        guard isAppStoreInstall(app: app), case UpdateLocator.Error.classNotFound = error else { return false }
        return true
    }
    static func updateUnavailableNote(_ reason: String) -> String {
        "this build's updater could not be located (\(reason)); anti-revoke works without it, but a WeChat update will remove the patch — run patch again afterwards"
    }
    static let appStoreUpdateNote = "App Store install: this build has no in-app updater (the App Store updates it), so there is nothing to block. Turn off App Store automatic updates to keep the patch."
    /// A 4.x config entry patches wechat.dylib; 3.8.x entries patch the main executable.
    static func isWeChat4(_ config: Config) -> Bool {
        config.targets.contains { $0.binary == dylibBinary }
    }

    /// The code WeChat actually executes on this Mac. A universal wechat.dylib carries both
    /// slices, and config.json may know only one of them — patching the arm64 slice on an
    /// Intel Mac changes nothing the user will ever run (WeChatTweak issue #7).
    /// `WECHATTWEAK_HOST_ARCH=x86_64|arm64` overrides the probe: for WeChat forced to run
    /// under Rosetta, and for exercising the Intel path on Apple silicon.
    static var hostArch: Config.Arch {
        if let forced = ProcessInfo.processInfo.environment["WECHATTWEAK_HOST_ARCH"],
           let arch = Config.Arch(rawValue: forced) {
            return arch
        }
        var value: Int32 = 0
        var size = MemoryLayout<Int32>.size
        // Reports the hardware even when this process is translated by Rosetta.
        if sysctlbyname("hw.optional.arm64", &value, &size, nil, 0) == 0, value == 1 { return .arm64 }
        return .x86_64
    }
    static func supports(_ arch: Config.Arch, _ targets: [Config.Target]) -> Bool {
        targets.contains { $0.entries.contains { $0.arch == arch } }
    }
    static func archUnsupportedNote(build: String, arch: Config.Arch, feature: String) -> String {
        "no \(arch.rawValue) patch points for \(feature) in build \(build) — this Mac runs WeChat's \(arch.rawValue) code, and the patch points on record are for the other architecture, so writing them would change nothing here"
    }

    /// Version strings as WeChat's own Info.plist states them. `CFBundleVersion` (the build
    /// number config.json is keyed by) says nothing a user recognises; `WeChatBundleVersion`
    /// is the four-part version shown in WeChat's About window (4.x only).
    static func bundleVersions(app: URL) -> (full: String?, short: String?) {
        let info = NSDictionary(contentsOf: app.appendingPathComponent("Contents/Info.plist"))
        return (info?["WeChatBundleVersion"] as? String, info?["CFBundleShortVersionString"] as? String)
    }
    /// `appStore` when the bundle carries a Mac App Store receipt, otherwise `direct`
    /// (the download from mac.weixin.qq.com, Homebrew included).
    static func installChannel(app: URL) -> String {
        isAppStoreInstall(app: app) ? "appStore" : "direct"
    }

    /// `CFBundleVersion`, the build number config.json is keyed by.
    static func buildNumber(app: URL) -> String? {
        NSDictionary(contentsOf: app.appendingPathComponent("Contents/Info.plist"))?["CFBundleVersion"] as? String
    }

    /// `CFBundleVersion` read straight from the bundle's Info.plist; throws when there is no
    /// readable Info.plist. Upstream asked an AppleScript `do shell script "defaults read …"`
    /// for it: that needs a GUI login session (LaunchServices check-in, Apple Events) and
    /// failed with -600 "Application isn't running" over SSH, from a launchd job or in a
    /// sandbox — the engine then could not even run `doctor`.
    static func version(app: URL) async throws -> String? {
        let plist = app.appendingPathComponent("Contents/Info.plist")
        guard let info = NSDictionary(contentsOf: plist) else {
            throw Error.unreadableInfoPlist(path: plist.path)
        }
        return info["CFBundleVersion"] as? String
    }

    /// Shell-quote a path for a command line printed in advice (`chflags … <path>`). Upstream
    /// interpolated paths bare, so any path containing a space (e.g. a copy on an external
    /// volume) split into two arguments.
    static func q(_ path: String) -> String {
        "'" + path.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }

    static let defaultBinary = "Contents/MacOS/WeChat"

    /// True if any process is running out of this bundle's `Contents/MacOS/`.
    static func isRunning(app: URL) -> Bool {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/pgrep")
        p.arguments = ["-f", app.standardizedFileURL.appendingPathComponent("Contents/MacOS/").path]
        p.standardOutput = FileHandle.nullDevice
        p.standardError = FileHandle.nullDevice
        do { try p.run() } catch { return false }
        p.waitUntilExit()
        return p.terminationStatus == 0
    }

    /// What one `patch` run did, feature by feature. Anti-revoke and the update block are
    /// independent: one that cannot be applied is reported and skipped, never a reason to
    /// leave the other undone.
    struct PatchOutcome {
        enum Feature: String, CaseIterable {
            case antiRevoke = "Anti-revoke"
            case updateBlock = "Update block"
        }
        var applied: [Feature: String] = [:]
        var skipped: [Feature: String] = [:]
        /// Bundle-relative binaries that were written, so `resign` can sign them first.
        var touched: [String] = []
        /// Why macOS refused a write, when one was refused (see `WriteAccess`). One diagnosis
        /// per run: both features write the same bundle.
        var writeBlocked: [String] = []

        var summary: [String] {
            Feature.allCases.compactMap { f in
                if let detail = applied[f] { return "\(f.rawValue): applied (\(detail))" }
                if let why = skipped[f] { return "\(f.rawValue): NOT applied — \(why)" }
                return nil
            } + writeBlocked
        }
    }

    /// Patches every target into its own binary (default `Contents/MacOS/WeChat`;
    /// WeChat 4.x targets `Contents/Resources/wechat.dylib`). Returns the unique
    /// bundle-relative paths that were touched, so `resign` can sign them first.
    /// Throws only when nothing at all could be applied.
    @discardableResult
    static func patch(app: URL, config: Config, variant: PatchVariant = .silent, autoLocate: Bool = false, blockUpdate: Bool = true, hostArch: Config.Arch = Command.hostArch) throws -> [String] {
        try patchFeatures(app: app, config: config, variant: variant, autoLocate: autoLocate, blockUpdate: blockUpdate, hostArch: hostArch).touched
    }

    /// `antiRevoke: false` leaves the anti-revoke bytes exactly as they are and only handles the
    /// update block (used for a copy, which inherits the source's anti-revoke state).
    static func patchFeatures(app: URL, config: Config, variant: PatchVariant = .silent, autoLocate: Bool = false, antiRevoke: Bool = true, blockUpdate: Bool = true, hostArch: Config.Arch = Command.hostArch) throws -> PatchOutcome {
        var outcome = PatchOutcome()

        // ── Anti-revoke (plus build extras such as multiInstance) ──
        // The two revoke targets are mutually exclusive: pick the one matching the variant.
        var revokeTargets = config.targets.filter { t in
            guard !Command.isUpdateTarget(t.identifier) else { return false }
            switch t.identifier {
            case Command.silentRevokeIdentifier: return variant == .silent
            case Command.keeptipRevokeIdentifier: return variant == .keeptip
            default: return true
            }
        }
        let wantedRevoke = variant == .keeptip ? Command.keeptipRevokeIdentifier : Command.silentRevokeIdentifier
        if !antiRevoke {
            revokeTargets = []
        } else if !revokeTargets.contains(where: { $0.identifier == wantedRevoke }) {
            // keeptip needs a `revoke-keeptip` target: derive it (--auto-locate) or report it —
            // never claim anti-revoke without touching a byte.
            do {
                guard variant == .keeptip else { throw Error.revokeUnavailable(version: config.version) }
                guard autoLocate else { throw Error.keeptipUnavailable(version: config.version) }
                revokeTargets.append(try autoLocatedKeeptipTarget(app: app, config: config))
            } catch {
                outcome.skipped[.antiRevoke] = error.localizedDescription
                revokeTargets.removeAll { $0.identifier == Command.silentRevokeIdentifier || $0.identifier == Command.keeptipRevokeIdentifier }
            }
        }

        // ── Update block ──
        // A 4.x build not yet curated with an `update` target is located live by walking the ObjC
        // metadata (by name, then instruction-shape and expected-byte checks).
        var updateTargets: [Config.Target] = []
        if !blockUpdate {
            outcome.skipped[.updateBlock] = "turned off with --no-block-update; a WeChat update will remove the patch"
        } else if case let curated = config.targets.filter({ Command.isUpdateTarget($0.identifier) }), !curated.isEmpty {
            updateTargets = curated
        } else if Command.isWeChat4(config) {
            do {
                updateTargets = [try autoLocatedUpdateTarget(app: app)]
            } catch where Command.updaterAbsentOnAppStore(app: app, error: error) {
                outcome.skipped[.updateBlock] = Command.appStoreUpdateNote
            } catch {
                outcome.skipped[.updateBlock] = Command.updateUnavailableNote(error.localizedDescription)
            }
        } else {
            outcome.skipped[.updateBlock] = "config.json has no updater patch points for this 3.x build"
        }

        // Each feature is written on its own, so a failure in one leaves the other intact.
        // Within a feature, entries are coalesced by image (269602's revoke and multi-instance
        // share wechat.dylib and are validated together before either is written).
        func apply(_ feature: PatchOutcome.Feature, _ targets: [Config.Target], detail: String) {
            guard !targets.isEmpty else { return }
            // Never report a feature as applied when only the other architecture's slice
            // would be written: on this Mac WeChat would run exactly as before.
            guard Command.supports(hostArch, targets) else {
                outcome.skipped[feature] = Command.archUnsupportedNote(build: config.version, arch: hostArch, feature: feature.rawValue.lowercased())
                return
            }
            var entriesByBinary: [String: [Config.Entry]] = [:]
            var order: [String] = []
            for target in targets {
                let relative = target.binary ?? Command.defaultBinary
                print("------ Target: \(target.identifier) (\(relative)) ------")
                if entriesByBinary[relative] == nil { order.append(relative) }
                entriesByBinary[relative, default: []].append(contentsOf: target.entries)
            }
            do {
                for relative in order {
                    try Patcher.patch(binary: app.appendingPathComponent(relative),
                                      entries: entriesByBinary[relative]!,
                                      backupVersion: config.version)
                    if !outcome.touched.contains(relative) { outcome.touched.append(relative) }
                }
                outcome.applied[feature] = detail
            } catch {
                outcome.skipped[feature] = error.localizedDescription
                if outcome.writeBlocked.isEmpty {
                    outcome.writeBlocked = WriteAccess.summaryLines(error, app: app)
                }
            }
        }
        apply(.antiRevoke, revokeTargets,
              detail: revokeTargets.map(\.identifier).joined(separator: ", "))
        apply(.updateBlock, updateTargets, detail: "\(updateTargets.flatMap(\.entries).count) patch points")

        print("------ Summary ------")
        outcome.summary.forEach { print($0) }
        guard !outcome.applied.isEmpty else { throw Error.nothingApplied(outcome.summary) }
        return outcome
    }

    /// Undo everything `patch` writes: put every patch point back to its pristine bytes.
    ///
    /// Convention (verified across all 37 builds in config.json): `expected[0]` is the
    /// pristine value; any further entries are accepted-but-not-pristine variants — e.g.
    /// keeptip tolerates the silent patch already being there. So the inverse of an entry
    /// is "write expected[0], accepting either the patched bytes or the pristine ones".
    /// That makes restore idempotent, and it still refuses on foreign bytes because
    /// `Patcher` gates every write on the expected list.
    ///
    /// Fails loudly — never partially — when a target carries no `expected` at all: those
    /// five WeChat 3.8.x builds predate the bookkeeping, so there is no original to write
    /// back and a guess would corrupt someone's WeChat.
    ///
    /// A 4.x build without a curated `update` target got its updater points from the live locator.
    /// Those are undone too, with the originals read from the backup `patch` made before writing.
    @discardableResult
    static func restore(app: URL, config: Config) throws -> [String] {
        try restoreFeatures(app: app, config: config).touched
    }

    struct RestoreOutcome {
        var touched: [String] = []
        /// Why the update block is still in place, when it had to be left alone.
        var updateSkipped: String?
    }

    static func restoreFeatures(app: URL, config: Config) throws -> RestoreOutcome {
        let missing = config.targets
            .filter { $0.entries.contains { $0.expected.isEmpty } }
            .map(\.identifier)
        guard missing.isEmpty else {
            throw Error.restoreUnavailable(version: config.version, targets: missing)
        }

        var outcome = RestoreOutcome()
        var targets = config.targets
        do {
            if let located = try locatedUpdateRestoreTarget(app: app, config: config) { targets.append(located) }
        } catch {
            // Independent features: anti-revoke still goes back, and the reason is reported.
            outcome.updateSkipped = error.localizedDescription
        }

        var entriesByBinary: [String: [Config.Entry]] = [:]
        var binaryOrder: [String] = []
        for target in targets {
            let relative = target.binary ?? Command.defaultBinary
            let inverted = try target.entries.map { entry -> Config.Entry in
                let pristine = entry.expected[0]
                // Accept the patched bytes *and* every already-accepted original, so running
                // restore twice is a no-op rather than an "unexpected bytes" failure.
                var accept = [entry.asm.hexString]
                accept.append(contentsOf: entry.expected.map(\.hexString))
                var seen = Set<String>()
                let unique = accept.filter { seen.insert($0).inserted }
                return try Config.Entry(arch: entry.arch, addr: entry.addr, asmHex: pristine.hexString, expectedHex: unique)
            }
            print("------ Restore: \(target.identifier) (\(relative)) ------")
            if entriesByBinary[relative] == nil {
                binaryOrder.append(relative)
            }
            var combined = entriesByBinary[relative, default: []]
            for entry in inverted {
                // `revoke` and `revoke-keeptip` deliberately restore their
                // shared selector to the same pristine bytes. Merge that one
                // range so Patcher can still reject genuinely overlapping
                // writes while restoring either variant in one transaction.
                if let index = combined.firstIndex(where: {
                    $0.arch.rawValue == entry.arch.rawValue && $0.addr == entry.addr && $0.asm == entry.asm
                }) {
                    var seen = Set<String>()
                    let expected = (combined[index].expected + entry.expected)
                        .map(\.hexString)
                        .filter { seen.insert($0).inserted }
                    combined[index] = try Config.Entry(arch: entry.arch,
                                                       addr: entry.addr,
                                                       asmHex: entry.asm.hexString,
                                                       expectedHex: expected)
                } else {
                    combined.append(entry)
                }
            }
            entriesByBinary[relative] = combined
        }

        for relative in binaryOrder {
            // Restoring uses expected originals already captured in config.json;
            // it must not create a new backup of the patched image.
            try Patcher.patch(binary: app.appendingPathComponent(relative), entries: entriesByBinary[relative]!)
            outcome.touched.append(relative)
        }
        return outcome
    }

    /// Derives a `revoke-keeptip` target by scanning the binary for the revoke code
    /// signature. Used only with `--auto-locate`; the derived addresses still go
    /// through `Patcher`'s expected-byte check before anything is written.
    private static func autoLocatedKeeptipTarget(app: URL, config: Config) throws -> Config.Target {
        // Patch the same binary the build's silent revoke target uses (4.x: wechat.dylib).
        let relative = config.targets
            .first { $0.identifier == Command.silentRevokeIdentifier }?
            .binary ?? Command.defaultBinary
        let binary = app.appendingPathComponent(relative)
        let hit = try RevokeLocator.locate(binary: binary)
        print("------ Auto-locate ------")
        print(String(format: "[arm64] signature hit (%@) — silent VA=0x%llx, keeptip VA=0x%llx (+0x%llx)",
                     hit.signature.name, hit.silentVA, hit.keeptipVA, hit.signature.delta))
        if let curated = config.targets.first(where: { $0.identifier == Command.silentRevokeIdentifier })?.entries.first,
           curated.addr != hit.silentVA {
            print(String(format: "[arm64] warning: config.json lists silent VA=0x%llx but the signature hit 0x%llx",
                         curated.addr, hit.silentVA))
        }
        return Config.Target(identifier: Command.keeptipRevokeIdentifier,
                             entries: try RevokeLocator.keeptipEntries(from: hit),
                             binary: relative)
    }

    /// Derives the `update` target by walking wechat.dylib's ObjC metadata (see `UpdateLocator`).
    private static func autoLocatedUpdateTarget(app: URL) throws -> Config.Target {
        let binary = app.appendingPathComponent(Command.dylibBinary)
        let hits = try UpdateLocator.locate(binary: binary)
        print("------ Auto-locate (update) ------")
        for hit in hits {
            print(String(format: "[arm64] %@ VA=0x%llx%@", hit.method, hit.va, hit.alreadyPatched ? " (already patched)" : ""))
        }
        return Config.Target(identifier: Command.updateIdentifier, entries: hits.map(\.entry), binary: Command.dylibBinary)
    }

    /// Re-sign after patching. See `Resigner.swift` for why this is more than
    /// `codesign --deep --sign -` (App Sandbox + Hardened Runtime + Team-ID entitlements).
    /// The updater points `patch` located live and overwrote, as entries whose `expected` is the
    /// original code. nil when there is nothing to undo: a curated or 3.x build, an updater that
    /// cannot be located (then it was never patched either), or one that is still pristine.
    /// The patched code no longer says what was there, so the originals come from the versioned
    /// backup, and only where that image has the same method at the same address, unpatched.
    private static func locatedUpdateRestoreTarget(app: URL, config: Config) throws -> Config.Target? {
        guard Command.isWeChat4(config), !config.targets.contains(where: { Command.isUpdateTarget($0.identifier) }) else { return nil }
        let binary = app.appendingPathComponent(Command.dylibBinary)
        guard let hits = try? UpdateLocator.locate(binary: binary) else { return nil }
        let patched = hits.filter(\.alreadyPatched)
        guard !patched.isEmpty else { return nil }
        let backup = URL(fileURLWithPath: binary.path + "." + config.version + ".bak")
        let originals = (try? UpdateLocator.locate(binary: backup))?.filter { !$0.alreadyPatched } ?? []
        let entries = try patched.map { hit -> Config.Entry in
            guard let original = originals.first(where: { $0.method == hit.method && $0.va == hit.va }) else {
                throw Error.updateOriginalsUnavailable(backup: backup.path)
            }
            return original.entry
        }
        return Config.Target(identifier: Command.updateIdentifier, entries: entries, binary: Command.dylibBinary)
    }

    static func resign(app: URL, patchedBinaries: [String] = [], signing: SigningMode = .local, cloneIdentifier: String? = nil, resetGrants: Bool = true) async throws {
        Resigner.cloneIdentifier = cloneIdentifier
        defer { Resigner.cloneIdentifier = nil }
        let nested = patchedBinaries
            .filter { $0 != Command.defaultBinary }
            .map { app.appendingPathComponent($0) }
        let before = designatedRequirement(of: app)
        Resigner.identity = nil
        if signing == .local {
            do {
                Resigner.identity = try LocalIdentity.ensure()
            } catch {
                print("[resign] note: \(error.localizedDescription)")
                print("[resign] falling back to ad-hoc: Screen Recording / Microphone / Camera have to be allowed again after every patch")
            }
        }
        print("[resign] signing as \(Resigner.identity.map { "this Mac's identity \($0.sha1.prefix(8))…" } ?? "ad-hoc")")
        try signWithFallback(app: app, nested: nested)
        if Resigner.identity != nil {
            // Never leave WeChat signed in a way the system would refuse to start.
            let refused = LaunchProbe.refusals(in: app)
            if refused.isEmpty {
                print("[resign] launch check: macOS accepts the signature")
            } else {
                refused.forEach { print("[resign] launch check: \($0)") }
                print("[resign] falling back to ad-hoc (privacy grants will have to be given again after every patch)")
                Resigner.identity = nil
                try Resigner.resign(app: app, patchedBinaries: nested)
            }
        }
        let after = designatedRequirement(of: app)
        if resetGrants, let after, after != before {
            resetPrivacyGrants(app: app)
        }
    }

    /// The patch bytes are already written when signing starts, so a signing failure must not
    /// leave WeChat half-signed. With this Mac's identity: try as is; if codesign fails, retry
    /// with the identity's keychain on the search list; if that fails too, sign ad-hoc (works
    /// everywhere; only the privacy grants then have to be given again). Ad-hoc errors propagate.
    static func signWithFallback(app: URL, nested: [URL]) throws {
        guard let identity = Resigner.identity else {
            try Resigner.resign(app: app, patchedBinaries: nested)
            return
        }
        do {
            try Resigner.resign(app: app, patchedBinaries: nested)
            return
        } catch {
            print("[resign] signing with this Mac's identity failed: \(error.localizedDescription)")
        }
        do {
            print("[resign] retrying with its keychain on the search list")
            try identity.onSearchList { try Resigner.resign(app: app, patchedBinaries: nested) }
            return
        } catch {
            print("[resign] still failed: \(error.localizedDescription)")
        }
        print("[resign] falling back to ad-hoc (privacy grants will have to be given again after every patch)")
        Resigner.identity = nil
        try Resigner.resign(app: app, patchedBinaries: nested)
    }

    /// `designated => …` of the bundle, nil when unreadable.
    static func designatedRequirement(of app: URL) -> String? {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/codesign")
        p.arguments = ["-d", "-r-", app.path]
        let pipe = Pipe()
        p.standardOutput = pipe; p.standardError = pipe
        guard (try? p.run()) != nil else { return nil }
        let out = String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        p.waitUntilExit()
        return out.split(separator: "\n").first { $0.contains("designated =>") }
            .map { String($0[$0.range(of: "designated =>")!.upperBound...]).trimmingCharacters(in: .whitespaces) }
    }

    /// Privacy services whose grants are bound to the signature and that WeChat uses.
    static let signatureBoundServices = ["ScreenCapture", "Microphone", "Camera"]

    /// The signature identity just changed, so every existing grant for WeChat now refers to code
    /// that no longer exists: System Settings keeps showing the switch ON while macOS denies
    /// (WeChatUnrevoke #13, "录屏权限未开启"). Clearing those dead entries lets WeChat ask again
    /// and the new grant is recorded against the current identity. Best-effort.
    /// `applicationFolders` and `clear` are parameters for the tests only.
    static func resetPrivacyGrants(app: URL,
                                   applicationFolders: [URL] = Command.applicationFolders(),
                                   clear: (_ service: String, _ bundleID: String) -> Bool = Command.clearGrant) {
        // Tests and experiments on a copy share the real WeChat's bundle id; don't touch its grants.
        if ProcessInfo.processInfo.environment["WECHATTWEAK_KEEP_PRIVACY_GRANTS"] == "1" {
            print("[resign] signature identity changed (privacy entries left alone: WECHATTWEAK_KEEP_PRIVACY_GRANTS=1)")
            return
        }
        guard let bundleID = Bundle(url: app)?.bundleIdentifier else { return }
        if let installed = installedOriginal(ofCopy: app, bundleID: bundleID, in: applicationFolders) {
            print("[resign] signature identity changed, but this is a copy: the privacy entries belong to the installed \(installed.path) and are left alone")
            return
        }
        let cleared = signatureBoundServices.filter { clear($0, bundleID) }
        print("[resign] signature identity changed: cleared WeChat's old \(cleared.isEmpty ? "(none could be cleared)" : cleared.joined(separator: " / ")) permission entries;")
        print("[resign] macOS will ask again the first time WeChat records the screen or uses the mic/camera.")
    }

    static func clearGrant(service: String, bundleID: String) -> Bool {
        var ok = false
        if getuid() == 0, let user = LocalIdentity.realUser() {
            // Microphone/Camera live in the user's own TCC database: reset as that user.
            ok = LocalIdentity.capture("/usr/bin/sudo", ["-n", "-u", user.name, "/usr/bin/tccutil", "reset", service, bundleID]).status == 0
        }
        if LocalIdentity.capture("/usr/bin/tccutil", ["reset", service, bundleID]).status == 0 { ok = true }
        return ok
    }

    /// Where installed apps live: for everyone, and for the person this run acts for.
    static func applicationFolders() -> [URL] {
        let home = LocalIdentity.realUser()?.home ?? FileManager.default.homeDirectoryForCurrentUser
        return [URL(fileURLWithPath: "/Applications", isDirectory: true),
                home.appendingPathComponent("Applications", isDirectory: true)]
    }

    /// The installed app `app` is a copy of, nil when `app` is the one in use. tccutil only knows
    /// bundle ids, so a reset for a copy takes the grants of the installed app with the same id.
    /// An app outside the Applications folders is a copy only if they hold another one with its
    /// id: someone who keeps their only WeChat on an external disk still needs the reset.
    /// Compared by file, not by path: links, letter case and /System/Volumes/Data make several
    /// spellings of one place.
    static func installedOriginal(ofCopy app: URL, bundleID: String, in applicationFolders: [URL]) -> URL? {
        func file(_ path: String) -> [UInt64]? {
            var st = stat()
            return stat(path, &st) == 0 ? [UInt64(bitPattern: Int64(st.st_dev)), st.st_ino] : nil
        }
        let roots = applicationFolders.compactMap { file($0.path) }
        var folder = app.resolvingSymlinksInPath().path as NSString
        while folder.length > 1 {
            folder = folder.deletingLastPathComponent as NSString
            if let id = file(folder as String), roots.contains(id) { return nil }
        }
        let own = file(app.path)
        return applicationFolders
            .flatMap { (try? FileManager.default.contentsOfDirectory(at: $0, includingPropertiesForKeys: nil)) ?? [] }
            .first { $0.pathExtension.lowercased() == "app" && Clone.bundleID(of: $0) == bundleID && file($0.path) != own }
    }

}
