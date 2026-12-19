import XCTest
@testable import VMCore

final class MarkdownBlocksTests: XCTestCase {
    private func parse(_ s: String) -> [MarkdownBlock] { MarkdownBlocks.parse(s) }

    func testHeadingsParagraphsAndRule() {
        let blocks = parse("# Title\n\nSome text\nwraps here.\n\n---\n\n### Small ###\nmore")
        XCTAssertEqual(blocks, [
            .heading(level: 1, text: "Title"),
            .paragraph("Some text\nwraps here."),
            .rule,
            .heading(level: 3, text: "Small"),
            .paragraph("more"),
        ])
    }

    func testBulletsNumbersAndTasksKeepTheirSourceLine() {
        let md = "## Actions\n- [ ] **You** — send it\n- [x] **Sam** — done\n- plain\n\n1. one\n2. two"
        guard case .list(let tasks) = parse(md)[1], case .list(let numbers) = parse(md)[2] else { return XCTFail() }
        XCTAssertEqual(tasks.items.map(\.checkbox), [false, true, nil])
        XCTAssertEqual(tasks.items.map(\.line), [1, 2, 3])
        XCTAssertEqual(tasks.items[0].text, "**You** — send it")
        XCTAssertTrue(numbers.ordered)
        XCTAssertEqual(numbers.items.map(\.text), ["one", "two"])
    }

    func testNestingBySpacesAndTabs() {
        let md = "- top\n  - child\n    - grandchild\n- next\n\n- a\n\t- tabbed"
        guard case .list(let list) = parse(md)[0] else { return XCTFail() }
        XCTAssertEqual(list.items.map(\.text), ["top", "next", "a"], "a blank line inside a list doesn't end it")
        XCTAssertEqual(list.items[0].children.first?.items.first?.text, "child")
        XCTAssertEqual(list.items[0].children.first?.items.first?.children.first?.items.first?.text, "grandchild")
        XCTAssertEqual(list.items[2].children.first?.items.first?.text, "tabbed")
    }

    func testAnOrderedStartNumberAndAlternateMarkers() {
        guard case .list(let list) = parse("3) three\n4) four")[0] else { return XCTFail() }
        XCTAssertEqual(list.start, 3)
        guard case .list(let plus) = parse("+ a\n* b")[0] else { return XCTFail() }
        XCTAssertEqual(plus.items.count, 2)
    }

    func testWrappedListLinesJoinTheItem() {
        guard case .list(let list) = parse("- first line\n  continued here\n- second")[0] else { return XCTFail() }
        XCTAssertEqual(list.items.map(\.text), ["first line\ncontinued here", "second"])
    }

    func testAListInterruptsAParagraphAndARuleIsNotAList() {
        let blocks = parse("Intro:\n- a\n- b\n\n***\n\n- - -")
        XCTAssertEqual(blocks.count, 4)
        XCTAssertEqual(blocks[0], .paragraph("Intro:"))
        XCTAssertEqual(blocks[2], .rule)
    }

    func testQuoteAndFencedCode() {
        let blocks = parse("> quoted **text**\n> second\n\n```swift\nlet x = 1\n- not a list\n```\nafter")
        XCTAssertEqual(blocks[0], .quote([.paragraph("quoted **text**\nsecond")]))
        XCTAssertEqual(blocks[1], .code(language: "swift", text: "let x = 1\n- not a list"))
        XCTAssertEqual(blocks[2], .paragraph("after"))
    }

    func testTableWithAlignmentAndRaggedRows() {
        let md = "| Who | Due | Cost |\n|:--|:-:|--:|\n| Priya | Fri | 10 |\n| Sam |\n\nafter"
        guard case .table(let t) = parse(md)[0] else { return XCTFail() }
        XCTAssertEqual(t.header, ["Who", "Due", "Cost"])
        XCTAssertEqual(t.alignments, [.leading, .center, .trailing])
        XCTAssertEqual(t.rows, [["Priya", "Fri", "10"], ["Sam", "", ""]])
        XCTAssertEqual(parse(md)[1], .paragraph("after"))
    }

    func testAPipeInAParagraphIsNotATable() {
        XCTAssertEqual(parse("a | b\nc"), [.paragraph("a | b\nc")])
    }

    func testFrontMatterIsSkippedButLineNumbersStayTrue() {
        let md = "---\nengine: x\n---\n- [ ] **You** — do it"
        guard case .list(let list) = parse(md)[0] else { return XCTFail() }
        XCTAssertEqual(list.items[0].line, 3)
        XCTAssertEqual(MarkdownBlocks.toggleCheckbox(in: md, line: 3), "---\nengine: x\n---\n- [x] **You** — do it")
    }

    func testToggleCheckbox() {
        let md = "- [ ] one\n  - [X] two\n3. [ ] three\n- not a task"
        XCTAssertEqual(MarkdownBlocks.toggleCheckbox(in: md, line: 0), "- [x] one\n  - [X] two\n3. [ ] three\n- not a task")
        XCTAssertEqual(MarkdownBlocks.toggleCheckbox(in: md, line: 1)?.components(separatedBy: "\n")[1], "  - [ ] two")
        XCTAssertNotNil(MarkdownBlocks.toggleCheckbox(in: md, line: 2))
        XCTAssertNil(MarkdownBlocks.toggleCheckbox(in: md, line: 3))
        XCTAssertNil(MarkdownBlocks.toggleCheckbox(in: md, line: 99))
    }

    func testEmptyAndWhitespaceOnly() {
        XCTAssertEqual(parse(""), [])
        XCTAssertEqual(parse("\n  \n"), [])
    }
}

final class SummarySectionsTests: XCTestCase {
    private let summary = """
    ## TL;DR
    We agreed the budget and a launch date.

    ## Decisions
    - Budget capped at 40k
    - Launch moves to March

    ## Action items
    - [ ] **You** — send the revised plan. _Due: Friday_
    - [x] **Priya** — book the venue. _Due: unspecified_
    - [ ] **You (Tim)** — update the forecast

    ## Open questions
    - Who owns procurement?
    """

    func testSectionsAreFoundByHeading() {
        let s = SummarySections.parse(summary)
        XCTAssertEqual(s.tldr, "We agreed the budget and a launch date.")
        XCTAssertEqual(s.decisions, ["Budget capped at 40k", "Launch moves to March"])
        XCTAssertEqual(s.questions, ["Who owns procurement?"])
        XCTAssertEqual(s.actions.count, 3)
        XCTAssertTrue(s.hasContent)
    }

    func testActionsKnowWhoOwnsThemAndWhichAreMine() {
        let s = SummarySections.parse(summary)
        XCTAssertEqual(s.actions.map(\.assignee), ["You", "Priya", "You (Tim)"])
        XCTAssertEqual(s.actions[0].text, "send the revised plan. _Due: Friday_")
        XCTAssertEqual(s.myActions.map(\.text), ["send the revised plan. _Due: Friday_", "update the forecast"])
        XCTAssertEqual(s.actions.map(\.checked), [false, true, false])
        XCTAssertEqual(s.actions.map(\.line), [8, 9, 10])
    }

    func testPlaceholdersAndMissingSectionsYieldNothing() {
        let s = SummarySections.parse("## Decisions\n- unspecified\n\n## Open questions\n- None.\n\n## Notes\n- something")
        XCTAssertFalse(s.hasContent)
        XCTAssertFalse(SummarySections.parse("Just a paragraph, no headings.").hasContent)
        XCTAssertFalse(SummarySections.parse("").hasContent)
    }

    func testAnActionWithoutAnAssigneeIsKept() {
        let s = SummarySections.parse("## Action items\n- [ ] follow up with finance")
        XCTAssertNil(s.actions[0].assignee)
        XCTAssertFalse(s.actions[0].isMine)
    }
}
