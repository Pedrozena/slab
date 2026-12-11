import Foundation
import XCTest
@testable import SlabKit

/// Gives each test a fresh temporary folder, removed afterwards, and helpers to fill it.
class FolderTestCase: XCTestCase {
    private(set) var root: URL!

    override func setUpWithError() throws {
        try super.setUpWithError()
        root = FileManager.default.temporaryDirectory
            .appendingPathComponent("SlabKitTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        if let root { try? FileManager.default.removeItem(at: root) }
        try super.tearDownWithError()
    }

    /// `root/<path>`
    func url(_ path: String) -> URL {
        root.appendingPathComponent(path)
    }

    @discardableResult
    func folder(_ path: String) throws -> URL {
        let url = url(path)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    @discardableResult
    func file(_ path: String, _ text: String = "x") throws -> URL {
        let url = url(path)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(text.utf8).write(to: url)
        return url
    }

    /// A minimal app bundle at `root/<name>.app`. `files` and `folders` are relative to the bundle.
    @discardableResult
    func app(
        _ name: String,
        bundleIdentifier: String,
        info extra: [String: Any] = [:],
        files: [String] = [],
        folders: [String] = []
    ) throws -> URL {
        let app = url("\(name).app")
        var info: [String: Any] = [
            "CFBundleIdentifier": bundleIdentifier,
            "CFBundleExecutable": name,
            "CFBundleName": name,
            "CFBundlePackageType": "APPL",
            "CFBundleShortVersionString": "1.0",
        ]
        info.merge(extra) { _, new in new }
        try file("\(name).app/Contents/MacOS/\(name)", "#!/bin/sh\n")
        let data = try PropertyListSerialization.data(fromPropertyList: info, format: .xml, options: 0)
        try data.write(to: app.appendingPathComponent("Contents/Info.plist"))
        for path in files { try file("\(name).app/\(path)") }
        for path in folders { try folder("\(name).app/\(path)") }
        return app
    }

    func config(
        name: String = "Example 2",
        target: URL,
        targetBundleIdentifier: String?,
        launchMode: LaunchMode = .ownIdentity,
        dataMode: DataMode = .chromiumProfile,
        dataPath: String? = nil
    ) -> ShortcutConfig {
        ShortcutConfig(
            name: name,
            bundleIdentifier: Slab.makeBundleIdentifier(name: name),
            targetPath: target.path,
            targetBundleIdentifier: targetBundleIdentifier,
            launchMode: launchMode,
            dataMode: dataMode,
            dataPath: dataPath ?? url("Data/\(name)").path
        )
    }

    func plist(_ url: URL) throws -> [String: Any] {
        let data = try Data(contentsOf: url)
        return try XCTUnwrap(PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any])
    }
}
