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
        XCTAssertTrue(FileLinks.isDirectory(data.path + "/UserData"))
        XCTAssertTrue(FileLinks.isDirectory(data.path + "/ClaudeCode"))
        XCTAssertTrue(
            FileLinks.isRegularFile(realHome.path + "/Library/Caches/\(config.bundleIdentifier).ShipIt"),
            "Squirrel cannot stage an update over the shortcut"
        )

        let environment = plan.environment(base: ["PATH": "/usr/bin", "FOO": "old"])
        XCTAssertEqual(environment["FOO"], "bar")
        XCTAssertEqual(environment["PATH"], "/usr/bin")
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
        XCTAssertEqual(plan.kind, .exec)
        XCTAssertEqual(plan.executablePath, target.executableURL.path)
        XCTAssertEqual(plan.environmentOverrides["__CFBundleIdentifier"], TargetApp.claudeDesktopBundleIdentifier)
    }

    func testClonedIdentityRunsTheCopy() throws {
        let config = makeConfig(.clonedIdentity)
        let plan = try plan(config)
        let copy = AppClone.appURL(shortcut: shortcut, config: config, target: target)
        XCTAssertEqual(plan.kind, .exec)
        XCTAssertEqual(plan.executablePath, copy.path + "/Contents/MacOS/Claude")
        XCTAssertTrue(copy.path.hasPrefix(shortcut.clonesFolder.path + "/"))
        XCTAssertEqual(copy.lastPathComponent, "Claude 2.app", "the Dock shows the copy's file name")
        XCTAssertEqual(plan.arguments.first, "--user-data-dir=\(data.path)/UserData")
        XCTAssertEqual(plan.environmentOverrides["__CFBundleIdentifier"], TargetApp.claudeDesktopBundleIdentifier)
        XCTAssertFalse(
            FileLinks.exists(realHome.path + "/Library/Caches/\(TargetApp.claudeDesktopBundleIdentifier).ShipIt"),
            "the copy shares the original app's identifier, so its updater is left alone"
        )
    }

    func testLaunchServices() throws {
        let plan = try plan(makeConfig(.launchServices))
        XCTAssertEqual(plan.kind, .open(appPath: target.url.path))
        let arguments = plan.openArguments
        XCTAssertEqual(Array(arguments.prefix(3)), ["-n", "-a", target.url.path])
        XCTAssertTrue(arguments.contains("FOO=bar"))
        let index = try XCTUnwrap(arguments.firstIndex(of: "--args"))
        XCTAssertEqual(Array(arguments[(index + 1)...]), ["--user-data-dir=\(data.path)/UserData", "--extra", "--from-open"])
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
