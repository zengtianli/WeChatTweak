//
//  Replacement.swift
//  WeChatTweak
//
//  Patching a WeChat this user cannot write, without an administrator.
//
//  The App Store edition belongs to root. Run as administrator (`osascript … with administrator
//  privileges`), the write is made by a system process; going by users' logs, macOS then does not count
//  it towards the app they allowed under App Management, and refuses it although that switch is on
//  (WeChatUnrevoke #16, WeChatTweak #10). But /Applications is writable for every administrator account, and swapping a
//  bundle in it needs no write access to the bundle itself. So: clone the bundle as this user, patch
//  and re-sign the clone, and swap the two names in one atomic step. At every moment there is a
//  complete WeChat.app in place.
//
//  Facts this rests on (tried on really root-owned files, `tools/verify/root-owned.sh`):
//    · Renaming a directory one cannot write is allowed only within the same folder: moving it
//      elsewhere rewrites its "..". Clone and original therefore both live next to WeChat.app.
//    · `cp -Rcp` keeps the receipt, extended attributes (App Store id included), ACLs and modes; the
//      clone belongs to this user. Modes are then opened for the owner so every file can be signed.
//    · The original still belongs to root, so this user cannot delete it. It stays beside WeChat.app
//      as `WeChat-<build>-before-wechattweak`. Without the .app suffix Spotlight sees an
//      ordinary folder without an App Store id, not a second WeChat.
//
//  `restore` swaps that original back (root-owned, Apple-signed, the very same files) and deletes the
//  patched copy. After an App Store update the bundle is root's again and the kept one is outdated:
//  the next patch says so, with the way to delete it.
//
//  Only for bundles this user cannot write. Everything else, root included, is written in place.
//

import Darwin
import Foundation

/// How a write reaches the bundle on this machine, for this user.
enum WriteMethod: String, Encodable {
    /// Directly: this user may write the files (or is root).
    case inPlace
    /// As a patched copy swapped in; no administrator needed.
    case replace
    /// Only with administrator rights, or not before another blocker is gone.
    case administrator
}

struct Replacement {
    enum Error: LocalizedError {
        case notWeChat(path: String, bundleID: String)
        case notEnoughSpace(needed: Int64, free: Int64)
        case copyFailed(String)
        case changedMeanwhile(String)
        case notUndone(path: String, original: String, reason: String)

        var errorDescription: String? {
            switch self {
            case let .notWeChat(path, bundleID):
                return "\(path) is not WeChat (bundle identifier \(bundleID.isEmpty ? "unreadable" : bundleID)). Nothing was changed."
            case let .notEnoughSpace(needed, free):
                return "Not enough disk space: patching this WeChat needs \(Replacement.readable(needed)) for a second copy of it, and \(Replacement.readable(free)) is free. Nothing was changed."
            case let .copyFailed(output):
                return "Copying WeChat failed; nothing was changed.\n\(output)"
            case let .changedMeanwhile(path):
                return "\(path) was replaced by something else while the patched copy was being prepared (an App Store update?). It was left as it is; run this again."
            case let .notUndone(path, original, reason):
                return "The swap went wrong and could not be undone (\(reason)). Your WeChat is at \(original): rename it to \(path)."
            }
        }
    }

    /// What `run` asks of the machine; replaced in tests.
    struct Environment {
        var isRunning: (URL) -> Bool = Command.isRunning(app:)
        var freeBytes: (URL) -> Int64 = Replacement.freeBytes(at:)
        var exchange: (URL, URL) throws -> Void = Replacement.exchange
    }

    /// A bundle that was replaced, kept beside the one in use.
    struct Kept {
        var url: URL
        var build: String?
    }

    // MARK: - Which way

    static func method(app: URL, report: WriteAccess.Report) -> WriteMethod {
        // An ACL may grant what the permission bits do not: ask the kernel before giving up on it.
        guard report.blockers.contains(.needsAdmin),
              report.items.contains(where: { !$0.posixWritable && access($0.path, W_OK) != 0 }) else { return .inPlace }
        // A lock, a deny entry or a read-only volume stops a swap too, and has its own fix.
        guard report.blockers == [.needsAdmin], canSwap(app) else { return .administrator }
        return .replace
    }

    /// May this user exchange `app` with a neighbour, and does the volume know how?
    private static func canSwap(_ app: URL) -> Bool {
        let app = app.resolvingSymlinksInPath()
        let folder = app.deletingLastPathComponent()
        var dir = stat(), item = stat()
        guard access(folder.path, W_OK | X_OK) == 0, lstat(folder.path, &dir) == 0, lstat(app.path, &item) == 0 else { return false }
        let me = geteuid()
        if dir.st_mode & S_ISVTX != 0, me != 0, dir.st_uid != me, item.st_uid != me { return false }
        return (try? folder.resourceValues(forKeys: [.volumeSupportsSwapRenamingKey]))?.volumeSupportsSwapRenaming == true
    }

    // MARK: - Patch a copy, swap it in

    /// Runs `edit` (patch and re-sign) on a copy of `app`, then swaps it in. Any failure leaves `app`
    /// exactly as it was. `edit` must not reset privacy grants: that is done here, after the swap.
    @discardableResult
    static func run(app: URL, environment: Environment = .init(), edit: (URL) async throws -> Void) async throws -> Kept {
        let app = app.resolvingSymlinksInPath()
        let bundleID = Clone.bundleID(of: app)
        guard bundleID == Clone.originalBundleID else { throw Error.notWeChat(path: app.path, bundleID: bundleID) }
        guard !environment.isRunning(app) else { throw Tweak.Error.appRunning }
        guard let source = FileID(app) else { throw Tweak.Error.invalidApp }
        removeUnfinishedCopies(beside: app)

        print("------ Copy ------")
        print("\(app.path) belongs to \(owner(of: app)) and this user cannot write it: preparing a patched copy, to be swapped in when it is complete.")
        let size = allocatedBytes(of: app), free = environment.freeBytes(app)
        // A clone only takes space for what patching and signing rewrite: 331 MB of 1.57 GB for build
        // 270861. Half the bundle leaves room; without cloning it is a full copy.
        let clones = (try? app.resourceValues(forKeys: [.volumeSupportsFileCloningKey]))?.volumeSupportsFileCloning == true
        let needed = clones ? size / 2 : size
        guard free >= needed else { throw Error.notEnoughSpace(needed: needed, free: free) }
        var copy = app.deletingLastPathComponent().appendingPathComponent("\(workPrefix)\(getpid())-\(UUID().uuidString.prefix(8)).app", isDirectory: true)
        var swapped = false
        defer { if !swapped { remove(copy) } }
        // -c: an APFS clone, in seconds and without taking space for unchanged files.
        let copied = LocalIdentity.capture("/bin/cp", ["-Rcp", app.path, copy.path])
        guard copied.status == 0 else { throw Error.copyFailed(copied.output) }
        let opened = LocalIdentity.capture("/bin/chmod", ["-R", "u+w", copy.path])
        guard opened.status == 0 else { throw Error.copyFailed(opened.output) }

        try await edit(copy)

        print("------ Swap ------")
        guard !environment.isRunning(app) else { throw Tweak.Error.appRunning }
        guard FileID(app) == source else { throw Error.changedMeanwhile(app.path) }
        let before = Command.designatedRequirement(of: app), after = Command.designatedRequirement(of: copy)
        // The complete copy first takes the name the original is to have; the swap then puts both in
        // place at once. Killed in between, that name holds a patched copy, never half of anything.
        let build = Command.buildNumber(app: app)
        copy = try rename(copy, toKeptNameOf: app, build: build)
        try swap(copy, into: app, expecting: source, environment)
        swapped = true   // from here on `copy` is the path of the original
        let kept = Kept(url: copy, build: build)
        if let after, after != before { Command.resetPrivacyGrants(app: app) }
        print("The patched WeChat is in place: \(app.path)")
        print("The original is kept at \(kept.url.path). `restore` puts it back. It shares most of its disk space with the patched one until WeChat is updated; from then on it takes \(readable(size)) and is no longer needed.")
        if !isDeletable(kept.url) { print("It belongs to \(owner(of: kept.url)). To delete it: \(howToDelete(kept.url))") }
        return kept
    }

    /// Exchanges `new` with `app`, makes sure that what came out is what was expected, and swaps back if not.
    private static func swap(_ new: URL, into app: URL, expecting old: FileID, _ environment: Environment) throws {
        let id = FileID(new)
        try environment.exchange(new, app)
        if FileID(app) == id, FileID(new) == old { return }
        do { try environment.exchange(new, app) } catch {
            throw Error.notUndone(path: app.path, original: new.path, reason: error.localizedDescription)
        }
        throw Error.changedMeanwhile(app.path)
    }

    /// Both paths exist before and after; there is no moment without a WeChat.app.
    static func exchange(_ a: URL, _ b: URL) throws {
        guard renamex_np(a.path, b.path, UInt32(RENAME_SWAP)) != 0 else { return }
        throw posixError(errno, "Swapping the patched copy in")
    }

    private static func posixError(_ code: Int32, _ step: String) -> NSError {
        NSError(domain: NSPOSIXErrorDomain, code: Int(code), userInfo: [
            NSLocalizedDescriptionKey: "\(step) failed, WeChat is unchanged: \(String(cString: strerror(code)))",
        ])
    }

    // MARK: - Put the original back

    /// Swaps the kept original of the installed build back in and deletes the patched copy. false when
    /// there is none that is known to be unpatched and intact; restore then writes the bytes back.
    static func putBack(app: URL, config: Config, environment: Environment = .init()) throws -> Bool {
        let app = app.resolvingSymlinksInPath()
        // Only over a copy this user owns: a bundle that cannot be deleted afterwards is not one of ours.
        guard let original = restorable(beside: app, config: config),
              method(app: app, report: WriteAccess.inspect(app: app)) == .inPlace, canSwap(app),
              Clone.bundleID(of: app) == Clone.originalBundleID, Clone.bundleID(of: original.url) == Clone.originalBundleID,
              let id = FileID(original.url), let current = FileID(app) else { return false }
        let verified = LocalIdentity.capture("/usr/bin/codesign", ["--verify", "--deep", "--strict", original.url.path])
        guard verified.status == 0 else {
            print("The WeChat kept at \(original.url.path) is damaged and is not put back:\n\(verified.output)")
            return false
        }
        guard !environment.isRunning(app) else { throw Tweak.Error.appRunning }
        guard FileID(app) == current, FileID(original.url) == id else { throw Error.changedMeanwhile(app.path) }

        print("------ Swap ------")
        let before = Command.designatedRequirement(of: app)
        try swap(original.url, into: app, expecting: current, environment)
        remove(original.url)   // now the patched copy
        if let after = Command.designatedRequirement(of: app), after != before { Command.resetPrivacyGrants(app: app) }
        print("The original WeChat is back in place, the patched copy is deleted.")
        return true
    }

    /// Every patch point holds WeChat's own bytes.
    static func isPristine(_ app: URL, config: Config) -> Bool {
        for target in config.targets {
            guard target.entries.allSatisfy({ !$0.expected.isEmpty }),
                  let points = try? Patcher.inspect(binary: app.appendingPathComponent(target.binary ?? Command.defaultBinary), entries: target.entries),
                  points.allSatisfy({ $0.current == $0.entry.expected.first }) else { return false }
        }
        // Updater points located live are in no config entry.
        guard Command.isWeChat4(config), !config.targets.contains(where: { Command.isUpdateTarget($0.identifier) }) else { return true }
        return ((try? UpdateLocator.locate(binary: app.appendingPathComponent(Command.dylibBinary))) ?? []).allSatisfy { !$0.alreadyPatched }
    }

    // MARK: - Kept originals

    private static func keptStem(_ app: URL) -> String { app.deletingPathExtension().lastPathComponent + "-" }
    private static let keptSuffix = "-before-wechattweak"

    static func kept(beside app: URL) -> [Kept] {
        let app = app.resolvingSymlinksInPath()
        return neighbours(of: app)
            .filter { $0.lastPathComponent.hasPrefix(keptStem(app)) && $0.lastPathComponent.range(of: keptSuffix + #"(-\d+)?$"#, options: .regularExpression) != nil }
            .sorted { $0.lastPathComponent < $1.lastPathComponent }
            .map { Kept(url: $0, build: Command.buildNumber(app: $0)) }
    }

    /// Renames to the first free `WeChat-<build>-before-wechattweak[-n]`.
    private static func rename(_ url: URL, toKeptNameOf app: URL, build: String?) throws -> URL {
        let name = keptStem(app) + (build ?? "unknown") + keptSuffix
        var number = 1
        while true {
            let target = app.deletingLastPathComponent().appendingPathComponent(number == 1 ? name : "\(name)-\(number)", isDirectory: true)
            if renamex_np(url.path, target.path, UInt32(RENAME_EXCL)) == 0 { return target }
            guard errno == EEXIST, number < 99 else { throw posixError(errno, "Renaming the patched copy") }
            number += 1
        }
    }

    /// The kept bundle `restore` would put back: same build and edition (App Store or website) as the
    /// installed one, and unpatched.
    private static func restorable(beside app: URL, config: Config) -> Kept? {
        let build = Command.buildNumber(app: app), appStore = Command.isAppStoreInstall(app: app)
        return kept(beside: app).last {
            $0.build == build && Command.isAppStoreInstall(app: $0.url) == appStore && isPristine($0.url, config: config)
        }
    }

    /// Every other kept bundle only takes space (an older build, a patched copy of a run that was
    /// killed, or the installed one is stock again): delete it, or say how.
    static func dropUnneeded(beside app: URL, config: Config) {
        let needed = isPristine(app, config: config) ? nil : restorable(beside: app, config: config)?.url
        for old in kept(beside: app) where old.url != needed {
            if isDeletable(old.url) { remove(old.url) }
            if FileID(old.url) == nil {
                print("Deleted an earlier WeChat (\(old.build ?? "unknown build")) that is no longer needed: \(old.url.path)")
            } else {
                print("An earlier WeChat (\(old.build ?? "unknown build"), \(readable(allocatedBytes(of: old.url)))) is no longer needed: \(old.url.path). To delete it: \(howToDelete(old.url))")
            }
        }
    }

    private static func isDeletable(_ app: URL) -> Bool { WriteAccess.inspect(app: app).blockers.isEmpty }

    private static func howToDelete(_ url: URL) -> String {
        "drag it from the Applications folder to the Trash (macOS asks for the password), or run: sudo rm -rf \(Command.q(url.path))"
    }

    static let workPrefix = ".wechattweak-work-"

    /// Copies whose run was killed before they were complete. The name carries the process id, so the
    /// work of a run that is still going is left alone.
    private static func removeUnfinishedCopies(beside app: URL) {
        for item in neighbours(of: app) where item.lastPathComponent.hasPrefix(workPrefix) {
            let pid = pid_t(item.lastPathComponent.dropFirst(workPrefix.count).prefix(while: \.isNumber)) ?? 0
            if pid > 0, kill(pid, 0) != 0, errno == ESRCH { remove(item) }
        }
    }

    // MARK: - Small things

    private struct FileID: Equatable {
        let device: dev_t, inode: ino_t
        init?(_ url: URL) {
            var st = stat()
            guard lstat(url.path, &st) == 0 else { return nil }
            (device, inode) = (st.st_dev, st.st_ino)
        }
    }

    /// Why a step of a replacement was refused, in the form the GUI reads. The permission bits were
    /// checked before starting, so "Operation not permitted" can only be macOS protecting apps.
    static func refusalLines(_ error: Swift.Error, app: URL) -> [String] {
        guard WriteAccess.isPermissionFailure(error), !isPlainDenial(error) else { return [] }
        let report = WriteAccess.Report(blockers: [.appManagement], items: [])
        return ["Write blocked: \(report.codes)"] + WriteAccess.advice(report, app: app).map { "  " + $0 }
    }

    /// EACCES: an ordinary permission (say, a file this user may not read), not App Management.
    private static func isPlainDenial(_ error: Swift.Error) -> Bool {
        var current: NSError? = error as NSError
        while let e = current {
            if e.domain == NSPOSIXErrorDomain { return e.code == Int(EACCES) }
            current = e.userInfo[NSUnderlyingErrorKey] as? NSError
        }
        return error.localizedDescription.contains("Permission denied")
    }

    private static func neighbours(of app: URL) -> [URL] {
        (try? FileManager.default.contentsOfDirectory(at: app.deletingLastPathComponent(), includingPropertiesForKeys: nil)) ?? []
    }

    private static func remove(_ url: URL) {
        if (try? FileManager.default.removeItem(at: url)) != nil { return }
        _ = LocalIdentity.capture("/usr/bin/chflags", ["-R", "nouchg,nouappnd", url.path])
        _ = LocalIdentity.capture("/bin/chmod", ["-R", "u+w", url.path])
        try? FileManager.default.removeItem(at: url)
    }

    private static func owner(of url: URL) -> String {
        (try? FileManager.default.attributesOfItem(atPath: url.path))?[.ownerAccountName] as? String ?? "another user"
    }

    static func allocatedBytes(of url: URL) -> Int64 {
        let keys: [URLResourceKey] = [.totalFileAllocatedSizeKey]
        let e = FileManager.default.enumerator(at: url, includingPropertiesForKeys: keys, options: [], errorHandler: { _, _ in true })
        var total: Int64 = 0
        while let item = e?.nextObject() as? URL {
            total += Int64((try? item.resourceValues(forKeys: Set(keys)))?.totalFileAllocatedSize ?? 0)
        }
        return total
    }

    /// Free now, or freed by macOS on demand (purgeable), whichever is more.
    static func freeBytes(at url: URL) -> Int64 {
        let values = try? url.resourceValues(forKeys: [.volumeAvailableCapacityKey, .volumeAvailableCapacityForImportantUsageKey])
        return max(Int64(values?.volumeAvailableCapacity ?? 0), values?.volumeAvailableCapacityForImportantUsage ?? 0)
    }

    static func readable(_ bytes: Int64) -> String { ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file) }
}

// MARK: - Whole runs, whichever way they go

extension Command {
    /// `patch`: write the patch points and re-sign. Anti-revoke and the update block are applied
    /// independently; a feature that cannot be applied is listed in the summary, and this succeeds as
    /// long as something was applied (`doctor` reports the exact state afterwards).
    static func patchBundle(app: URL, config: Config, variant: PatchVariant, autoLocate: Bool = false, blockUpdate: Bool = true, signing: SigningMode,
                            hostArch: Config.Arch = Command.hostArch, environment: Replacement.Environment = .init()) async throws {
        let way = try await write(app, environment) { bundle, resetGrants in
            let outcome = try Command.patchFeatures(app: bundle, config: config, variant: variant, autoLocate: autoLocate, blockUpdate: blockUpdate, hostArch: hostArch)
            print("Done!")
            print("------ Resign ------")
            try await Command.resign(app: bundle, patchedBinaries: outcome.touched, signing: signing, resetGrants: resetGrants)
            print("Done!")
        }
        if way == .replace { Replacement.dropUnneeded(beside: app, config: config) }
    }

    /// `restore`: the original bundle when it was kept, otherwise the original bytes and a new signature.
    static func restoreBundle(app: URL, config: Config, signing: SigningMode, environment: Replacement.Environment = .init()) async throws {
        do {
            if try Replacement.putBack(app: app, config: config, environment: environment) {
                return Replacement.dropUnneeded(beside: app, config: config)
            }
        } catch {
            Replacement.refusalLines(error, app: app).forEach { print($0) }
            throw error
        }
        if Replacement.method(app: app, report: WriteAccess.inspect(app: app)) == .replace, Replacement.isPristine(app, config: config) {
            return print("This WeChat carries no patch: nothing to undo.")
        }
        var updateSkipped: String?
        try await write(app, environment) { bundle, resetGrants in
            let outcome = try Command.restoreFeatures(app: bundle, config: config)
            updateSkipped = outcome.updateSkipped
            print("Done!")
            print("------ Resign ------")
            try await Command.resign(app: bundle, patchedBinaries: outcome.touched, signing: signing, resetGrants: resetGrants)
            print("Done!")
        }
        if let updateSkipped {
            print("Anti-revoke is undone, but the update block is still in place — \(updateSkipped)")
        } else {
            print("WeChat is back to stock. Its auto-updater is live again, so the next update will land normally.")
        }
        Replacement.dropUnneeded(beside: app, config: config)
    }

    /// Runs `edit` on the bundle itself, or on a copy that is then swapped in. A refused write is
    /// explained in `Write blocked:` lines before the error goes on.
    @discardableResult
    private static func write(_ app: URL, _ environment: Replacement.Environment, edit: (URL, Bool) async throws -> Void) async throws -> WriteMethod {
        let way = Replacement.method(app: app, report: WriteAccess.inspect(app: app))
        do {
            if way == .replace {
                try await Replacement.run(app: app, environment: environment) { try await edit($0, false) }
            } else {
                try await edit(app, true)
            }
        } catch {
            let lines = way == .replace ? Replacement.refusalLines(error, app: app) : WriteAccess.summaryLines(error, app: app)
            if case Error.nothingApplied = error {} else { lines.forEach { print($0) } }   // that one carries its own
            throw error
        }
        return way
    }
}
