import XCTest
@testable import Hafen

/// Tests für den Hafen-Block in /etc/hosts (nur reine String-Logik, keine Dateizugriffe).
final class HostsServiceTests: XCTestCase {
    private let foreign = """
    ##
    # Host Database
    ##
    127.0.0.1\tlocalhost
    255.255.255.255\tbroadcasthost

    ::1             localhost   \t
    """

    private func block(_ domains: [String]) -> String {
        "\n# BEGIN Hafen\n" + domains.map { "127.0.0.1\t\($0)\n::1\t\t\($0)\n" }.joined() + "# END Hafen\n"
    }

    func testRenderAddsBlockToFileWithoutTrailingNewline() {
        let result = HostsService.render(current: foreign, domains: ["a.test", "b.test"])
        XCTAssertEqual(result, foreign + "\n" + block(["a.test", "b.test"]))
    }

    func testRenderAddsBlockToFileWithTrailingNewline() {
        let current = foreign + "\n"
        XCTAssertEqual(HostsService.render(current: current, domains: ["a.test"]), current + block(["a.test"]))
    }

    func testRenderReplacesExistingBlock() {
        let old = HostsService.render(current: foreign, domains: ["alt.test"])
        let result = HostsService.render(current: old, domains: ["neu.test"])
        XCTAssertEqual(result, foreign + "\n" + block(["neu.test"]))
        XCTAssertFalse(result.contains("alt.test"))
    }

    func testRenderWithEmptyDomainsRemovesBlock() {
        let withBlock = HostsService.render(current: foreign, domains: ["a.test"])
        XCTAssertEqual(HostsService.render(current: withBlock, domains: []), foreign + "\n")
    }

    func testForeignLinesAroundBlockArePreservedExactly() {
        let before = "127.0.0.1\tlocalhost\n  # eingerückter Kommentar  \n"
        let after = "10.0.0.1\tintern.lan\n\n192.168.0.1 router\n"
        let current = before + "# BEGIN Hafen\n127.0.0.1\tx.test\n# END Hafen\n" + after
        XCTAssertEqual(HostsService.stripBlock(current), before + after)
        XCTAssertEqual(HostsService.render(current: current, domains: ["y.test"]), before + after + block(["y.test"]))
    }

    func testMarkersWithSurroundingWhitespaceAreRecognized() {
        let current = "a\n  # BEGIN Hafen \t\n127.0.0.1\tx.test\n\t# END Hafen\nb\n"
        XCTAssertEqual(HostsService.stripBlock(current), "a\nb\n")
    }

    func testRenderIsIdempotent() {
        for current in [foreign, foreign + "\n", "", "\n", "a\n\n\n", foreign + block(["x.test"])] {
            for domains in [[], ["a.test"], ["a.test", "b.test"]] {
                let once = HostsService.render(current: current, domains: domains)
                XCTAssertEqual(HostsService.render(current: once, domains: domains), once,
                               "nicht idempotent für \(current.debugDescription) / \(domains)")
            }
        }
    }

    func testRepeatedRenderingDoesNotGrowBlankLines() {
        var content = foreign
        for i in 0..<10 {
            content = HostsService.render(current: content, domains: i.isMultiple(of: 2) ? ["a.test"] : [])
        }
        XCTAssertEqual(content, foreign + "\n") // zuletzt i = 9 → leere Liste
        content = HostsService.render(current: content, domains: ["a.test"])
        XCTAssertEqual(content, foreign + "\n" + block(["a.test"]))
    }

    /// IST-Verhalten: Mehrere Leerzeilen am Dateiende werden auf ein Newline gekürzt.
    func testTrailingBlankLinesAreCollapsed() {
        XCTAssertEqual(HostsService.stripBlock("a\n\n\n"), "a\n")
        XCTAssertEqual(HostsService.render(current: "a\n\n\n", domains: []), "a\n")
    }

    func testEmptyFile() {
        XCTAssertEqual(HostsService.render(current: "", domains: []), "\n")
        XCTAssertEqual(HostsService.render(current: "", domains: ["a.test"]), "\n" + block(["a.test"]))
    }

    /// Ein BEGIN ohne END darf keine fremden Einträge löschen – nur die Markierung verschwindet.
    func testUnmatchedBeginKeepsFollowingLines() {
        let content = "127.0.0.1\tlocalhost\n# BEGIN Hafen\n127.0.0.1\tkunde.test\n10.0.0.5\tnas.lan\n"
        let stripped = HostsService.stripBlock(content)
        XCTAssertFalse(stripped.contains("# BEGIN Hafen"))
        XCTAssertTrue(stripped.contains("10.0.0.5\tnas.lan"))
        XCTAssertTrue(stripped.contains("127.0.0.1\tlocalhost"))
        // Danach normal rendern: genau ein vollständiger Block, fremde Zeile bleibt erhalten.
        let rendered = HostsService.render(current: content, domains: ["neu.test"])
        XCTAssertEqual(rendered.components(separatedBy: "# BEGIN Hafen").count, 2)
        XCTAssertTrue(rendered.contains("10.0.0.5\tnas.lan"))
        XCTAssertEqual(HostsService.render(current: rendered, domains: ["neu.test"]), rendered)
    }
}
