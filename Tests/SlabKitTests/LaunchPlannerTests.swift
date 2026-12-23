import XCTest
@testable import SlabKit

final class LaunchPlannerTests: FolderTestCase {
    private var target: TargetApp!
    private var shortcut: ShortcutBundle!
    private var realHome: URL!
    private var data: URL { url("Data/Claude 2") }

    override func setUpWithError() throws {
        try super.setUpWithError()
        target = try TargetApp(url: app(
            "Claude", bundleIdentifier: TargetApp.claudeDesktopBundleIdentifier,
            info: ["LSEnvironment": ["MallocNanoZone": "0"]],
            folders: ["Contents/Frameworks/Electron Framework.framework", "Contents/Frameworks/Squirrel.framework"]
        ))
        shortcut = ShortcutBundle(url: url("Claude 2.app"))
        realHome = try folder("home")
        try folder("home/Library/Caches")
    }

    private func makeConfig(_ launchMode: LaunchMode = .ownIdentity, _ dataMode: DataMode = .chromiumProfile) -> ShortcutConfig {
        var config = config(name: "Claude 2", target: target.url, targetBundleIdentifier: target.bundleIdentifier,
                            launchMode: launchMode, dataMode: dataMode, dataPath: data.path)
        config.arguments = ["--extra"]
        config.environment = [EnvironmentVariable(name: "FOO", value: "bar")]
        return config
    }

    private func plan(_ config: ShortcutConfig, base: [String: String] = ["PATH": "/usr/bin"]) throws -> LaunchPlan {
        try LaunchPlanner.plan(
            shortcut: shortcut, config: config, target: target,
            passthrough: ["-psn_0_1234", "--from-open"], baseEnvironment: base, realHome: realHome
        )
    }

    func testOwnIdentityWithDataFolder() throws {
        let config = makeConfig()
        let plan = try plan(config)
        XCTAssertEqual(plan.kind, .exec)
        XCTAssertEqual(plan.executablePath, shortcut.macOS.appendingPathComponent("Claude").path)
        XCTAssertEqual(plan.arguments, ["--user-data-dir=\(data.path)/UserData", "--extra", "--from-open"])
        XCTAssertEqual(plan.environmentOverrides["__CFBundleIdentifier"], config.bundleIdentifier)
        XCTAssertEqual(plan.environmentOverrides["CLAUDE_CONFIG_DIR"], data.path + "/ClaudeCode")
        XCTAssertEqual(plan.environmentOverrides["MallocNanoZone"], "0", "the app's LSEnvironment is applied")
        XCTAssertEqual(plan.environmentOverrides["FOO"], "bar")
        XCTAssertNil(plan.environmentOverrides["HOME"])
        XCTAssertNil(plan.environmentOverrides["CODEX_HOME"], "only for OpenAI's app")
        XCTAssertNil(plan.environmentOverrides["CODEX_ELECTRON_USER_DATA_PATH"])
        XCTAssertTrue(FileLinks.isDirectory(data.path + "/UserData"))
        XCTAssertTrue(FileLinks.isDirectory(data.path + "/ClaudeCode"))
        XCTAssertFalse(FileLinks.exists(data.path + "/Codex"))
        XCTAssertTrue(
            FileLinks.isRegularFile(realHome.path + "/Library/Caches/\(config.bundleIdentifier).ShipIt"),
            "Squirrel cannot stage an update over the shortcut"
        )

        let environment = plan.environment(base: ["PATH": "/usr/bin", "FOO": "old"])
        XCTAssertEqual(environment["FOO"], "bar")
        XCTAssertEqual(environment["PATH"], "/usr/bin")
    }

    /// ChatGPT sets its data folder itself, whatever --user-data-dir says, unless
    /// CODEX_ELECTRON_USER_DATA_PATH names one, and keeps its account in its Codex home.
    func testChatGPTGetsItsDataFolderAndItsOwnCodexHome() throws {
        let chatGPT = try TargetApp(url: app("ChatGPT", bundleIdentifier: TargetApp.codexDesktopBundleIdentifier, files: ["Contents/Resources/app.asar"]))
        let data = url("Data/ChatGPT 2").path
        var config = config(name: "ChatGPT 2", target: chatGPT.url, targetBundleIdentifier: chatGPT.bundleIdentifier,
                            launchMode: .clonedIdentity, dataMode: .chromiumProfile, dataPath: data)
        let shortcut = ShortcutBundle(url: url("ChatGPT 2.app"))
        let plan = try LaunchPlanner.plan(shortcut: shortcut, config: config, target: chatGPT, baseEnvironment: [:], realHome: realHome)
        let copy = AppClone.appURL(shortcut: shortcut, config: config, target: chatGPT)
        XCTAssertEqual(plan.kind, .spawnCopy(fallback: copy), "exec leaves SlabLauncher responsible for ChatGPT's microphone requests")
        XCTAssertEqual(plan.executablePath, shortcut.url.path + "/Contents/MacOS/ChatGPT")
        XCTAssertEqual(plan.arguments, ["--user-data-dir=\(data)/UserData"])
        XCTAssertEqual(plan.environmentOverrides["CODEX_ELECTRON_USER_DATA_PATH"], data + "/UserData")
        XCTAssertEqual(plan.environmentOverrides["CODEX_HOME"], data + "/Codex")
        XCTAssertEqual(plan.environmentOverrides["CODEX_SPARKLE_ENABLED"], "false", "the copy inside the shortcut must not update itself")
        XCTAssertNil(plan.environmentOverrides["HOME"])
        XCTAssertTrue(FileLinks.isDirectory(data + "/UserData"))
        let permissions = try FileManager.default.attributesOfItem(atPath: data + "/Codex")[.posixPermissions] as? NSNumber
        XCTAssertEqual(permissions?.intValue, 0o700, "it holds the sign-in, as ~/.codex does")

        // A variable of the shortcut's own still wins.
        config.environment = [EnvironmentVariable(name: "CODEX_HOME", value: "/elsewhere")]
        XCTAssertEqual(try LaunchPlanner.plan(shortcut: shortcut, config: config, target: chatGPT, baseEnvironment: [:], realHome: realHome).environmentOverrides["CODEX_HOME"], "/elsewhere")

        config.environment = []
        config.dataMode = .shared
        let shared = try LaunchPlanner.plan(shortcut: shortcut, config: config, target: chatGPT, baseEnvironment: [:], realHome: realHome)
        XCTAssertEqual(shared.kind, .spawnCopy(fallback: copy))
        XCTAssertNil(shared.environmentOverrides["CODEX_HOME"], "no separation asked for")
        XCTAssertNil(shared.environmentOverrides["CODEX_ELECTRON_USER_DATA_PATH"])
        XCTAssertEqual(shared.arguments, [])
        XCTAssertEqual(shared.environmentOverrides["CODEX_SPARKLE_ENABLED"], "false", "still a copy inside the shortcut")

        // Run from its real place, it is the installed app: its update is everyone's.
        config.launchMode = .originalIdentity
        config.dataMode = .chromiumProfile
        let original = try LaunchPlanner.plan(shortcut: shortcut, config: config, target: chatGPT, baseEnvironment: [:], realHome: realHome)
        XCTAssertEqual(original.kind, .openApplication(chatGPT.url))
        XCTAssertNil(original.environmentOverrides["CODEX_SPARKLE_ENABLED"])
        XCTAssertEqual(original.environmentOverrides["CODEX_HOME"], data + "/Codex")

        // Other apps get none of this.
        let other = try TargetApp(url: app("Other", bundleIdentifier: "com.example.other", files: ["Contents/Resources/app.asar"]))
        var otherConfig = self.config(name: "Other 2", target: other.url, targetBundleIdentifier: other.bundleIdentifier,
                                      launchMode: .clonedIdentity, dataMode: .chromiumProfile, dataPath: url("Data/Other 2").path)
        otherConfig.environment = []
        let otherPlan = try LaunchPlanner.plan(shortcut: ShortcutBundle(url: url("Other 2.app")), config: otherConfig, target: other, baseEnvironment: [:], realHome: realHome)
        let otherCopy = AppClone.appURL(shortcut: ShortcutBundle(url: url("Other 2.app")), config: otherConfig, target: other)
        XCTAssertEqual(otherPlan.kind, .spawnCopy(fallback: otherCopy))
        XCTAssertTrue(otherPlan.environmentOverrides.keys.allSatisfy { !$0.hasPrefix("CODEX_") }, "\(otherPlan.environmentOverrides.keys.sorted())")
    }

    func testClaudeCodeCanBeShared() throws {
        var config = makeConfig()
        config.separateClaudeCode = false
        XCTAssertNil(try plan(config).environmentOverrides["CLAUDE_CONFIG_DIR"])
    }

    func testExistingVariablesWinOverLSEnvironment() throws {
        let plan = try plan(makeConfig(.ownIdentity, .shared), base: ["MallocNanoZone": "1"])
        XCTAssertNil(plan.environmentOverrides["MallocNanoZone"])
        XCTAssertEqual(plan.arguments, ["--extra", "--from-open"])
        XCTAssertNil(plan.environmentOverrides["CLAUDE_CONFIG_DIR"], "no separation asked for")
    }

    func testHomeFolderMode() throws {
        try file("home/.claude/settings.json")
        try file("home/Documents/a.txt")
        var config = makeConfig(.ownIdentity, .home)
        let home = data.appendingPathComponent("Home").path

        var plan = try plan(config)
        XCTAssertEqual(plan.environmentOverrides["HOME"], home)
        XCTAssertEqual(plan.environmentOverrides["CFFIXED_USER_HOME"], home)
        XCTAssertNil(plan.environmentOverrides["CLAUDE_CONFIG_DIR"], "the private home has its own ~/.claude")
        XCTAssertFalse(plan.arguments.contains { $0.hasPrefix("--user-data-dir") })
        XCTAssertTrue(FileLinks.isSymlink(home + "/Documents"))
        XCTAssertFalse(FileLinks.exists(home + "/.claude"))
        XCTAssertTrue(FileLinks.isRegularFile(home + "/Library/Caches/\(config.bundleIdentifier).ShipIt"))

        config.separateClaudeCode = false
        plan = try self.plan(config)
        XCTAssertTrue(FileLinks.isSymlink(home + "/.claude"), "shared with the original app when asked")
    }

    func testFirefoxProfile() throws {
        let plan = try plan(makeConfig(.ownIdentity, .firefoxProfile))
        XCTAssertEqual(Array(plan.arguments.prefix(3)), ["--profile", data.path + "/Profile", "--no-remote"])
    }

    func testOriginalIdentity() throws {
        let plan = try plan(makeConfig(.originalIdentity))
        XCTAssertEqual(plan.kind, .openApplication(target.url))
        XCTAssertEqual(plan.executablePath, target.executableURL.path)
        XCTAssertNil(plan.environmentOverrides["__CFBundleIdentifier"])
    }

    func testClonedIdentityRunsTheCopy() throws {
        let config = makeConfig(.clonedIdentity)
        let plan = try plan(config)
        let copy = AppClone.appURL(shortcut: shortcut, config: config, target: target)
        XCTAssertEqual(plan.kind, .spawnCopy(fallback: copy))
        XCTAssertEqual(plan.executablePath, shortcut.url.path + "/Contents/MacOS/Claude")
        XCTAssertTrue(copy.path.hasPrefix(shortcut.clonesFolder.path + "/"))
        XCTAssertEqual(copy.lastPathComponent, "Claude 2.app", "the Dock shows the copy's file name")
        XCTAssertEqual(plan.arguments, ["--user-data-dir=\(data.path)/UserData", "--extra", "--from-open"])
        XCTAssertEqual(plan.environmentOverrides["CLAUDE_CONFIG_DIR"], data.path + "/ClaudeCode")
        XCTAssertEqual(plan.environmentOverrides["FOO"], "bar")
        XCTAssertNil(plan.environmentOverrides["__CFBundleIdentifier"])
        XCTAssertFalse(
            FileLinks.exists(realHome.path + "/Library/Caches/\(TargetApp.claudeDesktopBundleIdentifier).ShipIt"),
            "the copy shares the original app's identifier, so its updater is left alone"
        )
    }

    func testBundleLaunchPreservesPrivateHomeAndFirefoxProfile() throws {
        for mode in [LaunchMode.clonedIdentity, .originalIdentity, .launchServices] {
            let config = makeConfig(mode, .home)
            let app = mode == .clonedIdentity ? AppClone.appURL(shortcut: shortcut, config: config, target: target) : target.url
            let kind: LaunchPlan.Kind = mode == .clonedIdentity ? .spawnCopy(fallback: app) : .openApplication(app)
            let home = try plan(config)
            XCTAssertEqual(home.kind, kind)
            XCTAssertEqual(home.environmentOverrides["HOME"], data.path + "/Home")
            XCTAssertEqual(home.environmentOverrides["CFFIXED_USER_HOME"], data.path + "/Home")
            let firefox = try plan(makeConfig(mode, .firefoxProfile))
            XCTAssertEqual(firefox.kind, kind)
            XCTAssertEqual(firefox.arguments, ["--profile", data.path + "/Profile", "--no-remote", "--extra", "--from-open"])
        }
    }

    func testLaunchServices() throws {
        let plan = try plan(makeConfig(.launchServices))
        XCTAssertEqual(plan.kind, .openApplication(target.url))
        XCTAssertEqual(plan.environmentOverrides["FOO"], "bar")
        XCTAssertEqual(plan.arguments, ["--user-data-dir=\(data.path)/UserData", "--extra", "--from-open"])
    }
}

final class UpdateGuardTests: FolderTestCase {
    func testBlockReplacesAStagedUpdate() throws {
        let caches = try folder("Caches")
        try file("Caches/io.example.app.ShipIt/ShipItState.plist")
        UpdateGuard.blockSquirrel(bundleIdentifier: "io.example.app", cachesFolder: caches)
        let path = caches.appendingPathComponent("io.example.app.ShipIt").path
        XCTAssertTrue(FileLinks.isRegularFile(path))
        UpdateGuard.blockSquirrel(bundleIdentifier: "io.example.app", cachesFolder: caches)
        XCTAssertTrue(FileLinks.isRegularFile(path))
        UpdateGuard.unblockSquirrel(bundleIdentifier: "io.example.app", cachesFolder: caches)
        XCTAssertFalse(FileLinks.exists(path))
    }

    func testUnblockLeavesFoldersAlone() throws {
        let caches = try folder("Caches")
        try file("Caches/io.example.app.ShipIt/state")
        UpdateGuard.unblockSquirrel(bundleIdentifier: "io.example.app", cachesFolder: caches)
        XCTAssertTrue(FileLinks.isDirectory(caches.appendingPathComponent("io.example.app.ShipIt").path))
    }
}
