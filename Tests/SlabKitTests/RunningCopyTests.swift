import XCTest
@testable import SlabKit

final class LaunchModeChoiceTests: FolderTestCase {
    func testRecommendedModeByEngine() throws {
        let electron = try TargetApp(url: app("Electronish", bundleIdentifier: "com.example.e", folders: ["Contents/Frameworks/Electron Framework.framework"]))
        XCTAssertEqual(electron.recommendedLaunchMode, .clonedIdentity)
        XCTAssertNotNil(electron.launchProblem(.ownIdentity), "Chromium's helpers crash through a shortcut's links")
        XCTAssertNil(electron.launchProblem(.clonedIdentity))
        XCTAssertNil(electron.launchProblem(.originalIdentity))
        XCTAssertNil(electron.launchProblem(.launchServices))

        let fox = try TargetApp(url: app("Fox", bundleIdentifier: "org.example.fox", files: ["Contents/Resources/omni.ja"]))
        XCTAssertEqual(fox.recommendedLaunchMode, .originalIdentity)
        XCTAssertNil(fox.launchProblem(.ownIdentity))

        let native = try TargetApp(url: app("Notes", bundleIdentifier: "com.example.notes"))
        XCTAssertEqual(native.recommendedLaunchMode, .ownIdentity)
        XCTAssertNil(native.launchProblem(.ownIdentity))
        XCTAssertNil(native.launchProblem(.clonedIdentity))
    }

    /// A shortcut made while Slab took a Chromium app for a native one never opened.
    func testAShortcutThatCannotOpenGetsTheRecommendedModes() throws {
        let electron = try TargetApp(url: app("Electronish", bundleIdentifier: "com.example.e", files: ["Contents/Resources/app.asar"]))
        var broken = config(target: electron.url, targetBundleIdentifier: electron.bundleIdentifier, launchMode: .ownIdentity, dataMode: .home)
        broken.badge = Badge(text: "2")
        let repaired = try XCTUnwrap(broken.repaired(for: electron))
        XCTAssertEqual(repaired.launchMode, .clonedIdentity)
        XCTAssertEqual(repaired.dataMode, .chromiumProfile)
        XCTAssertNil(electron.launchProblem(repaired.launchMode))
        var expected = broken
        expected.launchMode = .clonedIdentity
        expected.dataMode = .chromiumProfile
        XCTAssertEqual(repaired, expected, "nothing else changes: same name, identity and data folder")

        // A data mode chosen on purpose stays.
        broken.dataMode = .shared
        XCTAssertEqual(broken.repaired(for: electron)?.dataMode, .shared)

        // Nothing to repair.
        let fine = config(target: electron.url, targetBundleIdentifier: electron.bundleIdentifier, launchMode: .clonedIdentity, dataMode: .chromiumProfile)
        XCTAssertNil(fine.repaired(for: electron))
        let native = try TargetApp(url: app("Notes", bundleIdentifier: "com.example.notes"))
        XCTAssertNil(config(target: native.url, targetBundleIdentifier: native.bundleIdentifier, launchMode: .ownIdentity, dataMode: .home).repaired(for: native))
    }

    func testURLSchemes() throws {
        let claude = try TargetApp(url: app("Claude", bundleIdentifier: TargetApp.claudeDesktopBundleIdentifier, info: [
            "CFBundleURLTypes": [["CFBundleURLName": "Claude", "CFBundleURLSchemes": ["claude"]]],
        ]))
        XCTAssertEqual(claude.urlSchemes, ["claude"])
        XCTAssertEqual(try TargetApp(url: app("Notes", bundleIdentifier: "com.example.notes")).urlSchemes, [])
    }
}

final class ProcessCommandLineTests: XCTestCase {
    /// A `KERN_PROCARGS2` buffer, followed by the "apple" strings the kernel puts after the environment.
    private func procargs(executable: String, arguments: [String], environment: [String]) -> [UInt8] {
        let argc = UInt32(arguments.count)
        var bytes: [UInt8] = [UInt8(argc & 0xFF), UInt8(argc >> 8 & 0xFF), UInt8(argc >> 16 & 0xFF), UInt8(argc >> 24)]
        bytes += Array(executable.utf8) + [0, 0, 0, 0]
        for argument in arguments { bytes += Array(argument.utf8) + [0] }
        for variable in environment { bytes += Array(variable.utf8) + [0] }
        bytes += [0] + Array("executable_path=/x".utf8) + [0, 0]
        return bytes
    }

    func testParsesArgumentsAndEnvironment() throws {
        let executable = "/Applications/Claude.app/Contents/MacOS/Claude"
        let parsed = try XCTUnwrap(ProcessCommandLine(procargs: procargs(
            executable: executable,
            arguments: [executable, "--user-data-dir=/data/UserData", "with space", ""],
            environment: ["HOME=/data/Home", "PATH=/usr/bin:/bin", "EMPTY=", "EQUALS=a=b", "HOME=/ignored"]
        )))
        XCTAssertEqual(parsed.executablePath, executable)
        XCTAssertEqual(parsed.arguments, [executable, "--user-data-dir=/data/UserData", "with space", ""])
        XCTAssertEqual(parsed.environment["HOME"], "/data/Home", "the first definition wins, as with getenv")
        XCTAssertEqual(parsed.environment["PATH"], "/usr/bin:/bin")
        XCTAssertEqual(parsed.environment["EMPTY"], "")
        XCTAssertEqual(parsed.environment["EQUALS"], "a=b")
        XCTAssertNil(parsed.environment["executable_path"], "the environment ends at the first empty string")
    }

    func testRejectsTruncatedBuffers() {
        XCTAssertNil(ProcessCommandLine(procargs: []))
        XCTAssertNil(ProcessCommandLine(procargs: [1, 0, 0]))
        let oneArgumentOfTwo: [UInt8] = [2, 0, 0, 0] + Array("/bin/x".utf8) + [0, 0] + Array("/bin/x".utf8) + [0]
        XCTAssertNil(ProcessCommandLine(procargs: oneArgumentOfTwo))
    }

    func testReadsThisProcess() throws {
        let commandLine = try XCTUnwrap(ProcessCommandLine(pid: getpid()))
        XCTAssertEqual(commandLine.arguments, CommandLine.arguments)
        XCTAssertEqual(commandLine.environment["PATH"], ProcessInfo.processInfo.environment["PATH"])
        XCTAssertNil(ProcessCommandLine(pid: -1))
    }
}

final class RunningProcessesTests: FolderTestCase {
    func testFindsThisProcessThroughASymlink() throws {
        var buffer = [CChar](repeating: 0, count: 4096)
        XCTAssertGreaterThan(proc_pidpath(getpid(), &buffer, UInt32(buffer.count)), 0)
        let executable = String(cString: buffer)
        let link = url("link-to-test-runner")
        try FileManager.default.createSymbolicLink(atPath: link.path, withDestinationPath: executable)

        let found = RunningProcesses.pids(runningAnyOf: [link.path, url("not-running").path])
        XCTAssertTrue(found[link.path]?.contains(getpid()) == true)
        XCTAssertNil(found[url("not-running").path])
        XCTAssertEqual(RunningProcesses.pids(runningAnyOf: []), [:])
    }

    func testCanonicalPathKeepsPrivate() throws {
        let folder = try folder("real")
        let link = url("link")
        try FileManager.default.createSymbolicLink(atPath: link.path, withDestinationPath: folder.path)
        let canonical = RunningProcesses.canonicalPath(link.path)
        XCTAssertTrue(canonical.hasSuffix("/real"))
        XCTAssertTrue(canonical.hasPrefix("/private/"), "temporary folders live in /private/var on macOS")
        XCTAssertEqual(RunningProcesses.canonicalPath("/no/such/file"), "/no/such/file")
    }
}

/// The app recognises a running copy by the command line the launcher gave it, so the two must agree.
final class RunningCopyTests: FolderTestCase {
    private func commandLine(for config: ShortcutConfig, target: TargetApp, realHome: URL) throws -> ProcessCommandLine {
        let plan = try LaunchPlanner.plan(
            shortcut: ShortcutBundle(url: url("\(config.name).app")), config: config, target: target,
            baseEnvironment: ["HOME": realHome.path], realHome: realHome
        )
        return ProcessCommandLine(
            executablePath: plan.executablePath,
            arguments: [plan.executablePath] + plan.arguments,
            environment: plan.environment(base: ["HOME": realHome.path])
        )
    }

    func testCopiesOfElectronApps() throws {
        let home = try folder("home")
        let target = try TargetApp(url: app("Claude", bundleIdentifier: TargetApp.claudeDesktopBundleIdentifier, folders: ["Contents/Frameworks/Electron Framework.framework"]))
        let mine = config(name: "Claude 2", target: target.url, targetBundleIdentifier: target.bundleIdentifier, launchMode: .originalIdentity)
        let other = config(name: "Claude 3", target: target.url, targetBundleIdentifier: target.bundleIdentifier, launchMode: .originalIdentity)
        let running = try commandLine(for: mine, target: target, realHome: home)
        XCTAssertTrue(mine.opened(running))
        XCTAssertFalse(other.opened(running))
        XCTAssertFalse(mine.opened(ProcessCommandLine(executablePath: target.executableURL.path, arguments: [target.executableURL.path])), "the original app itself")
    }

    func testCopiesOfFirefoxApps() throws {
        let home = try folder("home")
        let target = try TargetApp(url: app("Fox", bundleIdentifier: "org.example.fox", files: ["Contents/Resources/omni.ja"]))
        let mine = config(name: "Fox 2", target: target.url, targetBundleIdentifier: target.bundleIdentifier, launchMode: .originalIdentity, dataMode: .firefoxProfile)
        XCTAssertTrue(mine.opened(try commandLine(for: mine, target: target, realHome: home)))
        let profile = DataLayout.firefoxProfile(mine.dataURL).path
        XCTAssertFalse(mine.opened(ProcessCommandLine(executablePath: "/f", arguments: ["/f", profile, "--profile"])))
    }

    func testCopiesWithAPrivateHome() throws {
        let home = try folder("home")
        let target = try TargetApp(url: app("Notes", bundleIdentifier: "com.example.notes"))
        var mine = config(name: "Notes 2", target: target.url, targetBundleIdentifier: target.bundleIdentifier, launchMode: .originalIdentity, dataMode: .home)
        let running = try commandLine(for: mine, target: target, realHome: home)
        XCTAssertTrue(mine.opened(running))
        XCTAssertFalse(mine.opened(ProcessCommandLine(executablePath: "/n", arguments: ["/n"], environment: ["HOME": home.path])))

        mine.dataMode = .shared
        XCTAssertFalse(mine.opened(running), "without separation a copy looks like the original app")
    }
}
