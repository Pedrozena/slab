import XCTest
@testable import SlabKit

final class AppCloneTests: FolderTestCase {
    private var target: TargetApp!
    private var shortcut: ShortcutBundle!
    private var config: ShortcutConfig!

    override func setUpWithError() throws {
        try super.setUpWithError()
        target = try TargetApp(url: app(
            "Chat", bundleIdentifier: "com.example.chat", info: ["CFBundleVersion": "1.2 (3)"],
            files: ["Contents/Frameworks/Chat Helper (Renderer).app/Contents/MacOS/Chat Helper (Renderer)", "Contents/Resources/app.asar"]
        ))
        shortcut = ShortcutBundle(url: url("Shortcuts/Chat Work.app"))
        config = config(name: "Chat Work", target: target.url, targetBundleIdentifier: target.bundleIdentifier, launchMode: .clonedIdentity)
        try shortcut.writeConfig(config)
    }

    func testAnUnopenedCopyDoesNotClaimTheOriginalIdentifier() {
        let info = InfoPlistBuilder.standalone(config: config, target: target)
        XCTAssertEqual(info["CFBundleIdentifier"] as? String, config.bundleIdentifier)
    }

    func testPrepareCopiesTheWholeApp() throws {
        let copy = try AppClone.prepare(shortcut: shortcut, config: config, target: target)
        XCTAssertEqual(copy, AppClone.appURL(shortcut: shortcut, config: config, target: target))
        XCTAssertEqual(copy.lastPathComponent, "Chat Work.app")
        for path in ["Contents/Info.plist", "Contents/MacOS/Chat", "Contents/Resources/app.asar",
                     "Contents/Frameworks/Chat Helper (Renderer).app/Contents/MacOS/Chat Helper (Renderer)"] {
            XCTAssertTrue(FileLinks.isRegularFile(copy.appendingPathComponent(path).path), "\(path) is a real file, not a link")
        }
        XCTAssertEqual(
            try Data(contentsOf: copy.appendingPathComponent("Contents/Info.plist")),
            try Data(contentsOf: target.url.appendingPathComponent("Contents/Info.plist")),
            "the copy is untouched, so its signature stays valid"
        )
        XCTAssertEqual(try TargetApp(url: copy).bundleIdentifier, "com.example.chat")
        XCTAssertEqual(FileLinks.names(in: shortcut.clonesFolder).count, 1, "nothing is left of the staging folder")
        XCTAssertEqual(AppClone.executablePaths(shortcut: shortcut, executableName: "Chat"), [copy.path + "/Contents/MacOS/Chat"])
    }

    func testDockLaunchUsesThePinnedBundleAndRefreshesItsResources() throws {
        for version in ["1", "2"] {
            var info = target.info
            info["CFBundleVersion"] = version
            info["NSMicrophoneUsageDescription"] = "Voice input"
            try InfoPlistBuilder.write(info, to: target.url.appendingPathComponent("Contents/Info.plist"))
            try file("Chat.app/Contents/Resources/app.asar", version)
            target = try TargetApp(url: target.url)
            let clone = try AppClone.prepare(shortcut: shortcut, config: config, target: target)
            let plan = try LaunchPlanner.plan(shortcut: shortcut, config: config, target: target)
            let path = shortcut.macOS.appendingPathComponent("Chat").path
            XCTAssertEqual(plan.executablePath, path, "The running app must use the same bundle as the Dock shortcut")
            XCTAssertEqual(FileLinks.linkDestination(path), clone.path + "/Contents/MacOS/Chat")
            XCTAssertEqual(FileLinks.linkDestination(shortcut.contents.path + "/Frameworks"), clone.path + "/Contents/Frameworks")
            let archive = shortcut.resources.appendingPathComponent("app.asar")
            XCTAssertTrue(FileLinks.isRegularFile(archive.path), "Electron checks archives relative to the running bundle")
            XCTAssertEqual(try String(contentsOf: archive), version)
            let outer = try plist(shortcut.infoPlist)
            XCTAssertEqual(outer["CFBundleIdentifier"] as? String, target.bundleIdentifier, "Chromium helpers require the original identifier")
            XCTAssertEqual(outer["CFBundleExecutable"] as? String, ShortcutBundle.launcherName, "Dock relaunch must prepare the profile")
            XCTAssertEqual(outer["NSMicrophoneUsageDescription"] as? String, "Voice input")
            XCTAssertEqual(try shortcut.readConfig(), config)
        }
    }

    func testLauncherKeepsOneProcessAndPassesTheProfile() throws {
        try XCTSkipIf(dlsym(UnsafeMutableRawPointer(bitPattern: -2), "responsibility_spawnattrs_setdisclaim") == nil,
                      "This macOS version uses the Launch Services fallback")
        let products = Bundle(for: AppCloneTests.self).bundleURL.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: shortcut.macOS, withIntermediateDirectories: true)
        try FileManager.default.copyItem(at: products.appendingPathComponent("SlabLauncher"), to: shortcut.launcherURL)
        try InfoPlistBuilder.write(InfoPlistBuilder.standalone(config: config, target: target), to: shortcut.infoPlist)

        // The app reports its PID and profile without opening a window or contacting a service.
        try file("Chat.app/Contents/MacOS/Chat", "#!/bin/sh\necho \"$$ $1\"\n")
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: target.executableURL.path)
        let launch = Process()
        launch.executableURL = shortcut.launcherURL
        let output = Pipe()
        launch.standardOutput = output
        try launch.run()
        let report = output.fileHandleForReading.readDataToEndOfFile()
        launch.waitUntilExit()
        XCTAssertEqual(launch.terminationStatus, 0)
        XCTAssertEqual(String(decoding: report, as: UTF8.self),
                       "\(launch.processIdentifier) --user-data-dir=\(DataLayout.userData(config.dataURL).path)\n")
        // Even a copy without URL schemes must release the original app's identifier on exit.
        let deadline = Date().addingTimeInterval(5)
        while try plist(shortcut.infoPlist)["CFBundleIdentifier"] as? String != config.bundleIdentifier,
              Date() < deadline { usleep(20_000) }
        XCTAssertEqual(try plist(shortcut.infoPlist)["CFBundleIdentifier"] as? String, config.bundleIdentifier)
    }

    func testASymlinkedAppIsCopiedAndLeftAlone() throws {
        let link = url("Linked Chat.app")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: target.url)
        let linked = try TargetApp(url: XCTUnwrap(TargetApp.locate(path: link.path, bundleIdentifier: nil)))
        try shortcut.writeIcon(Data("icns".utf8) + Data([0, 0, 0, 12]) + Data("data".utf8))

        let copy = try AppClone.prepare(shortcut: shortcut, config: config, target: linked)
        XCTAssertNil(try? FileManager.default.destinationOfSymbolicLink(atPath: copy.path), "the copy is an app, not a link to the original")
        XCTAssertTrue(FinderIcon.isSet(on: copy))
        XCTAssertFalse(FinderIcon.isSet(on: target.url), "the original app is never touched")
    }

    func testPrepareKeepsACopyThatIsUpToDate() throws {
        let copy = try AppClone.prepare(shortcut: shortcut, config: config, target: target)
        let marker = copy.appendingPathComponent("Contents/marker")
        try Data("x".utf8).write(to: marker)
        try AppClone.prepare(shortcut: shortcut, config: config, target: target)
        XCTAssertTrue(FileLinks.exists(marker.path))
    }

    func testAnUpdateGetsANewCopyAndTheOldOneGoes() throws {
        let old = try AppClone.prepare(shortcut: shortcut, config: config, target: target)
        // An update: a new version in Info.plist.
        var info = target.info
        info["CFBundleVersion"] = "1.3 (1)"
        try PropertyListSerialization.data(fromPropertyList: info, format: .xml, options: 0)
            .write(to: target.url.appendingPathComponent("Contents/Info.plist"))
        let updated = try TargetApp(url: target.url)
        XCTAssertNotEqual(AppClone.stamp(for: updated), AppClone.stamp(for: target))

        let new = try AppClone.prepare(shortcut: shortcut, config: config, target: updated)
        XCTAssertNotEqual(new, old)
        XCTAssertFalse(FileLinks.exists(old.path))
        XCTAssertEqual(try TargetApp(url: new).info["CFBundleVersion"] as? String, "1.3 (1)")
        XCTAssertEqual(FileLinks.names(in: shortcut.clonesFolder), [AppClone.stamp(for: updated)])
    }

    func testStampIsAFolderName() {
        XCTAssertFalse(AppClone.stamp(for: target).contains("/"))
        XCTAssertFalse(AppClone.stamp(for: target).contains(" "))
        XCTAssertTrue(AppClone.stamp(for: target).hasPrefix("1.2--3-_"))
    }

    func testShortcutAndCopyUseTheSameFinderIcon() throws {
        let icns = Data("icns".utf8) + Data([0, 0, 0, 12]) + Data("data".utf8)
        try shortcut.writeIcon(icns)
        let copy = try AppClone.prepare(shortcut: shortcut, config: config, target: target)

        XCTAssertEqual(try Data(contentsOf: shortcut.iconURL), icns)
        for app in [shortcut.url, copy] {
            XCTAssertTrue(FinderIcon.isSet(on: app), app.path)
            let file = app.appendingPathComponent(FinderIcon.fileName)
            let fork = try Data(contentsOf: file.appendingPathComponent("..namedfork/rsrc"))
            XCTAssertEqual(fork, FinderIcon.resourceFork(icns: icns))
        }
        XCTAssertFalse(FinderIcon.isSet(on: target.url), "the original app is never touched")

        // An updater that swaps the copy for a new one takes the icon with it.
        try FileManager.default.removeItem(at: copy.appendingPathComponent(FinderIcon.fileName))
        XCTAssertFalse(FinderIcon.isSet(on: copy))
        try AppClone.prepare(shortcut: shortcut, config: config, target: target)
        XCTAssertTrue(FinderIcon.isSet(on: copy))
    }
}

final class FinderIconTests: FolderTestCase {
    private func uint32(_ data: Data, _ offset: Int) -> Int {
        data[offset..<offset + 4].reduce(0) { $0 << 8 | Int($1) }
    }

    func testResourceForkLayout() {
        let icns = Data((0..<1000).map { UInt8($0 % 251) })
        let fork = FinderIcon.resourceFork(icns: icns)
        let dataOffset = uint32(fork, 0), mapOffset = uint32(fork, 4), dataLength = uint32(fork, 8), mapLength = uint32(fork, 12)
        XCTAssertEqual(dataOffset, 256)
        XCTAssertEqual(dataLength, icns.count + 4)
        XCTAssertEqual(mapOffset, dataOffset + dataLength)
        XCTAssertEqual(fork.count, mapOffset + mapLength)
        XCTAssertEqual(uint32(fork, dataOffset), icns.count)
        XCTAssertEqual(fork[(dataOffset + 4)..<(dataOffset + 4 + icns.count)], icns)
        XCTAssertEqual(fork[mapOffset..<(mapOffset + 16)], fork[0..<16], "the map starts with a copy of the header")
        let typeList = mapOffset + 28
        XCTAssertEqual(String(decoding: fork[(typeList + 2)..<(typeList + 6)], as: UTF8.self), "icns")
        XCTAssertEqual(Array(fork[(typeList + 10)..<(typeList + 12)]), [0xBF, 0xB9], "resource id -16455")
    }

    func testSetMarksTheFolderAndHidesTheFile() throws {
        let folder = try folder("Some.app")
        XCTAssertFalse(FinderIcon.isSet(on: folder))
        try FinderIcon.set(icns: Data("first".utf8), on: folder)
        try FinderIcon.set(icns: Data("second".utf8), on: folder)
        XCTAssertTrue(FinderIcon.isSet(on: folder))

        let file = folder.appendingPathComponent(FinderIcon.fileName).path
        var fork = [UInt8](repeating: 0, count: 4096)
        let length = getxattr(file, FinderIcon.resourceFork, &fork, fork.count, 0, 0)
        XCTAssertEqual(Data(fork.prefix(max(0, length))), FinderIcon.resourceFork(icns: Data("second".utf8)))
        var info = [UInt8](repeating: 0, count: 32)
        XCTAssertEqual(getxattr(file, FinderIcon.finderInfo, &info, info.count, 0, 0), 32)
        XCTAssertEqual(info[8] & 0x40, 0x40, "the icon file is invisible")
        XCTAssertEqual(getxattr(folder.path, FinderIcon.finderInfo, &info, info.count, 0, 0), 32)
        XCTAssertEqual(info[8] & 0x04, 0x04, "the folder has a custom icon")
    }
}
