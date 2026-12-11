import XCTest
@testable import SlabKit

final class TextFormatsTests: XCTestCase {
    func testSplitArgumentsHandlesQuotesAndEscapes() {
        XCTAssertEqual(
            TextFormats.splitArguments(#"--a b "c d" 'e f' g\ h "" x"y"z"#),
            ["--a", "b", "c d", "e f", "g h", "", "xyz"]
        )
        XCTAssertEqual(TextFormats.splitArguments("  \n "), [])
        XCTAssertEqual(TextFormats.splitArguments(#"'a\b'"#), [#"a\b"#], "a backslash is literal inside single quotes")
    }

    func testJoinArgumentsRoundTrips() {
        let arguments = ["--plain", "two words", "it's", "", #"x"y"#, "--user-data-dir=/tmp/A B", #"back\slash"#]
        XCTAssertEqual(TextFormats.splitArguments(TextFormats.joinArguments(arguments)), arguments)
        XCTAssertEqual(TextFormats.joinArguments(["--flag", "value"]), "--flag value")
    }

    func testParseEnvironment() {
        let text = """
        A=1
        # a comment
          B = "two words"

        not a variable
        1X=3
        C=x=y
        D='single'
        E=
        """
        XCTAssertEqual(TextFormats.parseEnvironment(text), [
            EnvironmentVariable(name: "A", value: "1"),
            EnvironmentVariable(name: "B", value: "two words"),
            EnvironmentVariable(name: "C", value: "x=y"),
            EnvironmentVariable(name: "D", value: "single"),
            EnvironmentVariable(name: "E", value: ""),
        ])
    }

    func testEnvironmentValuesMayContainSemicolons() {
        XCTAssertEqual(TextFormats.parseEnvironment("PATHS=a;b;c"), [EnvironmentVariable(name: "PATHS", value: "a;b;c")])
    }

    func testFormatEnvironmentRoundTrips() {
        let variables = [EnvironmentVariable(name: "A", value: "1"), EnvironmentVariable(name: "B", value: "x y")]
        XCTAssertEqual(TextFormats.parseEnvironment(TextFormats.formatEnvironment(variables)), variables)
    }

    func testVariableNames() {
        for name in ["A", "_x", "A_1", "lower"] { XCTAssertTrue(TextFormats.isValidVariableName(name), name) }
        for name in ["", "1A", "A-B", "A B", "É"] { XCTAssertFalse(TextFormats.isValidVariableName(name), name) }
    }

    func testParseList() {
        XCTAssertEqual(TextFormats.parseList(".ssh, .aws\nDocuments,, "), [".ssh", ".aws", "Documents"])
        XCTAssertEqual(TextFormats.parseList(""), [])
    }
}

final class NameMatcherTests: XCTestCase {
    let matcher = NameMatcher(tokens: ["Claude", "com.anthropic.claudefordesktop"])

    func testMatchesTheAppsOwnNames() {
        for name in [
            "Claude", ".claude", ".claude.json", ".claude.json.backup", "claude-code", "Claude Extensions",
            "com.anthropic.claudefordesktop", "com.anthropic.claudefordesktop.plist", "com.anthropic.claudefordesktop.ShipIt",
        ] {
            XCTAssertTrue(matcher.matches(name), name)
        }
    }

    func testLeavesOtherNamesAlone() {
        for name in ["claudette", "Claude2", ".ssh", "Documents", "com.anthropic.other", "My Claude"] {
            XCTAssertFalse(matcher.matches(name), name)
        }
    }

    func testIgnoresEmptyTokens() {
        XCTAssertFalse(NameMatcher(tokens: ["", " "]).matches(".anything"))
    }
}

final class SlabNamesTests: XCTestCase {
    func testSanitizedFileName() {
        XCTAssertEqual(Slab.sanitizedFileName("Claude 2"), "Claude 2")
        XCTAssertEqual(Slab.sanitizedFileName("a/b:c"), "a-b-c")
        XCTAssertEqual(Slab.sanitizedFileName("..hidden"), "hidden")
        XCTAssertEqual(Slab.sanitizedFileName("   "), "Shortcut")
    }

    func testBundleIdentifiers() throws {
        let identifier = Slab.makeBundleIdentifier(name: "Claude (Work)!")
        let prefix = Slab.bundleIdentifierPrefix + ".claude-work-"
        XCTAssertTrue(identifier.hasPrefix(prefix), identifier)
        let suffix = identifier.dropFirst(prefix.count)
        XCTAssertEqual(suffix.count, 6)
        XCTAssertTrue(suffix.allSatisfy { $0.isHexDigit && !$0.isUppercase }, identifier)

        XCTAssertTrue(Slab.makeBundleIdentifier(name: "😀").hasPrefix(Slab.bundleIdentifierPrefix + ".shortcut-"))
        XCTAssertNotEqual(Slab.makeBundleIdentifier(name: "Same"), Slab.makeBundleIdentifier(name: "Same"))
        let long = Slab.makeBundleIdentifier(name: String(repeating: "a", count: 200))
        XCTAssertLessThanOrEqual(long.count, Slab.bundleIdentifierPrefix.count + 1 + 40 + 7)
    }

    func testTildePaths() {
        let home = Slab.realHome.path
        XCTAssertEqual(Slab.abbreviate(home + "/Library/X"), "~/Library/X")
        XCTAssertEqual(Slab.abbreviate(home), "~")
        XCTAssertEqual(Slab.abbreviate("/Applications"), "/Applications")
        XCTAssertEqual(Slab.expandTilde("~/Library/X"), home + "/Library/X")
        XCTAssertEqual(Slab.expandTilde("~"), home)
        XCTAssertEqual(Slab.expandTilde("/tmp/~x"), "/tmp/~x")
    }
}

final class ShortcutConfigTests: XCTestCase {
    func testRoundTrip() throws {
        var config = ShortcutConfig(
            name: "Claude 2",
            bundleIdentifier: "io.example.claude-2-abcdef",
            targetPath: "/Applications/Claude.app",
            targetBundleIdentifier: "com.anthropic.claudefordesktop",
            dataMode: .home,
            dataPath: "~/Library/Application Support/Slab/Data/Claude 2"
        )
        config.arguments = ["--a", "b c"]
        config.environment = [EnvironmentVariable(name: "X", value: "1")]
        config.privateHomeItems = [".ssh"]
        config.badge = Badge(text: "Work", backgroundColor: "#0090FF")
        config.icon = IconStyle(imagePath: "~/Pictures/icon.png", tintColor: "#30A46C")
        config.launchMode = .clonedIdentity
        config.routesLinks = false
        XCTAssertEqual(try ShortcutConfig.decode(config.encoded()), config)
    }

    func testMissingKeysFallBackToDefaults() throws {
        let minimal: [String: Any] = [
            "name": "Old", "bundleIdentifier": "io.example.old", "targetPath": "/Applications/Old.app", "dataPath": "/tmp/old",
        ]
        let data = try PropertyListSerialization.data(fromPropertyList: minimal, format: .xml, options: 0)
        let config = try ShortcutConfig.decode(data)
        XCTAssertEqual(config.format, ShortcutConfig.currentFormat)
        XCTAssertFalse(config.id.isEmpty)
        XCTAssertEqual(config.launchMode, .ownIdentity)
        XCTAssertEqual(config.dataMode, .chromiumProfile)
        XCTAssertTrue(config.separateClaudeCode)
        XCTAssertEqual(config.arguments, [])
        XCTAssertFalse(config.handlesLinksAndDocuments)
        XCTAssertNil(config.badge)
        XCTAssertNil(config.icon)
        XCTAssertTrue(config.routesLinks, "shortcuts made before the link handler get it too")
    }

    func testDataURLExpandsTilde() {
        let config = ShortcutConfig(name: "A", bundleIdentifier: "a", targetPath: "/x", targetBundleIdentifier: nil, dataMode: .home, dataPath: "~/Data/A")
        XCTAssertEqual(config.dataURL.path, Slab.realHome.path + "/Data/A")
    }
}
