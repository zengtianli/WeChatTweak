import XCTest
@testable import WeChatTweak

/// WeChatTweak #10 / WeChatUnrevoke #16: the App Store edition of WeChat belongs to root. Asking for
/// an administrator makes the write come from a system process, which the "App Management" grant given
/// to WeChatUnrevoke does not cover. Such a bundle is patched as a copy that is swapped in instead.
///
/// A bundle this user cannot write is stood in for by read-only permissions, which the file system
/// enforces the same way; `tools/verify/root-owned.sh` runs the built CLI on really root-owned files.
final class ReplacementTests: XCTestCase {
    private var base: URL!
    private var apps: URL { base.appendingPathComponent("Applications", isDirectory: true) }
    private var app: URL { apps.appendingPathComponent("WeChat.app", isDirectory: true) }
    private let fm = FileManager.default
    private let silentAt = 0x800, keeptipAt = 0x810
    private let deadPID: pid_t = 99_999_999

    override func setUpWithError() throws {
        base = fm.temporaryDirectory.appendingPathComponent("wt-replace-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: apps, withIntermediateDirectories: true)
        setenv("WECHATTWEAK_SIGNING_DIR", base.appendingPathComponent("signing").path, 1)
        setenv("WECHATTWEAK_KEEP_PRIVACY_GRANTS", "1", 1)
    }

    override func tearDownWithError() throws {
        unsetenv("WECHATTWEAK_SIGNING_DIR")
        unsetenv("WECHATTWEAK_KEEP_PRIVACY_GRANTS")
        Resigner.identity = nil
        _ = LocalIdentity.capture("/usr/bin/chflags", ["-R", "nouchg", base.path])
        _ = LocalIdentity.capture("/bin/chmod", ["-R", "u+w", base.path])
        try? fm.removeItem(at: base)
    }

    // MARK: fixture

    /// An App Store shaped WeChat: receipt, App Store attribute, sandbox entitlements, a signed
    /// wechat.dylib with two patch points in its padding. `readOnly` = this user cannot write it.
    @discardableResult
    private func makeWeChat(at url: URL? = nil, build: String = "999999", bundleID: String = Clone.originalBundleID, readOnly: Bool = true) throws -> URL {
        let app = url ?? self.app
        for dir in ["Contents/MacOS", "Contents/Resources", "Contents/_MASReceipt"] {
            try fm.createDirectory(at: app.appendingPathComponent(dir), withIntermediateDirectories: true)
        }
        let dylib = app.appendingPathComponent(Command.dylibBinary)
        XCTAssertEqual(LocalIdentity.capture("/usr/bin/lipo", ["/usr/bin/true", "-thin", "arm64e", "-output", dylib.path]).status, 0)
        try fm.copyItem(atPath: "/usr/bin/true", toPath: app.appendingPathComponent(Command.defaultBinary).path)
        try write(["CFBundleExecutable": "WeChat", "CFBundleIdentifier": bundleID, "CFBundleVersion": build, "CFBundlePackageType": "APPL"],
                  to: app.appendingPathComponent("Contents/Info.plist"))
        try Data("receipt".utf8).write(to: app.appendingPathComponent("Contents/_MASReceipt/receipt"))
        let ents = base.appendingPathComponent("entitlements.plist")
        try write(["com.apple.security.app-sandbox": true, "com.apple.application-identifier": "5A4RE8SF68.com.tencent.xinWeChat",
                   "com.apple.developer.team-identifier": "5A4RE8SF68"], to: ents)
        try tool("/usr/bin/codesign", ["--force", "--sign", "-", dylib.path])
        try tool("/usr/bin/codesign", ["--force", "--sign", "-", "--identifier", bundleID, "--entitlements", ents.path, app.path])
        try tool("/usr/bin/xattr", ["-w", "com.apple.appstore.storefront", "143465", app.path])
        if readOnly { try tool("/bin/chmod", ["-R", "a-w", app.path]) }
        return app
    }

    private func write(_ dict: [String: Any], to url: URL) throws {
        try PropertyListSerialization.data(fromPropertyList: dict, format: .xml, options: 0).write(to: url)
    }

    private func tool(_ path: String, _ args: [String], file: StaticString = #filePath, line: UInt = #line) throws {
        let r = LocalIdentity.capture(path, args)
        XCTAssertEqual(r.status, 0, r.output, file: file, line: line)
    }

    private func config(build: String = "999999") throws -> Config {
        func target(_ id: String, _ at: Int) throws -> Config.Target {
            Config.Target(identifier: id, entries: [try Config.Entry(arch: .arm64, addr: MachOFixture.baseVA + UInt64(at), asmHex: "1F2003D5", expectedHex: ["00000000"])],
                          binary: Command.dylibBinary)
        }
        return Config(version: build, targets: [try target("revoke", silentAt), try target("revoke-keeptip", keeptipAt)])
    }

    private func patch(_ app: URL? = nil, variant: PatchVariant = .keeptip, environment: Replacement.Environment = .init()) async throws {
        try await Command.patchBundle(app: app ?? self.app, config: try config(), variant: variant, signing: .adhoc, hostArch: .arm64, environment: environment)
    }

    private func restore(environment: Replacement.Environment = .init()) async throws {
        try await Command.restoreBundle(app: app, config: try config(), signing: .adhoc, environment: environment)
    }

    private func word(_ at: Int, _ app: URL? = nil) throws -> UInt32 {
        try MachOFixture.word(at: at, in: (app ?? self.app).appendingPathComponent(Command.dylibBinary))
    }
    private let patched = MachOFixture.word("1F2003D5")

    private func inode(_ url: URL) -> UInt64 {
        var st = stat()
        return lstat(url.path, &st) == 0 ? UInt64(st.st_ino) : 0
    }

    private func listing() throws -> [String] { try fm.contentsOfDirectory(atPath: apps.path).sorted() }

    /// Path → mode + bytes of everything in the bundle.
    private func tree(_ url: URL) throws -> [String: String] {
        var out: [String: String] = [:]
        for name in try fm.subpathsOfDirectory(atPath: url.path) {
            let item = url.appendingPathComponent(name)
            var st = stat()
            lstat(item.path, &st)
            out[name] = "\(String(st.st_mode, radix: 8)) \((try? Data(contentsOf: item))?.base64EncodedString() ?? "dir")"
        }
        return out
    }

    /// The bundle in place is exchanged for another one behind the engine's back.
    private func appStoreInstalls(_ newer: URL) throws {
        try tool("/bin/chmod", ["u+w", app.path])   // a directory one cannot write cannot leave its folder
        try fm.moveItem(at: app, to: base.appendingPathComponent("old.app"))
        try fm.moveItem(at: newer, to: app)
    }

    private func assertSignatureOK(_ url: URL, file: StaticString = #filePath, line: UInt = #line) {
        let r = LocalIdentity.capture("/usr/bin/codesign", ["--verify", "--deep", "--strict", url.path])
        XCTAssertEqual(r.status, 0, r.output, file: file, line: line)
    }

    private func method(_ app: URL? = nil) -> WriteMethod {
        Replacement.method(app: app ?? self.app, report: WriteAccess.inspect(app: app ?? self.app))
    }

    private func expectError(_ body: () async throws -> Void, file: StaticString = #filePath, line: UInt = #line, _ check: (Error) -> Void) async {
        do { try await body(); XCTFail("must fail", file: file, line: line) } catch { check(error) }
    }

    /// Nothing happened: the very same bundle is in place, and nothing was left beside it.
    private func assertUntouched(_ before: [String: String], inode id: UInt64, file: StaticString = #filePath, line: UInt = #line) throws {
        XCTAssertEqual(try listing(), ["WeChat.app"], file: file, line: line)
        XCTAssertEqual(inode(app), id, file: file, line: line)
        XCTAssertEqual(try tree(app), before, file: file, line: line)
    }

    // MARK: which way a write goes

    func testWritableBundleIsPatchedInPlace() async throws {
        try makeWeChat(readOnly: false)
        XCTAssertEqual(method(), .inPlace)
        let id = inode(app)
        try await patch()
        XCTAssertEqual(try word(keeptipAt), patched)
        XCTAssertEqual(inode(app), id)
        try await restore()
        XCTAssertEqual(try word(keeptipAt), 0)
        XCTAssertEqual(inode(app), id)
        XCTAssertEqual(try listing(), ["WeChat.app"])
    }

    func testMethodFollowsWhatThisUserCanDo() throws {
        try makeWeChat()
        XCTAssertEqual(method(), .replace)
        // No write access to the folder either (a non-administrator account): nothing can be swapped in.
        try tool("/bin/chmod", ["a-w", apps.path])
        XCTAssertEqual(method(), .administrator)
        try tool("/bin/chmod", ["u+w", apps.path])
        // A lock stops the swap as well; it keeps its own diagnosis.
        try tool("/usr/bin/chflags", ["uchg", app.path])
        XCTAssertEqual(method(), .administrator)
        try tool("/usr/bin/chflags", ["nouchg", app.path])
        // Write access granted by an ACL is write access: such a bundle was always patched in place.
        try tool("/bin/chmod", ["-R", "+a", "user:\(NSUserName()) allow write,append,add_file,add_subdirectory,delete_child,writeattr,writeextattr", app.path])
        XCTAssertEqual(method(), .inPlace)
    }

    // MARK: patch and restore

    func testPatchSwapsInACopyAndKeepsTheOriginal() async throws {
        try makeWeChat()
        let before = try tree(app), id = inode(app)
        try await patch()

        XCTAssertEqual(try word(keeptipAt), patched)
        XCTAssertEqual(try word(silentAt), 0)
        assertSignatureOK(app)
        XCTAssertEqual(method(), .inPlace, "the copy belongs to this user: later runs write it directly")
        XCTAssertTrue(Command.isAppStoreInstall(app: app))
        XCTAssertEqual(LocalIdentity.capture("/usr/bin/xattr", [app.path]).output.trimmingCharacters(in: .whitespacesAndNewlines), "com.apple.appstore.storefront",
                       "App Store attributes stay, and no marker of ours is left")
        let ents = try XCTUnwrap(Doctor.entitlementKeys(at: app))
        XCTAssertFalse(ents.contains("com.apple.developer.team-identifier"), "restricted entitlements still go")
        XCTAssertTrue(ents.contains("com.apple.security.app-sandbox"))

        XCTAssertEqual(try listing(), ["WeChat-999999-before-wechattweak", "WeChat.app"], "the kept original must not look like a second app")
        let kept = try XCTUnwrap(Replacement.kept(beside: app).first)
        XCTAssertEqual(kept.build, "999999")
        XCTAssertEqual(inode(kept.url), id)
        XCTAssertEqual(try tree(kept.url), before)
    }

    func testRestorePutsTheVeryOriginalBack() async throws {
        try makeWeChat()
        let before = try tree(app), id = inode(app)
        try await patch()
        try await patch(variant: .silent)   // switching later writes the copy in place
        XCTAssertEqual(try word(silentAt), patched)
        XCTAssertEqual(try listing().count, 2)
        try await restore()
        try assertUntouched(before, inode: id)
    }

    func testRestoreWithoutTheKeptOriginalWritesTheBytesBack() async throws {
        try makeWeChat()
        try await patch()
        let kept = try XCTUnwrap(Replacement.kept(beside: app).first).url
        try tool("/bin/chmod", ["-R", "u+w", kept.path])
        try fm.removeItem(at: kept)
        try await restore()
        XCTAssertEqual(try word(keeptipAt), 0)
        assertSignatureOK(app)
        XCTAssertEqual(try listing(), ["WeChat.app"])
    }

    /// The user moved on to the website edition: what is left of the App Store one is not its original.
    func testRestoreOfTheWebsiteEditionIgnoresAKeptAppStoreBundle() async throws {
        try makeWeChat()
        try await patch()
        try fm.removeItem(at: app)
        try makeWeChat(readOnly: false)
        try fm.removeItem(at: app.appendingPathComponent("Contents/_MASReceipt"))
        let id = inode(app)
        try await patch()
        try await restore()
        XCTAssertEqual(inode(app), id)
        XCTAssertFalse(Command.isAppStoreInstall(app: app))
        XCTAssertEqual(try word(keeptipAt), 0)
    }

    /// What was replaced had itself been patched (by an earlier sudo run): it is not "the original",
    /// so restore must not put it back and call that stock.
    func testRestoreDoesNotPutBackAPatchedBundle() async throws {
        try makeWeChat(readOnly: false)
        try await patch(variant: .silent)
        try tool("/bin/chmod", ["-R", "a-w", app.path])
        try await patch(variant: .keeptip)
        XCTAssertEqual(Replacement.kept(beside: app).count, 1)
        let id = inode(app)
        try await restore()
        XCTAssertEqual(inode(app), id)
        XCTAssertEqual(try word(silentAt), 0)
        XCTAssertEqual(try word(keeptipAt), 0)
        assertSignatureOK(app)
    }

    /// Restoring a bundle this user cannot write goes the same way; one that is stock already is left alone.
    func testRestoreOfAReadOnlyBundle() async throws {
        try makeWeChat(readOnly: false)
        try await patch()
        try tool("/bin/chmod", ["-R", "a-w", app.path])
        try await restore()
        XCTAssertEqual(try word(keeptipAt), 0)
        assertSignatureOK(app)

        for name in try listing() where name != "WeChat.app" {
            try tool("/bin/chmod", ["-R", "u+w", apps.appendingPathComponent(name).path])
            try fm.removeItem(at: apps.appendingPathComponent(name))
        }
        try tool("/bin/chmod", ["-R", "a-w", app.path])
        let before = try tree(app), id = inode(app)
        try await restore()
        try assertUntouched(before, inode: id)
    }

    /// WeChat was updated since: the kept one is an older WeChat, useless for restore.
    func testOriginalOfAnOlderBuildIsNotPutBackAndGoesAwayWhenPossible() async throws {
        let old = try makeWeChat(at: apps.appendingPathComponent("WeChat-111-before-wechattweak"), build: "111", readOnly: false)
        try makeWeChat()
        try await patch()
        XCTAssertFalse(fm.fileExists(atPath: old.path))
        XCTAssertEqual(Replacement.kept(beside: app).map(\.build), ["999999"])
    }

    /// One that this user cannot delete (root's, in real life) stays whole, and doctor tells them apart.
    func testOutdatedOriginalThatCannotBeDeletedStaysWhole() async throws {
        let old = try makeWeChat(at: apps.appendingPathComponent("WeChat-111-before-wechattweak"), build: "111")
        let before = try tree(old)
        try makeWeChat()
        try await patch()
        XCTAssertEqual(try tree(old), before)
        let status = try await doctor()
        let kept = try XCTUnwrap(status["kept_originals"] as? [[String: Any]])
        XCTAssertEqual(kept.map { $0["build"] as? String }, ["111", "999999"])
        XCTAssertEqual(kept.map { $0["matches_installed"] as? Bool }, [false, true])
    }

    // MARK: nothing may leave the user without WeChat

    func testFailureWhilePatchingTheCopyChangesNothing() async throws {
        try makeWeChat()
        let before = try tree(app), id = inode(app)
        struct Boom: Error {}
        await expectError({ _ = try await Replacement.run(app: self.app) { _ in throw Boom() } }) { XCTAssertTrue($0 is Boom, "\($0)") }
        try assertUntouched(before, inode: id)
    }

    func testRefusedSwapChangesNothingAndNamesAppManagement() async throws {
        try makeWeChat()
        let before = try tree(app), id = inode(app)
        var env = Replacement.Environment()
        env.exchange = { _, _ in throw NSError(domain: NSPOSIXErrorDomain, code: Int(EPERM)) }
        await expectError({ try await self.patch(environment: env) }) {
            XCTAssertEqual(Replacement.refusalLines($0, app: self.app).first, "Write blocked: appManagement",
                           "an administrator password would not help here")
        }
        try assertUntouched(before, inode: id)
    }

    /// The App Store finished an update while the copy was being signed: the newer WeChat stays.
    func testBundleReplacedMeanwhileIsNotOverwritten() async throws {
        try makeWeChat()
        let newer = try makeWeChat(at: base.appendingPathComponent("newer.app"), build: "1000000", readOnly: false)
        let id = inode(newer)
        await expectError({ _ = try await Replacement.run(app: self.app) { _ in try self.appStoreInstalls(newer) } }) {
            guard case Replacement.Error.changedMeanwhile = $0 else { return XCTFail("\($0)") }
        }
        XCTAssertEqual(inode(app), id)
        XCTAssertEqual(try listing(), ["WeChat.app"])
    }

    /// Same, but in the instant before the swap: what came out is not what was copied → swapped back.
    func testSwapOfTheWrongBundleIsUndone() async throws {
        try makeWeChat()
        let newer = try makeWeChat(at: base.appendingPathComponent("newer.app"), build: "1000000", readOnly: false)
        let id = inode(newer), real = Replacement.Environment().exchange
        var env = Replacement.Environment(), swaps = 0
        env.exchange = { a, b in
            if swaps == 0 { try self.appStoreInstalls(newer) }
            swaps += 1
            try real(a, b)
        }
        await expectError({ try await self.patch(environment: env) }) {
            guard case Replacement.Error.changedMeanwhile = $0 else { return XCTFail("\($0)") }
        }
        XCTAssertEqual(swaps, 2)
        XCTAssertEqual(inode(app), id)
        XCTAssertEqual(try listing(), ["WeChat.app"])
    }

    func testRefusalsBeforeAnythingIsWritten() async throws {
        try makeWeChat()
        let before = try tree(app), id = inode(app)
        var env = Replacement.Environment()
        env.freeBytes = { _ in 1000 }
        await expectError({ try await self.patch(environment: env) }) {
            guard case let Replacement.Error.notEnoughSpace(needed, free) = $0 else { return XCTFail("\($0)") }
            XCTAssertEqual(free, 1000)
            XCTAssertGreaterThan(needed, 1000)
        }
        try assertUntouched(before, inode: id)

        // Opened again while the copy was being signed.
        env = .init()
        var asked = 0
        env.isRunning = { _ in asked += 1; return asked > 1 }
        await expectError({ try await self.patch(environment: env) }) {
            guard case Tweak.Error.appRunning = $0 else { return XCTFail("\($0)") }
        }
        try assertUntouched(before, inode: id)
    }

    func testSomethingElseIsNeverReplaced() async throws {
        let other = try makeWeChat(at: apps.appendingPathComponent("Other.app"), bundleID: "com.example.other")
        let before = try tree(other)
        await expectError({ try await self.patch(other) }) {
            guard case let Replacement.Error.notWeChat(_, id) = $0 else { return XCTFail("\($0)") }
            XCTAssertEqual(id, "com.example.other")
        }
        XCTAssertEqual(try tree(other), before)
        XCTAssertEqual(try listing(), ["Other.app"])
    }

    /// A run killed half-way: its unfinished copy is removed by the next one, the work of a run that is
    /// still going is not touched.
    func testUnfinishedCopyOfAKilledRunIsRemoved() async throws {
        try makeWeChat()
        let half = try makeWeChat(at: apps.appendingPathComponent("\(Replacement.workPrefix)\(deadPID)-half.app"), readOnly: false)
        let busy = try makeWeChat(at: apps.appendingPathComponent("\(Replacement.workPrefix)\(getpid())-busy.app"), readOnly: false)
        try await patch()
        XCTAssertFalse(fm.fileExists(atPath: half.path))
        XCTAssertTrue(fm.fileExists(atPath: busy.path))
    }

    /// Killed in the instant between naming the finished copy and swapping it in: that copy sits under
    /// the name of an original. It is never put back as one, and goes away.
    func testPatchedCopyUnderAKeptNameIsNotTakenForTheOriginal() async throws {
        let copy = try makeWeChat(at: apps.appendingPathComponent("WeChat-999999-before-wechattweak"), readOnly: false)
        _ = try Command.patchFeatures(app: copy, config: try config(), variant: .keeptip, hostArch: .arm64)
        try makeWeChat()
        let before = try tree(app), id = inode(app)
        try await patch()
        XCTAssertEqual(try listing(), ["WeChat-999999-before-wechattweak-2", "WeChat.app"])
        try await restore()
        try assertUntouched(before, inode: id)
    }

    // MARK: what doctor says

    private func doctor() async throws -> [String: Any] {
        let report = try await Doctor.run(app: app, configs: [try config()], hostArch: .arm64)
        return try XCTUnwrap(JSONSerialization.jsonObject(with: Data(try report.json().utf8)) as? [String: Any])
    }

    /// `writable: false` / `needsAdmin` is what sends a GUI, released ones included, to the password dialog.
    func testDoctorAsksForNoAdministratorWhenTheBundleCanBeReplaced() async throws {
        try makeWeChat()
        var d = try await doctor()
        XCTAssertEqual(d["writable"] as? Bool, true)
        XCTAssertEqual(d["write_blockers"] as? [String], [])
        XCTAssertEqual(d["write_method"] as? String, "replace")
        XCTAssertFalse((d["write_access"] as? [Any] ?? []).isEmpty, "who owns what stays visible")
        XCTAssertEqual(d["next_command"] as? String, "wechattweak patch --variant keeptip")
        XCTAssertEqual((d["kept_originals"] as? [Any])?.count, 0)

        try await patch()
        d = try await doctor()
        XCTAssertEqual(d["write_method"] as? String, "inPlace")
        let kept = try XCTUnwrap((d["kept_originals"] as? [[String: Any]])?.first)
        XCTAssertEqual(kept["build"] as? String, "999999")
        XCTAssertEqual(kept["matches_installed"] as? Bool, true)
        XCTAssertEqual((kept["path"] as? String).map { URL(fileURLWithPath: $0).lastPathComponent }, "WeChat-999999-before-wechattweak")
    }

    func testDoctorStillAsksForAnAdministratorWhenNothingElseWorks() async throws {
        try makeWeChat()
        try tool("/bin/chmod", ["a-w", apps.path])
        let d = try await doctor()
        XCTAssertEqual(d["writable"] as? Bool, false)
        XCTAssertEqual(d["write_blockers"] as? [String], ["needsAdmin"])
        XCTAssertEqual(d["write_method"] as? String, "administrator")
        XCTAssertEqual(d["next_command"] as? String, "sudo wechattweak patch --variant keeptip")
        try tool("/bin/chmod", ["u+w", apps.path])
    }
}
