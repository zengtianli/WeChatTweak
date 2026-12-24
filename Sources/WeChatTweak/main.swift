//
//  main.swift
//
//  Created by Sunny Young.
//

import Foundation
import Dispatch
import ArgumentParser

/// Which anti-revoke behaviour to apply.
/// - silent: neutralise the revoke XML parser entirely — message stays, no tip. (default, WeChat 4.x current release behaviour)
/// - keeptip: let the parser run (tip renders) but zero out `newmsgid` so the downstream
///            delete-by-id finds nothing — message stays AND the recall tip still shows.
/// How the patched bundle is re-signed. See LocalIdentity.swift.
enum SigningMode: String, ExpressibleByArgument {
    case local
    case adhoc
}

enum PatchVariant: String, ExpressibleByArgument {
    case silent
    case keeptip
}

// MARK: Versions
extension Tweak {
    struct Versions: AsyncParsableCommand {
        static let configuration = CommandConfiguration(abstract: "List all supported WeChat versions")

        @OptionGroup
        var options: Tweak.Options

        mutating func run() async throws {
            print("------ Current version ------")
            print(try await Command.version(app: options.app) ?? "unknown")
            print("------ Supported versions ------")
            try await Config.load(url: options.config).forEach({ print($0.version) })
            Darwin.exit(EXIT_SUCCESS)
        }
    }
}

// MARK: Patch
extension Tweak {
    struct Patch: AsyncParsableCommand {
        static let configuration = CommandConfiguration(abstract: "Patch WeChat.app")

        @OptionGroup
        var options: Tweak.Options

        @Option(
            name: .shortAndLong,
            help: "Anti-revoke variant: silent (keep message, no tip) | keeptip (keep message + still show the recall tip). keeptip needs a revoke-keeptip target in config.json, or --auto-locate to derive it."
        )
        var variant: PatchVariant = .silent

        @Flag(
            help: "If this build has no curated revoke-keeptip target, locate the patch point by scanning the binary for the revoke code signature instead of failing. The derived address still goes through the expected-byte check before any write."
        )
        var autoLocate: Bool = false

        @Flag(
            inversion: .prefixedNo,
            help: "Also neutralise WeChat's own auto-updater (XAppUpdateManager) so the next WeChat update cannot silently replace the patched bundle. On by default and independent of anti-revoke: if this build's updater cannot be blocked, anti-revoke is still applied and the summary says why. --no-block-update keeps updates working (and the patch dies at the next update)."
        )
        var blockUpdate: Bool = true

        mutating func run() async throws {
            // Patching / re-signing a running app makes macOS kill it mid-flight (Code Signature
            // Invalid) and leaves a half-signed bundle; WeChat also takes several seconds to
            // actually exit after ⌘Q / pkill, so check rather than trust the user's timing.
            if Command.isRunning(app: options.app) {
                throw Error.appRunning
            }
            print("------ Version ------")
            let version = try await Command.version(app: options.app)
            print("WeChat version: \(version ?? "unknown")")

            print("------ Config ------")
            guard let config = (try await Config.load(url: options.config)).first(where: { $0.version == version }) else {
                throw Error.unsupportedVersion
            }
            print("Matched config: build \(config.version), targets: \(config.targets.map(\.identifier).joined(separator: ", "))")

            print("------ Patch ------")
            print("Variant: \(variant.rawValue)")
            print("Block auto-update: \(blockUpdate ? "yes" : "no (--no-block-update)")")
            // Anti-revoke and the update block are applied independently; a feature that
            // cannot be applied is listed in the summary, and the exit code stays 0 as long as
            // something was applied (`doctor` reports the exact state afterwards).
            let outcome = try Command.patchFeatures(
                app: options.app,
                config: config,
                variant: variant,
                autoLocate: autoLocate,
                blockUpdate: blockUpdate
            )
            print("Done!")

            print("------ Resign ------")
            do {
                try await Command.resign(
                    app: options.app,
                    patchedBinaries: outcome.touched,
                    signing: options.signing
                )
            } catch {
                WriteAccess.summaryLines(error, app: options.app).forEach { print($0) }
                throw error
            }
            print("Done!")

            Darwin.exit(EXIT_SUCCESS)
        }
    }

}

// MARK: Clone
extension Tweak {
    struct Clone: AsyncParsableCommand {
        static let configuration = CommandConfiguration(
            abstract: "Make a second WeChat that runs next to the first one, with its own login and chat history",
            discussion: """
                Copies WeChat.app (an APFS clone: no extra disk space), blocks the copy's built-in updater, gives it \
                its own bundle identifier and re-signs it. The source WeChat is only read and may stay open. \
                The copy inherits the source's anti-revoke state; `patch -a <copy>` changes it later. \
                Run it again after WeChat was updated to rebuild the copy from the new version — chat data \
                lives outside the bundle and is kept.
                """
        )

        @OptionGroup
        var options: Tweak.Options

        @Option(name: .long, help: "Where to put the copy.", transform: { URL(fileURLWithPath: NSString(string: $0).expandingTildeInPath) })
        var to: URL = WeChatTweak.Clone.defaultDestination()

        @Option(name: .long, help: "Bundle identifier of the copy. Each copy needs its own; it also names the copy's data directory.")
        var bundleId: String = WeChatTweak.Clone.originalBundleID + "2"

        mutating func run() async throws {
            let build = Command.buildNumber(app: options.app)
            // The config is only needed to block the updater; an App Store build has none.
            let config = Command.isAppStoreInstall(app: options.app)
                ? nil
                : (try? await Config.load(url: options.config))?.first(where: { $0.version == build })
            do {
                try await WeChatTweak.Clone.make(
                    source: options.app,
                    destination: to,
                    bundleID: bundleId,
                    config: config,
                    signing: options.signing
                )
            } catch {
                WriteAccess.summaryLines(error, app: to.deletingLastPathComponent()).forEach { print($0) }
                throw error
            }
            Darwin.exit(EXIT_SUCCESS)
        }
    }
}

// MARK: Restore
extension Tweak {
    struct Restore: AsyncParsableCommand {
        static let configuration = CommandConfiguration(abstract: "Undo the patch: write every patch point back to its original bytes, then re-sign")

        @OptionGroup
        var options: Tweak.Options

        mutating func run() async throws {
            // Same reason as patch: re-signing a running bundle gets it killed mid-flight
            // and leaves a half-signed app.
            if Command.isRunning(app: options.app) {
                throw Error.appRunning
            }
            print("------ Version ------")
            let version = try await Command.version(app: options.app)
            print("WeChat version: \(version ?? "unknown")")

            print("------ Config ------")
            guard let config = (try await Config.load(url: options.config)).first(where: { $0.version == version }) else {
                throw Error.unsupportedVersion
            }
            print("Matched config: build \(config.version), targets: \(config.targets.map(\.identifier).joined(separator: ", "))")

            var updateSkipped: String?
            do {
                let outcome = try Command.restoreFeatures(app: options.app, config: config)
                updateSkipped = outcome.updateSkipped
                print("Done!")

                print("------ Resign ------")
                try await Command.resign(app: options.app, patchedBinaries: outcome.touched, signing: options.signing)
            } catch {
                WriteAccess.summaryLines(error, app: options.app).forEach { print($0) }
                throw error
            }
            print("Done!")
            if let updateSkipped {
                print("Anti-revoke is undone, but the update block is still in place — \(updateSkipped)")
            } else {
                print("WeChat is back to stock. Its auto-updater is live again, so the next update will land normally.")
            }

            Darwin.exit(EXIT_SUCCESS)
        }
    }
}

// MARK: Doctor
extension Tweak {
    struct Doctor: AsyncParsableCommand {
        static let configuration = CommandConfiguration(abstract: "Read-only check: build, SIP, signature/entitlements, sudo need, patch state — and the exact next command for this machine")

        @OptionGroup
        var options: Tweak.Options

        @Flag(help: "Emit the same pass as a JSON object (snake_case keys) instead of prose. This is the GUI's contract — `overall` is the single verdict; never re-derive it from the text.")
        var json: Bool = false

        mutating func run() async throws {
            let configs = try await Config.load(url: options.config)
            let report = try await WeChatTweak.Doctor.run(app: options.app, configs: configs)
            print(json ? try report.json() : report.text)
            Darwin.exit(EXIT_SUCCESS)
        }
    }
}

// MARK: Tweak
struct Tweak: AsyncParsableCommand {
    enum Error: LocalizedError {
        case invalidApp
        case invalidConfig
        case invalidVersion
        case unsupportedVersion
        case appRunning

        var errorDescription: String? {
            switch self {
            case .invalidApp:
                return "Invalid app path"
            case .invalidConfig:
                return "Invalid patch config"
            case .invalidVersion:
                return "Invalid app version"
            case .unsupportedVersion:
                return "Unsupported WeChat version"
            case .appRunning:
                return "WeChat is still running — quit it completely first (⌘Q, then wait ~10 s: helper processes linger after the main one exits), then re-run patch. Check with `pgrep -fl WeChat.app/Contents/MacOS` — it must print nothing."
            }
        }
    }

    struct Options: ParsableArguments {
        @Option(
            name: .shortAndLong,
            help: "Path of WeChat.app",
            transform: {
                guard FileManager.default.fileExists(atPath: $0) else {
                    throw Error.invalidApp
                }
                return URL(fileURLWithPath: $0)
            }
        )
        var app: URL = URL(fileURLWithPath: "/Applications/WeChat.app", isDirectory: true)

        @Option(
            name: .shortAndLong,
            help: "Local path or Remote URL of config.json",
            transform: {
                if FileManager.default.fileExists(atPath: $0) {
                    return URL(fileURLWithPath: $0)
                } else {
                    guard let url = URL(string: $0) else {
                        throw Error.invalidConfig
                    }
                    return url
                }
            }
        )
        var config: URL = Options.resolveDefaultConfig()

        @Option(
            help: "How to re-sign after writing: local (this Mac's own signing identity, created once; Screen Recording / Microphone / Camera grants survive later patches and WeChat updates) | adhoc (identity changes with every patch, so those grants must be given again each time)."
        )
        var signing: SigningMode = .local

        /// Resolve the config.json to use by default.
        ///
        /// Prefer a **local** config.json so that a build you just added via
        /// `tools/locate_revoke.py --append` is picked up without having to pass `-c`.
        /// Search order: current directory, then walk up from the executable's directory
        /// (covers `.build/release/wechattweak` → repo root). Only when no local file is
        /// found do we fall back to the fork's remote master config.json (e.g. running a
        /// bare prebuilt binary outside any checkout).
        private static func resolveDefaultConfig() -> URL {
            let fm = FileManager.default
            var dirs: [URL] = [URL(fileURLWithPath: fm.currentDirectoryPath, isDirectory: true)]

            let exe = URL(fileURLWithPath: CommandLine.arguments[0]).resolvingSymlinksInPath()
            var dir = exe.deletingLastPathComponent()
            for _ in 0..<8 {
                dirs.append(dir)
                let parent = dir.deletingLastPathComponent()
                if parent.path == dir.path { break }
                dir = parent
            }

            for directory in dirs {
                let candidate = directory.appendingPathComponent("config.json")
                if fm.fileExists(atPath: candidate.path) {
                    return candidate
                }
            }
            return URL(string: "https://raw.githubusercontent.com/zengtianli/WeChatTweak/refs/heads/master/config.json")!
        }
    }

    static let configuration = CommandConfiguration(
        commandName: "wechattweak",
        abstract: "A command-line tool for tweaking WeChat.",
        subcommands: [
            Versions.self,
            Patch.self,
            Restore.self,
            Clone.self,
            Doctor.self
        ]
    )

    mutating func run() async throws {
        print(Tweak.helpMessage())
        Darwin.exit(EXIT_SUCCESS)
    }
}

Task {
    await Tweak.main()
}

Dispatch.dispatchMain()
