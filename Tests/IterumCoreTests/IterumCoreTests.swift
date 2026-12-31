import XCTest
@testable import IterumCore

final class TemplateTests: XCTestCase {
    func testVariablesDefaultsChoices() {
        let vars = Template.variables(in: "Fix {{file}} in {{lang = Swift}} tone {{tone: terse | warm}} again {{file}}")
        XCTAssertEqual(vars.map(\.name), ["file", "lang", "tone"])
        XCTAssertEqual(vars[1].defaultValue, "Swift")
        XCTAssertEqual(vars[2].options, ["terse", "warm"])
        XCTAssertEqual(vars[2].defaultValue, "terse")
    }

    func testRenderFillsDefaultsAndEscapes() {
        let out = Template.render(#"Hi {{name}}, {{lang = Swift}}. Keep \{{literal}} and {{ not a var! }}"#,
                                  .init(values: ["name": "Ada"]))
        XCTAssertEqual(out, "Hi Ada, Swift. Keep {{literal}} and {{ not a var! }}")
    }

    func testIncludesAndCycleGuard() {
        let lib = ["Role": "You are {{who = an expert}}.", "Loop": "{{> Loop}}x"]
        let ctx = Template.Context(values: [:], resolve: { lib[$0] })
        XCTAssertEqual(Template.render("{{> Role}} Do {{task}}", ctx), "You are an expert. Do ")
        XCTAssertEqual(Template.variables(in: "{{> Role}} {{task}}", resolve: { lib[$0] }).map(\.name), ["who", "task"]) // first appearance, following includes
        XCTAssertTrue(Template.render("{{> Loop}}", ctx).hasSuffix("x")) // terminates
    }

    func testCodeBracesAreNotPlaceholders() {
        XCTAssertFalse(Template.hasPlaceholders("const t = {{ a: 1 }}; <div>{{ user.name() }}</div>"))
        XCTAssertTrue(Template.hasPlaceholders("{{@date}}"))
    }

    func testPaletteIsValidHex() {
        for _ in 0..<500 { XCTAssertTrue(Palette.random().range(of: #"^#[0-9A-F]{6}$"#, options: .regularExpression) != nil) }
    }

    func testSlug() { XCTAssertEqual("Review this PR — fast!".slugified, "review-this-pr-fast") }
}

final class StoreTests: XCTestCase {
    var dir: URL!
    var store: Store!

    override func setUpWithError() throws {
        dir = FileManager.default.temporaryDirectory.appendingPathComponent("iterum-test-\(UUID().uuidString)")
        store = try Store(root: dir)
    }
    override func tearDownWithError() throws { store = nil; try? FileManager.default.removeItem(at: dir) }

    func testCRUDSearchAndSlugs() throws {
        let inbox = try store.ensureInbox()
        let a = try store.createPrompt(projectID: inbox.id, title: "Hunt a bug", body: "Reproduce {{symptom}} first")
        let b = try store.createPrompt(projectID: inbox.id, title: "Hunt a bug", body: "second")
        XCTAssertNotEqual(a.slug, b.slug)
        XCTAssertEqual(try store.summaries(scope: .templates).map(\.id), [a.id])
        XCTAssertEqual(try store.summaries(scope: .all, query: "repro").first?.id, a.id)
        try store.saveBody(a.id, body: "totally different words")
        XCTAssertTrue(try store.summaries(scope: .all, query: "repro").isEmpty)
        XCTAssertEqual(try store.summaries(scope: .all, query: "totally").first?.id, a.id)
        try store.setFlag(a.id, trashed: true)
        XCTAssertEqual(try store.summaries(scope: .trash).count, 1)
    }

    func testVersionsKeepHistory() throws {
        let p = try store.createPrompt(projectID: try store.ensureInbox().id, title: "v", body: "one")
        try store.snapshot(p.id)
        try store.saveBody(p.id, body: "two")
        try store.snapshot(p.id)
        try store.snapshot(p.id) // no-op, unchanged
        XCTAssertEqual(try store.versions(p.id).map(\.body), ["two", "one"])
    }

    /// The Apple Notes test: 20k prompts + one 2 MB prompt. Search must stay interactive.
    func testScalePerformance() throws {
        let inbox = try store.ensureInbox()
        let words = ["agent", "refactor", "migration", "latency", "postgres", "swift", "review", "deploy", "kernel", "token"]
        let t0 = Date()
        try store.db.transaction {
            for i in 0..<20_000 {
                let body = (0..<120).map { _ in words.randomElement()! }.joined(separator: " ") + " unique\(i)"
                try store.createPrompt(projectID: inbox.id, title: "Prompt \(i)", body: body)
            }
        }
        let big = String(repeating: "A long line of a very large prompt with {{var}} inside. ", count: 38_000)
        let bp = try store.createPrompt(projectID: inbox.id, title: "Huge", body: big)
        let insert = Date().timeIntervalSince(t0)

        let t1 = Date(); let list = try store.summaries(scope: .all, limit: 5000); let listTime = Date().timeIntervalSince(t1)
        let t2 = Date(); let hits = try store.summaries(scope: .all, query: "unique1999"); let searchTime = Date().timeIntervalSince(t2)
        let t3 = Date(); _ = try store.prompt(bp.id); try store.saveBody(bp.id, body: big + "x"); let bigTime = Date().timeIntervalSince(t3)

        print(String(format: "BENCH insert20k=%.2fs list5k=%.1fms search=%.1fms load+save2MB=%.1fms",
                     insert, listTime * 1000, searchTime * 1000, bigTime * 1000))
        XCTAssertEqual(list.count, 5000)
        XCTAssertEqual(hits.first?.title, "Prompt 1999")
        XCTAssertLessThan(searchTime, 0.05)
        // Debug build on a shared CI runner; the release budget (<250 ms) is enforced by iterum-bench.
        XCTAssertLessThan(listTime, 0.6)
    }
}

final class TextSearchTests: XCTestCase {
    func testPlainIgnoresCaseAndEscapes() {
        let text = "Fix {{scope}} and Scope. a.b axb"
        guard case .matches(let r, _) = TextSearch("scope").run(in: text) else { return XCTFail() }
        XCTAssertEqual(r.count, 2)
        guard case .matches(let d, _) = TextSearch("a.b").run(in: text) else { return XCTFail() }
        XCTAssertEqual(d, [NSRange(location: 25, length: 3)])
        guard case .matches(let c, _) = TextSearch("scope", matchCase: true).run(in: text) else { return XCTFail() }
        XCTAssertEqual(c.count, 1)
    }

    func testWholeWordAtPunctuationEdges() {
        let text = "{{scope}} scoped telescope scope_x scope"
        guard case .matches(let r, _) = TextSearch("scope", wholeWord: true).run(in: text) else { return XCTFail() }
        XCTAssertEqual(r.map { (text as NSString).substring(with: $0) }, ["scope", "scope"])
        XCTAssertEqual(r.first?.location, 2)
        guard case .matches(let b, _) = TextSearch("{{scope", wholeWord: true).run(in: text) else { return XCTFail() }
        XCTAssertEqual(b.count, 1)
    }

    func testRegexInvalidEmptyAndZeroLength() {
        XCTAssertEqual(TextSearch("").run(in: "abc"), .empty)
        XCTAssertEqual(TextSearch("(", regex: true).run(in: "abc"), .invalidPattern)
        guard case .matches(let z, _) = TextSearch("x*", regex: true).run(in: "abc") else { return XCTFail() }
        XCTAssertTrue(z.isEmpty)
        guard case .matches(let l, _) = TextSearch("^- ", regex: true).run(in: "- a\n- b\nc - d") else { return XCTFail() }
        XCTAssertEqual(l.count, 2)
    }

    func testReplaceLiteralAndTemplate() {
        let s = TextSearch("$1", matchCase: true)
        guard case .matches(let r, _) = s.run(in: "cost $1 or $1") else { return XCTFail() }
        XCTAssertEqual(s.replacingAll(r, in: "cost $1 or $1", with: "$2").text, "cost $2 or $2")
        let re = TextSearch(#"(\w+)@(\w+)"#, regex: true)
        let text = "mail ada@lab and bob@home"
        guard case .matches(let m, _) = re.run(in: text) else { return XCTFail() }
        XCTAssertEqual(re.replacingAll(m, in: text, with: "$2:$1").text, "mail lab:ada and home:bob")
        let w = TextSearch("cat", wholeWord: true)
        guard case .matches(let wm, _) = w.run(in: "cat concat cat") else { return XCTFail() }
        XCTAssertEqual(w.replacingAll(wm, in: "cat concat cat", with: "dog").text, "dog concat dog")
    }

    func testCapAndLargeText() {
        let big = String(repeating: "token ", count: 200_000)
        let t0 = Date()
        guard case .matches(let r, let capped) = TextSearch("token").run(in: big, limit: 50_000) else { return XCTFail() }
        XCTAssertEqual(r.count, 50_000); XCTAssertTrue(capped)
        XCTAssertLessThan(Date().timeIntervalSince(t0), 1.0)
    }
}

final class EdgeScrollTests: XCTestCase {
    // A list from y 0 (bottom) to y 600 (top), window coordinates, 48 pt bands.
    func depth(_ y: Double) -> Double { EdgeScroll.depth(pointerY: y, listMinY: 0, listMaxY: 600, band: 48) }

    func testDepthBands() {
        XCTAssertEqual(depth(300), 0)
        XCTAssertEqual(depth(552), 0)                    // inner edge of the top band
        XCTAssertEqual(depth(600), -1, accuracy: 1e-9)   // the top edge
        XCTAssertEqual(depth(0), 1, accuracy: 1e-9)      // the bottom edge
        XCTAssertLessThan(depth(580), 0)
        XCTAssertGreaterThan(depth(20), 0)
        XCTAssertEqual(depth(2000), -3)                  // far past the top: capped
        XCTAssertEqual(depth(-2000), 3)
        // A short list gets narrower bands, so its middle never scrolls.
        XCTAssertEqual(EdgeScroll.depth(pointerY: 50, listMinY: 0, listMaxY: 100, band: 48), 0)
    }

    func testSpeedGrowsWithDepth() {
        XCTAssertLessThan(EdgeScroll.speed(depth: 0.2), EdgeScroll.speed(depth: 0.8))
        XCTAssertLessThan(EdgeScroll.speed(depth: 1), EdgeScroll.speed(depth: 2))
        XCTAssertEqual(EdgeScroll.speed(depth: -1.5), EdgeScroll.speed(depth: 1.5))
    }

    func testScrollsUpAndDownInBothGeometries() {
        // Flipped document (SwiftUI's): offset 0 is the top, so the top band lowers the offset.
        XCTAssertLessThan(EdgeScroll.offset(from: 500, maxOffset: 1000, depth: -1, dt: 0.1, flipped: true), 500)
        XCTAssertGreaterThan(EdgeScroll.offset(from: 500, maxOffset: 1000, depth: 1, dt: 0.1, flipped: true), 500)
        // Unflipped: the opposite.
        XCTAssertGreaterThan(EdgeScroll.offset(from: 500, maxOffset: 1000, depth: -1, dt: 0.1, flipped: false), 500)
        XCTAssertLessThan(EdgeScroll.offset(from: 500, maxOffset: 1000, depth: 1, dt: 0.1, flipped: false), 500)
        // Clamped at both ends, and still outside the bands.
        XCTAssertEqual(EdgeScroll.offset(from: 5, maxOffset: 1000, depth: -3, dt: 0.05, flipped: true), 0)
        XCTAssertEqual(EdgeScroll.offset(from: 995, maxOffset: 1000, depth: 3, dt: 0.05, flipped: true), 1000)
        XCTAssertEqual(EdgeScroll.offset(from: 500, maxOffset: 1000, depth: 0, dt: 0.1, flipped: true), 500)
    }
}
