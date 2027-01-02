import XCTest
@testable import WeChatTweak

/// tccutil resets by bundle id. Patching a copy of WeChat kept elsewhere used to clear the
/// Screen Recording / Microphone / Camera grants of the WeChat installed in Applications. The
/// reset itself has to stay for the installed one (WeChatUnrevoke #13). Nothing here runs tccutil.
final class PrivacyGrantsTests: XCTestCase {
    private let bundleID = "test.wechattweak.privacy"
    private let keepKey = "WECHATTWEAK_KEEP_PRIVACY_GRANTS"
    private var keepBefore: String?
    private var base: URL!
    /// Stand-ins for /Applications and ~/Applications.
    private var system: URL!
    private var personal: URL!

    override func setUpWithError() throws {
        base = FileManager.default.temporaryDirectory.appendingPathComponent("wt-privacy-\(UUID().uuidString)", isDirectory: true)
        system = base.appendingPathComponent("Applications", isDirectory: true)
        personal = base.appendingPathComponent("home/Applications", isDirectory: true)
        for folder in [system!, personal!] {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        }
        // Set in the caller's shell, it would make every case here pass without testing anything.
        keepBefore = ProcessInfo.processInfo.environment[keepKey]
        unsetenv(keepKey)
    }

    override func tearDownWithError() throws {
        if let keepBefore { setenv(keepKey, keepBefore, 1) } else { unsetenv(keepKey) }
        try? FileManager.default.removeItem(at: base)
    }

    private func makeApp(_ path: String, id: String? = nil) throws -> URL {
        let app = base.appendingPathComponent(path, isDirectory: true)
        try FileManager.default.createDirectory(at: app.appendingPathComponent("Contents"), withIntermediateDirectories: true)
        let info = ["CFBundleIdentifier": id ?? bundleID, "CFBundlePackageType": "APPL"]
        try PropertyListSerialization.data(fromPropertyList: info, format: .xml, options: 0)
            .write(to: app.appendingPathComponent("Contents/Info.plist"))
        return app
    }

    private func link(_ path: String, to target: URL) throws -> URL {
        let link = base.appendingPathComponent(path)
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: target)
        return link
    }

    /// The "service bundle-id" pairs tccutil would have been run for.
    private func resets(for app: URL) -> [String] {
        var calls: [String] = []
        Command.resetPrivacyGrants(app: app, applicationFolders: [system, personal]) { service, id in
            calls.append("\(service) \(id)")
            return true
        }
        return calls
    }

    private var everyService: [String] {
        ["ScreenCapture \(bundleID)", "Microphone \(bundleID)", "Camera \(bundleID)"]
    }

    func testCopyOfAnInstalledAppIsLeftAlone() throws {
        _ = try makeApp("Applications/WeChat.app")
        XCTAssertEqual(resets(for: try makeApp("tmp/WeChat.app")), [])
    }

    func testCopyOfAnAppInThePersonalFolderIsLeftAlone() throws {
        _ = try makeApp("home/Applications/Renamed.app")
        XCTAssertEqual(resets(for: try makeApp("tmp/WeChat.app")), [])
    }

    func testCopyReachedThroughALinkIsLeftAlone() throws {
        _ = try makeApp("Applications/WeChat.app")
        let copy = try makeApp("tmp/WeChat.app")
        XCTAssertEqual(resets(for: try link("Link.app", to: copy)), [])
    }

    func testInstalledAppIsReset() throws {
        let installed = try makeApp("Applications/WeChat.app")
        _ = try makeApp("tmp/WeChat.app")
        XCTAssertEqual(resets(for: installed), everyService)
    }

    /// Both are installed: neither is a copy of the other.
    func testInstalledInEitherFolderOrBelowIsReset() throws {
        _ = try makeApp("Applications/WeChat.app")
        XCTAssertEqual(resets(for: try makeApp("home/Applications/WeChat.app")), everyService)
        XCTAssertEqual(resets(for: try makeApp("Applications/Chat/WeChat.app")), everyService)
    }

    func testLinkToTheInstalledAppIsReset() throws {
        let installed = try makeApp("Applications/WeChat.app")
        XCTAssertEqual(resets(for: try link("Link.app", to: installed)), everyService)
    }

    func testOnlyAppKeptElsewhereIsReset() throws {
        _ = try makeApp("Applications/Other.app", id: "test.wechattweak.other")
        XCTAssertEqual(resets(for: try makeApp("Volumes/Disk/WeChat.app")), everyService)
    }

    /// WeChat on an external disk with a link to it in Applications: the same app, not another one.
    func testAppKeptElsewhereAndLinkedFromApplicationsIsReset() throws {
        let app = try makeApp("Volumes/Disk/WeChat.app")
        let linked = try link("Applications/WeChat.app", to: app)
        XCTAssertEqual(resets(for: app), everyService)
        XCTAssertEqual(resets(for: linked), everyService)
    }

    /// A folder whose name merely starts the same is not inside Applications.
    func testFolderNamedLikeApplicationsIsNotApplications() throws {
        _ = try makeApp("Applications/WeChat.app")
        XCTAssertEqual(resets(for: try makeApp("Applications-old/WeChat.app")), [])
    }

    func testEnvironmentVariableStillKeepsTheGrants() throws {
        setenv(keepKey, "1", 1)
        XCTAssertEqual(resets(for: try makeApp("Applications/WeChat.app")), [])
    }

    func testDefaultFoldersAreTheSystemAndThePersonalOne() throws {
        let home = try XCTUnwrap(LocalIdentity.realUser()).home
        XCTAssertEqual(Command.applicationFolders().map(\.path), ["/Applications", home.appendingPathComponent("Applications").path])
    }
}
