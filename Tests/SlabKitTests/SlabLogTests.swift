import XCTest
@testable import SlabKit

final class SlabLogTests: FolderTestCase {
    func testLinesWrittenAtTheSameMomentAllLandWhole() throws {
        let log = url("Logs/links.log")
        let writers = 8, linesEach = 150
        // Lines of different lengths: a short one must not end up under a longer one.
        func message(_ writer: Int, _ line: Int) -> String {
            "writer \(writer) line \(line) " + String(repeating: "x", count: (writer * 7 + line) % 40)
        }
        DispatchQueue.concurrentPerform(iterations: writers) { writer in
            for line in 0..<linesEach { SlabLog.write(message(writer, line), toFile: log) }
        }

        let text = try String(contentsOf: log, encoding: .utf8)
        XCTAssertTrue(text.hasSuffix("\n"))
        let written = text.split(separator: "\n").map { line -> String in
            guard let mark = line.range(of: "] ") else { return String(line) }
            return String(line[mark.upperBound...])
        }
        let expected = (0..<writers).flatMap { writer in (0..<linesEach).map { message(writer, $0) } }
        XCTAssertEqual(written.sorted(), expected.sorted())
    }

    func testALineCarriesTheTimeAndTheProcess() throws {
        let log = url("Logs/launcher.log")
        SlabLog.write("first", toFile: log)
        SlabLog.write("second", toFile: log)
        let lines = try String(contentsOf: log, encoding: .utf8).split(separator: "\n")
        XCTAssertEqual(lines.count, 2)
        XCTAssertTrue(lines[0].hasSuffix(" [\(getpid())] first"), String(lines[0]))
        XCTAssertTrue(lines[1].hasSuffix(" [\(getpid())] second"), String(lines[1]))
    }
}
