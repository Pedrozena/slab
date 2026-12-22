import XCTest
@testable import SlabKit

final class LinkRouterTests: FolderTestCase {
    private var target: TargetApp!
    private var helper: URL!
    private var links: URL!

    override func setUpWithError() throws {
        try super.setUpWithError()
        target = try TargetApp(url: app("Chat", bundleIdentifier: "com.example.chat", info: [
            "CFBundleURLTypes": [
                ["CFBundleURLSchemes": ["chat", "HTTPS", "chat"]],
                ["CFBundleURLSchemes": ["msauth.com.example.chat", "mailto"]],
            ],
        ]))
        helper = try file("Slab/SlabLinks", "handler, version 1")
        links = url("Links")
    }

    func testOnlyTheAppsOwnSchemesArePassedOn() throws {
        XCTAssertEqual(LinkRouter.schemes(of: target), ["chat", "msauth.com.example.chat"], "no browser or mail schemes, no repeats")
        let plain = try TargetApp(url: app("Plain", bundleIdentifier: "com.example.plain"))
        XCTAssertEqual(LinkRouter.schemes(of: plain), [])
    }

    func testTheHandlerHasItsOwnIdentityPerApp() {
        XCTAssertEqual(LinkRouter.bundleIdentifier(forTarget: "com.example.chat"), "io.github.pedrozena.slab.links.com.example.chat")
        XCTAssertEqual(LinkRouter.bundleIdentifier(forTarget: "com.example.my_app"), "io.github.pedrozena.slab.links.com.example.my-app")
        XCTAssertEqual(LinkRouter.appURL(for: target, in: links)?.path, links.path + "/com.example.chat/Chat via Slab.app")
    }

    func testInfoClaimsTheSchemesAndRemembersTheApp() throws {
        let info = LinkRouter.info(for: target)
        XCTAssertEqual(info["CFBundleIdentifier"] as? String, "io.github.pedrozena.slab.links.com.example.chat")
        XCTAssertEqual(info["CFBundleDisplayName"] as? String, "Chat via Slab")
        XCTAssertEqual(info["CFBundleExecutable"] as? String, "SlabLinks")
        XCTAssertEqual(info["LSUIElement"] as? Bool, true, "it never shows in the Dock")
        let types = try XCTUnwrap(info["CFBundleURLTypes"] as? [[String: Any]])
        XCTAssertEqual(types.first?["CFBundleURLSchemes"] as? [String], ["chat", "msauth.com.example.chat"])

        let settings = try XCTUnwrap(LinkRouter.Settings(info: info))
        XCTAssertEqual(settings.targetPath, target.url.path)
        XCTAssertEqual(settings.targetBundleIdentifier, "com.example.chat")
        XCTAssertEqual(settings.targetName, "Chat")
        XCTAssertEqual(settings.schemes, ["chat", "msauth.com.example.chat"])
        XCTAssertNil(LinkRouter.Settings(info: ["CFBundleIdentifier": "com.example.other"]), "not a handler's Info.plist")
    }

    func testInstallWritesAnAppThatSurvivesARoundTrip() throws {
        let installed = try XCTUnwrap(LinkRouter.install(helper: helper, target: target, in: links, register: false))
        XCTAssertEqual(installed, LinkRouter.appURL(for: target, in: links))
        let program = installed.appendingPathComponent("Contents/MacOS/SlabLinks")
        XCTAssertEqual(try String(contentsOf: program, encoding: .utf8), "handler, version 1")
        XCTAssertNotNil(LinkRouter.Settings(info: try plist(installed.appendingPathComponent("Contents/Info.plist"))))
        XCTAssertEqual(LinkRouter.installed(in: links), ["com.example.chat"])
        XCTAssertEqual(FileLinks.names(in: program.deletingLastPathComponent()), ["SlabLinks"], "nothing is left of the staged copy")
    }

    func testInstallAgainChangesNothingUntilTheProgramDoes() throws {
        let installed = try XCTUnwrap(LinkRouter.install(helper: helper, target: target, in: links, register: false))
        let program = installed.appendingPathComponent("Contents/MacOS/SlabLinks")
        let plistFile = installed.appendingPathComponent("Contents/Info.plist")
        func identity(_ url: URL) throws -> UInt64 {
            try XCTUnwrap((FileManager.default.attributesOfItem(atPath: url.path)[.systemFileNumber] as? NSNumber)?.uint64Value)
        }
        let before = (try identity(program), try identity(plistFile))

        try LinkRouter.install(helper: helper, target: target, in: links, register: false)
        XCTAssertEqual(try identity(program), before.0)
        XCTAssertEqual(try identity(plistFile), before.1)

        // A new version of Slab: the program is swapped for a new file, never written over,
        // because a handler may be running from the old one.
        try Data("handler, version 2".utf8).write(to: helper)
        try LinkRouter.install(helper: helper, target: target, in: links, register: false)
        XCTAssertEqual(try String(contentsOf: program, encoding: .utf8), "handler, version 2")
        XCTAssertNotEqual(try identity(program), before.0)
    }

    func testInstallFollowsTheAppsNewNameAndSchemes() throws {
        let old = try XCTUnwrap(LinkRouter.install(helper: helper, target: target, in: links, register: false))
        var info = target.info
        info["CFBundleName"] = "Chatter"
        info["CFBundleURLTypes"] = [["CFBundleURLSchemes": ["chatter"]]]
        try PropertyListSerialization.data(fromPropertyList: info, format: .xml, options: 0)
            .write(to: target.url.appendingPathComponent("Contents/Info.plist"))
        let renamed = try TargetApp(url: target.url)

        let new = try XCTUnwrap(LinkRouter.install(helper: helper, target: renamed, in: links, register: false))
        XCTAssertEqual(new.lastPathComponent, "Chatter via Slab.app")
        XCTAssertFalse(FileLinks.exists(old.path), "the handler under the old name is gone")
        XCTAssertEqual(LinkRouter.Settings(info: try plist(new.appendingPathComponent("Contents/Info.plist")))?.schemes, ["chatter"])
    }

    func testNoHandlerForAnAppWithoutLinks() throws {
        let plain = try TargetApp(url: app("Plain", bundleIdentifier: "com.example.plain"))
        XCTAssertNil(try LinkRouter.install(helper: helper, target: plain, in: links, register: false))
        XCTAssertEqual(LinkRouter.installed(in: links), [])
    }

    func testUninstallRemovesTheHandler() throws {
        try LinkRouter.install(helper: helper, target: target, in: links, register: false)
        XCTAssertTrue(LinkRouter.uninstall(folderNamed: "com.example.chat", in: links))
        XCTAssertEqual(LinkRouter.installed(in: links), [])
        XCTAssertFalse(LinkRouter.uninstall(folderNamed: "com.example.chat", in: links), "nothing left to remove")
    }

    func testACopyIsKnownByItsPath() {
        let copy = "/Applications/Chat Work.app/Contents/Clone/1.2_10_20/Chat Work.app"
        XCTAssertEqual(AppClone.copyApp(containing: copy + "/Contents/MacOS/Chat")?.path, copy)
        XCTAssertEqual(AppClone.copyApp(containing: copy)?.path, copy)
        XCTAssertTrue(AppClone.isCopy(appPath: copy))
        XCTAssertTrue(AppClone.isCopy(appPath: copy + "/"))
        XCTAssertFalse(AppClone.isCopy(appPath: copy + "/Contents/Frameworks/Chat Helper.app"), "a helper inside the copy is not the copy")
        XCTAssertFalse(AppClone.isCopy(appPath: "/Applications/Chat.app"))
        XCTAssertFalse(AppClone.isCopy(appPath: "/Applications/Chat Work.app"), "the shortcut is not the copy")
        XCTAssertNil(AppClone.copyApp(containing: "/Applications/Chat Work.app/Contents/Clone/1.2_10_20"))
        XCTAssertNil(AppClone.copyApp(containing: "/Applications/Chat Work.app/Contents/Clone//Chat Work.app"))
    }

    func testRunningShortcutIsRecognizedWithoutReadingItsBundle() {
        let shortcut = "/Users/example/Desktop/Chat Work.app"
        let copy = shortcut + "/Contents/Clone/1_2_3/Chat Work.app"
        let executable = copy + "/Contents/MacOS/Chat"
        XCTAssertTrue(AppClone.isCopy(appPath: shortcut, executablePath: executable))
        XCTAssertTrue(AppClone.isCopy(appPath: copy, executablePath: nil))
        XCTAssertFalse(AppClone.isCopy(appPath: "/Applications/Chat.app", executablePath: executable))
        XCTAssertFalse(AppClone.isCopy(appPath: shortcut, executablePath: nil))
        XCTAssertFalse(AppClone.isCopy(appPath: shortcut, executablePath: copy + "/Contents/Frameworks/Helper.app/Contents/MacOS/Helper"))
    }

    func testTheCopyMadeForAShortcutIsKnownByItsPath() throws {
        let shortcut = ShortcutBundle(url: url("Shortcuts/Chat Work.app"))
        let config = config(name: "Chat Work", target: target.url, targetBundleIdentifier: target.bundleIdentifier, launchMode: .clonedIdentity)
        let copy = AppClone.appURL(shortcut: shortcut, config: config, target: target)
        XCTAssertTrue(AppClone.isCopy(appPath: copy.path))
        XCTAssertEqual(AppClone.copyApp(containing: TargetApp.executableURL(ofAppAt: copy, named: "Chat").path), copy)
    }
}
