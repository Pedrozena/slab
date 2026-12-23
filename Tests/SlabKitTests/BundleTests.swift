import XCTest
@testable import SlabKit

final class TargetAppTests: FolderTestCase {
    func testEngineDetection() throws {
        let electron = try TargetApp(url: app("Electronish", bundleIdentifier: "com.example.e", folders: ["Contents/Frameworks/Electron Framework.framework"]))
        XCTAssertTrue(electron.isElectron)
        XCTAssertEqual(electron.engine, .chromium)
        XCTAssertEqual(electron.recommendedDataMode, .chromiumProfile)

        let browser = try TargetApp(url: app(
            "Browser", bundleIdentifier: "com.example.browser",
            folders: ["Contents/Frameworks/Browser Framework.framework/Versions/1.2.3/Helpers/Browser Helper (Renderer).app"]
        ))
        XCTAssertEqual(browser.engine, .chromium)

        let fox = try TargetApp(url: app("Fox", bundleIdentifier: "org.example.fox", files: ["Contents/Resources/omni.ja"]))
        XCTAssertEqual(fox.engine, .gecko)
        XCTAssertEqual(fox.recommendedDataMode, .firefoxProfile)

        let native = try TargetApp(url: app("Notes", bundleIdentifier: "com.example.notes"))
        XCTAssertEqual(native.engine, .native)
        XCTAssertEqual(native.recommendedDataMode, .home)
        XCTAssertFalse(native.isSandboxed)
        XCTAssertFalse(native.isShortcut)
    }

    /// ChatGPT is an Electron app whose framework is "Codex Framework" and whose renderer helper
    /// is "Codex (Renderer)", inside the framework.
    func testChromiumIsFoundUnderOtherNames() throws {
        let renamed = try TargetApp(url: app(
            "Renamed", bundleIdentifier: "com.example.renamed",
            folders: ["Contents/Frameworks/Codex Framework.framework/Versions/158.0.1/Helpers/Codex (Renderer).app"]
        ))
        XCTAssertEqual(renamed.engine, .chromium)
        XCTAssertFalse(renamed.isElectron)
        XCTAssertEqual(renamed.recommendedLaunchMode, .clonedIdentity)
        XCTAssertNotNil(renamed.launchProblem(.ownIdentity))

        let sealed = try TargetApp(url: app("Sealed", bundleIdentifier: "com.example.sealed", info: [
            "ElectronAsarIntegrity": ["Resources/app.asar": ["algorithm": "SHA256", "hash": "00"]],
        ]))
        XCTAssertTrue(sealed.isElectron)
        XCTAssertEqual(sealed.engine, .chromium)

        let packed = try TargetApp(url: app("Packed", bundleIdentifier: "com.example.packed", files: ["Contents/Resources/app.asar"]))
        XCTAssertTrue(packed.isElectron)
        XCTAssertEqual(packed.engine, .chromium)

        for principal in ["BrowserCrApplication", "AtomApplication"] {
            let byClass = try TargetApp(url: app("By \(principal)", bundleIdentifier: "com.example.class", info: ["NSPrincipalClass": principal]))
            XCTAssertEqual(byClass.engine, .chromium, principal)
        }

        let embedded = try TargetApp(url: app(
            "Embedded", bundleIdentifier: "com.example.embedded",
            files: ["Contents/Frameworks/Engine.framework/Versions/A/Resources/chrome_100_percent.pak"]
        ))
        XCTAssertEqual(embedded.engine, .chromium)

        // The Chromium Embedded Framework has no Versions folder.
        let flat = try TargetApp(url: app(
            "Flat", bundleIdentifier: "com.example.flat",
            files: ["Contents/Frameworks/Chromium Embedded Framework.framework/Resources/chrome_100_percent.pak"]
        ))
        XCTAssertEqual(flat.engine, .chromium)
        let flatHelpers = try TargetApp(url: app(
            "Flat Helpers", bundleIdentifier: "com.example.flathelpers",
            folders: ["Contents/Frameworks/Engine.framework/Helpers/Engine (Renderer).app"]
        ))
        XCTAssertEqual(flatHelpers.engine, .chromium)

        // Other engines carry ICU data and helper apps too.
        let flutter = try TargetApp(url: app(
            "Flutterish", bundleIdentifier: "com.example.flutter",
            info: ["NSPrincipalClass": "NSApplication"],
            files: ["Contents/Frameworks/FlutterMacOS.framework/Versions/A/Resources/icudtl.dat"],
            folders: ["Contents/Frameworks/Updater.app", "Contents/Frameworks/Other.framework/Versions/A/Helpers/Crash Reporter.app"]
        ))
        XCTAssertEqual(flutter.engine, .native)
        XCTAssertFalse(flutter.isElectron)
    }

    func testChatGPTKeepsItsFilesUnderCodex() throws {
        let chatGPT = try TargetApp(url: app("ChatGPT", bundleIdentifier: TargetApp.codexDesktopBundleIdentifier))
        XCTAssertTrue(chatGPT.isCodexDesktop)
        let own = NameMatcher(tokens: chatGPT.nameTokens)
        XCTAssertTrue(own.matches(".codex"))
        XCTAssertTrue(own.matches("Codex"))
        XCTAssertTrue(own.matches("com.openai.codex.plist"))
        XCTAssertTrue(own.matches("ChatGPT"))
        XCTAssertFalse(own.matches("Codexia"))

        let namesake = try TargetApp(url: app("ChatGPT Notes", bundleIdentifier: "com.example.notes"))
        XCTAssertFalse(namesake.isCodexDesktop)
        XCTAssertFalse(NameMatcher(tokens: namesake.nameTokens).matches(".codex"))
    }

    func testUpdaters() throws {
        let squirrel = try TargetApp(url: app("S", bundleIdentifier: "com.example.s", folders: ["Contents/Frameworks/Squirrel.framework"]))
        XCTAssertTrue(squirrel.usesSquirrel)
        XCTAssertFalse(squirrel.usesSparkle)
        let sparkle = try TargetApp(url: app("P", bundleIdentifier: "com.example.p", info: ["SUFeedURL": "https://example.com/feed.xml"]))
        XCTAssertTrue(sparkle.usesSparkle)
    }

    func testIdentity() throws {
        let claude = try TargetApp(url: app("Claude", bundleIdentifier: "com.anthropic.claudefordesktop"))
        XCTAssertTrue(claude.isClaudeDesktop)
        XCTAssertEqual(claude.displayName, "Claude")
        XCTAssertEqual(claude.executableURL.lastPathComponent, "Claude")
        XCTAssertTrue(claude.nameTokens.contains("claude"))
        XCTAssertTrue(claude.nameTokens.contains("com.anthropic.claudefordesktop"))
    }

    func testNotAnApp() {
        XCTAssertThrowsError(try TargetApp(url: url("Nothing.app"))) { error in
            XCTAssertEqual(error as? SlabError, .notAnApp(url("Nothing.app").path))
        }
    }

    func testLocateByPath() throws {
        let notes = try app("Notes", bundleIdentifier: "com.example.notes")
        XCTAssertEqual(TargetApp.locate(path: notes.path, bundleIdentifier: nil)?.standardizedFileURL, notes.standardizedFileURL)
        XCTAssertNil(TargetApp.locate(path: url("Missing.app").path, bundleIdentifier: nil))
    }

    func testLocateFollowsASymlink() throws {
        let notes = try app("Notes", bundleIdentifier: "com.example.notes")
        let link = url("Linked Notes.app")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: notes)
        XCTAssertEqual(TargetApp.locate(path: link.path, bundleIdentifier: nil)?.path, notes.resolvingSymlinksInPath().path)
    }
}

final class InfoPlistBuilderTests: FolderTestCase {
    let targetInfo: [String: Any] = [
        "CFBundleIdentifier": "com.example.app",
        "CFBundleExecutable": "Example",
        "CFBundleName": "Example",
        "CFBundleIconName": "AppIcon",
        "CFBundleIconFile": "electron.icns",
        "NSMicrophoneUsageDescription": "Microphone for calls",
        "NSCameraUsageDescription": "Camera for calls",
        "LSHasLocalizedDisplayName": true,
        "CFBundleURLTypes": [["CFBundleURLSchemes": ["example"]]],
        "CFBundleDocumentTypes": [["CFBundleTypeName": "Doc"]],
        "SUFeedURL": "https://example.com/appcast.xml",
        "LSEnvironment": ["MallocNanoZone": "0"],
        "ElectronAsarIntegrity": ["Resources/app.asar": ["algorithm": "SHA256", "hash": "abc"]],
    ]

    func testMirroredInfoGetsANewIdentity() throws {
        var config = config(target: url("Example.app"), targetBundleIdentifier: "com.example.app")
        let info = InfoPlistBuilder.mirrored(from: targetInfo, config: config)
        XCTAssertEqual(info["CFBundleIdentifier"] as? String, config.bundleIdentifier)
        XCTAssertEqual(info["CFBundleExecutable"] as? String, ShortcutBundle.launcherName)
        XCTAssertEqual(info["CFBundleDisplayName"] as? String, config.name)
        XCTAssertEqual(info["CFBundleName"] as? String, "Example", "kept: Electron names its helper apps after it")
        XCTAssertEqual(info["CFBundleIconFile"] as? String, ShortcutBundle.iconName)
        XCTAssertEqual(info["NSMicrophoneUsageDescription"] as? String, "Microphone for calls")
        XCTAssertEqual(info["NSCameraUsageDescription"] as? String, "Camera for calls")
        XCTAssertNil(info["CFBundleIconName"])
        XCTAssertNil(info["LSHasLocalizedDisplayName"])
        XCTAssertNil(info["CFBundleURLTypes"])
        XCTAssertNil(info["CFBundleDocumentTypes"])
        XCTAssertEqual(info["SUFeedURL"] as? String, "https://example.com/appcast.xml")
        XCTAssertEqual(info["SUEnableAutomaticChecks"] as? Bool, false)
        XCTAssertEqual(info["SUAutomaticallyUpdate"] as? Bool, false)
        XCTAssertNotNil(info["LSEnvironment"])
        XCTAssertNotNil(info["ElectronAsarIntegrity"])
        XCTAssertNotNil(info[ShortcutBundle.infoPlistMarkerKey])

        config.handlesLinksAndDocuments = true
        let linked = InfoPlistBuilder.mirrored(from: targetInfo, config: config)
        XCTAssertNotNil(linked["CFBundleURLTypes"])
        XCTAssertNotNil(linked["CFBundleDocumentTypes"])
    }

    func testStandaloneInfo() throws {
        let target = try TargetApp(url: app("Example", bundleIdentifier: "com.example.app", info: ["LSEnvironment": ["A": "1"]]))
        var config = config(target: target.url, targetBundleIdentifier: target.bundleIdentifier, launchMode: .originalIdentity)
        var info = InfoPlistBuilder.standalone(config: config, target: target)
        XCTAssertEqual(info["CFBundleIdentifier"] as? String, config.bundleIdentifier)
        XCTAssertEqual(info["CFBundleExecutable"] as? String, ShortcutBundle.launcherName)
        XCTAssertNotNil(info["LSEnvironment"])
        XCTAssertNil(info["LSUIElement"])

        config.launchMode = .launchServices
        info = InfoPlistBuilder.standalone(config: config, target: target)
        XCTAssertEqual(info["LSUIElement"] as? Bool, true)
    }

    func testWriteSkipsIdenticalContent() throws {
        let destination = url("Info.plist")
        XCTAssertTrue(try InfoPlistBuilder.write(targetInfo, to: destination))
        XCTAssertFalse(try InfoPlistBuilder.write(targetInfo, to: destination))
        var changed = targetInfo
        changed["CFBundleName"] = "Other"
        XCTAssertTrue(try InfoPlistBuilder.write(changed, to: destination))
    }
}

final class FileLinksTests: FolderTestCase {
    func testMirrorCreatesUpdatesAndPrunesLinks() throws {
        let source = try folder("source")
        for name in ["a", "b", "c"] { try file("source/\(name)") }
        let target = url("target")

        XCTAssertTrue(try FileLinks.mirror(source: source, into: target) { $0 != "c" })
        XCTAssertEqual(FileLinks.linkDestination(target.appendingPathComponent("a").path), source.path + "/a")
        XCTAssertTrue(FileLinks.isSymlink(target.appendingPathComponent("b").path))
        XCTAssertFalse(FileLinks.exists(target.appendingPathComponent("c").path))
        XCTAssertFalse(try FileLinks.mirror(source: source, into: target) { $0 != "c" }, "nothing to do the second time")

        // Files the app made, and links to elsewhere, are left alone.
        try file("target/mine")
        try FileManager.default.createSymbolicLink(atPath: target.appendingPathComponent("elsewhere").path, withDestinationPath: "/tmp")
        // "b" vanishes from the source, "a" is no longer wanted, "c" now is.
        try FileManager.default.removeItem(at: source.appendingPathComponent("b"))
        XCTAssertTrue(try FileLinks.mirror(source: source, into: target) { $0 != "a" })

        XCTAssertFalse(FileLinks.exists(target.appendingPathComponent("a").path))
        XCTAssertFalse(FileLinks.exists(target.appendingPathComponent("b").path))
        XCTAssertTrue(FileLinks.isSymlink(target.appendingPathComponent("c").path))
        XCTAssertTrue(FileLinks.isRegularFile(target.appendingPathComponent("mine").path))
        XCTAssertEqual(FileLinks.linkDestination(target.appendingPathComponent("elsewhere").path), "/tmp")
    }

    func testMirrorReplacesAFileWhereTheFolderShouldBe() throws {
        let source = try folder("source")
        try file("source/a")
        try file("target")
        XCTAssertTrue(try FileLinks.mirror(source: source, into: url("target")) { _ in true })
        XCTAssertTrue(FileLinks.isDirectory(url("target").path))
        XCTAssertTrue(FileLinks.isSymlink(url("target/a").path))
    }

    func testDanglingLinksExist() throws {
        try FileManager.default.createSymbolicLink(atPath: url("dangling").path, withDestinationPath: url("nowhere").path)
        XCTAssertTrue(FileLinks.exists(url("dangling").path))
        XCTAssertTrue(FileLinks.isSymlink(url("dangling").path))
        XCTAssertFalse(FileLinks.isDirectory(url("dangling").path))
    }

    func testRemoveQuarantineDoesNotFollowLinks() throws {
        let outside = try file("outside/file")
        try file("bundle/inside")
        try FileManager.default.createSymbolicLink(atPath: url("bundle/link").path, withDestinationPath: outside.deletingLastPathComponent().path)
        let value = "0083;00000000;Test;"
        for path in [outside.path, url("bundle/inside").path] {
            XCTAssertEqual(setxattr(path, "com.apple.quarantine", value, value.utf8.count, 0, 0), 0)
        }
        FileLinks.removeQuarantine(url("bundle"))
        XCTAssertEqual(getxattr(url("bundle/inside").path, "com.apple.quarantine", nil, 0, 0, 0), -1)
        XCTAssertGreaterThan(getxattr(outside.path, "com.apple.quarantine", nil, 0, 0, 0), 0, "the linked folder is not touched")
    }
}

final class BundleMirrorTests: FolderTestCase {
    func testSyncLinksTheOriginalApp() throws {
        let appURL = try app(
            "Fake", bundleIdentifier: "com.example.fake",
            info: ["CFBundleURLTypes": [["CFBundleURLSchemes": ["fake"]]]],
            files: [
                "Contents/MacOS/fake-helper",
                "Contents/Resources/app.asar",
                "Contents/Resources/en.lproj/InfoPlist.strings",
                "Contents/Resources/en.lproj/Main.strings",
                "Contents/Resources/fr.lproj/Main.strings",
                "Contents/Frameworks/Fake Framework.framework/Fake",
                "Contents/Helpers/tool",
                "Contents/_CodeSignature/CodeResources",
                "Contents/PlugIns/Share.appex/Contents/Info.plist",
            ]
        )
        let target = try TargetApp(url: appURL)
        let config = config(name: "Fake 2", target: appURL, targetBundleIdentifier: target.bundleIdentifier)
        let bundle = ShortcutBundle(url: url("Fake 2.app"))
        try file("Fake 2.app/Contents/MacOS/\(ShortcutBundle.launcherName)", "launcher")
        try file("Fake 2.app/Contents/Resources/\(ShortcutBundle.iconFileName)", "icon")
        try bundle.writeConfig(config)
        XCTAssertTrue(ShortcutBundle.isShortcut(bundle.url))

        XCTAssertTrue(try BundleMirror.sync(shortcut: bundle, config: config, target: target, registerChanges: false))

        let original = appURL.appendingPathComponent("Contents").path
        let contents = bundle.contents.path
        XCTAssertEqual(FileLinks.linkDestination(contents + "/Frameworks"), original + "/Frameworks")
        XCTAssertEqual(FileLinks.linkDestination(contents + "/Helpers"), original + "/Helpers")
        XCTAssertFalse(FileLinks.exists(contents + "/_CodeSignature"))
        XCTAssertFalse(FileLinks.exists(contents + "/PlugIns"), "app extensions would register twice")

        XCTAssertTrue(FileLinks.isRegularFile(contents + "/MacOS/\(ShortcutBundle.launcherName)"))
        XCTAssertEqual(FileLinks.linkDestination(contents + "/MacOS/Fake"), original + "/MacOS/Fake")
        XCTAssertTrue(FileLinks.isSymlink(contents + "/MacOS/fake-helper"))

        XCTAssertTrue(FileLinks.isSymlink(contents + "/Resources/app.asar"))
        XCTAssertTrue(FileLinks.isRegularFile(contents + "/Resources/\(ShortcutBundle.configFileName)"))
        XCTAssertTrue(FileLinks.isRegularFile(contents + "/Resources/\(ShortcutBundle.iconFileName)"))
        XCTAssertTrue(FileLinks.isDirectory(contents + "/Resources/en.lproj"), "rebuilt without InfoPlist.strings")
        XCTAssertFalse(FileLinks.exists(contents + "/Resources/en.lproj/InfoPlist.strings"))
        XCTAssertTrue(FileLinks.isSymlink(contents + "/Resources/en.lproj/Main.strings"))
        XCTAssertTrue(FileLinks.isSymlink(contents + "/Resources/fr.lproj"))

        let info = try plist(bundle.infoPlist)
        XCTAssertEqual(info["CFBundleIdentifier"] as? String, config.bundleIdentifier)
        XCTAssertEqual(info["CFBundleExecutable"] as? String, ShortcutBundle.launcherName)
        XCTAssertNil(info["CFBundleURLTypes"])

        XCTAssertFalse(try BundleMirror.sync(shortcut: bundle, config: config, target: target, registerChanges: false))

        // An update of the original app adds a file: the next launch links it.
        try file("Fake.app/Contents/Resources/new.bin")
        XCTAssertTrue(try BundleMirror.sync(shortcut: bundle, config: config, target: target, registerChanges: false))
        XCTAssertTrue(FileLinks.isSymlink(contents + "/Resources/new.bin"))
    }

    func testPlugInsWithOtherContentAreLinked() throws {
        let appURL = try app("Host", bundleIdentifier: "com.example.host", files: [
            "Contents/PlugIns/Share.appex/Contents/Info.plist",
            "Contents/PlugIns/Codec.bundle/Contents/Info.plist",
        ])
        let target = try TargetApp(url: appURL)
        let config = config(name: "Host 2", target: appURL, targetBundleIdentifier: target.bundleIdentifier)
        let bundle = ShortcutBundle(url: url("Host 2.app"))
        try BundleMirror.sync(shortcut: bundle, config: config, target: target, registerChanges: false)
        XCTAssertTrue(FileLinks.isSymlink(bundle.contents.appendingPathComponent("PlugIns").path))
    }
}

final class HomeMirrorTests: FolderTestCase {
    func testPrivateHomeLinksEverythingButTheAppsOwnData() throws {
        for path in [
            "home/Documents/file.txt", "home/.ssh/config", "home/.zshrc", "home/.aws/config",
            "home/.claude/settings.json", "home/.claude.json",
            "home/Library/Keychains/login.keychain-db", "home/Library/Fonts/x.ttf",
            "home/Library/Application Support/Claude/config.json", "home/Library/Application Support/Other/x",
            "home/Library/Preferences/com.anthropic.claudefordesktop.plist", "home/Library/Preferences/com.other.plist",
            "home/Library/Caches/com.anthropic.claudefordesktop/x", "home/Library/Caches/com.other/x",
        ] {
            try file(path)
        }
        let realHome = url("home")
        let privateHome = url("home/Library/Application Support/Slab/Data/Claude 2/Home")
        let matcher = NameMatcher(tokens: ["claude", "com.anthropic.claudefordesktop"])
        let mirror = HomeMirror(privateHome: privateHome, realHome: realHome, privateItems: [".aws"], ownsItem: matcher.matches)

        XCTAssertTrue(try mirror.prepare())
        let home = privateHome.path
        for linked in ["Documents", ".ssh", ".zshrc", "Library/Keychains", "Library/Fonts",
                       "Library/Application Support/Other", "Library/Preferences/com.other.plist", "Library/Caches/com.other"] {
            XCTAssertTrue(FileLinks.isSymlink(home + "/" + linked), linked)
        }
        for kept in [".claude", ".claude.json", ".aws", "Library/Application Support/Claude",
                     "Library/Preferences/com.anthropic.claudefordesktop.plist", "Library/Caches/com.anthropic.claudefordesktop"] {
            XCTAssertFalse(FileLinks.exists(home + "/" + kept), kept)
        }
        XCTAssertFalse(FileLinks.exists(home + "/Library/Application Support/Slab"), "would loop back into the private home")
        for folder in ["Library", "Library/Application Support", "Library/Preferences", "Library/Caches"] {
            XCTAssertTrue(FileLinks.isDirectory(home + "/" + folder), folder)
        }

        XCTAssertFalse(try mirror.prepare())

        // What the app writes in its private home stays there.
        try file("home/Library/Application Support/Slab/Data/Claude 2/Home/.claude.json", "{}")
        try file("home/Library/Application Support/Slab/Data/Claude 2/Home/Library/Application Support/Claude/config.json", "{}")
        XCTAssertFalse(try mirror.prepare())
        XCTAssertTrue(FileLinks.isRegularFile(home + "/.claude.json"))
        XCTAssertTrue(FileLinks.isRegularFile(home + "/Library/Application Support/Claude/config.json"))

        // Something new in the real home shows up at the next launch.
        try file("home/Projects/readme.md")
        XCTAssertTrue(try mirror.prepare())
        XCTAssertTrue(FileLinks.isSymlink(home + "/Projects"))
    }
}
