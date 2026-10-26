import Testing
@testable import Calyx

@Suite("SelectionEditPlan Tests")
struct SelectionEditPlanTests {

    @Test("Retina scale 2 converts pixel cell size to points before computing columns")
    func retinaScale2_deleteMeExample() {
        let plan = SelectionEditHandler.planEdit(
            selectionText: "DELETEME",
            selectionTopLeftPoints: (x: 298, y: 15),
            cursorPoints: (x: 438, y: 19),
            cellWidthPx: 16,
            cellHeightPx: 34,
            columns: 120,
            contentScale: 2
        )

        #expect(plan == SelectionEditPlan(
            startColumn: 37,
            cursorColumn: 54,
            leftArrows: 9,
            rightArrows: 0,
            backspaces: 8
        ))
    }

    @Test("Scale 1 with the same point geometry yields the same plan")
    func scale1_deleteMeExample() {
        let plan = SelectionEditHandler.planEdit(
            selectionText: "DELETEME",
            selectionTopLeftPoints: (x: 298, y: 15),
            cursorPoints: (x: 438, y: 19),
            cellWidthPx: 8,
            cellHeightPx: 17,
            columns: 120,
            contentScale: 1
        )

        #expect(plan == SelectionEditPlan(
            startColumn: 37,
            cursorColumn: 54,
            leftArrows: 9,
            rightArrows: 0,
            backspaces: 8
        ))
    }

    @Test("Scale 2 cursor before the selection sends right arrows")
    func retinaScale2_cursorBeforeSelection() {
        let plan = SelectionEditHandler.planEdit(
            selectionText: "DELETEME",
            selectionTopLeftPoints: (x: 298, y: 15),
            cursorPoints: (x: 80, y: 15),
            cellWidthPx: 16,
            cellHeightPx: 34,
            columns: 120,
            contentScale: 2
        )

        #expect(plan == SelectionEditPlan(
            startColumn: 37,
            cursorColumn: 10,
            leftArrows: 0,
            rightArrows: 35,
            backspaces: 8
        ))
    }

    @Test("Scale 2 rejects a cursor one point-row away using point cell height")
    func retinaScale2_differentRowRejected() {
        let plan = SelectionEditHandler.planEdit(
            selectionText: "DELETEME",
            selectionTopLeftPoints: (x: 298, y: 15),
            cursorPoints: (x: 438, y: 34),
            cellWidthPx: 16,
            cellHeightPx: 34,
            columns: 120,
            contentScale: 2
        )

        #expect(plan == nil)
    }

    @Test("Scale 2 rejects a delta that is not smaller than the column count")
    func retinaScale2_deltaTooLargeRejected() {
        let plan = SelectionEditHandler.planEdit(
            selectionText: "DELETEME",
            selectionTopLeftPoints: (x: 298, y: 15),
            cursorPoints: (x: 438, y: 19),
            cellWidthPx: 16,
            cellHeightPx: 34,
            columns: 9,
            contentScale: 2
        )

        #expect(plan == nil)
    }

    @Test("Scale 2 counts wide characters as two cells but one backspace each")
    func retinaScale2_wideCharacters() {
        let plan = SelectionEditHandler.planEdit(
            selectionText: "日本",
            selectionTopLeftPoints: (x: 80, y: 0),
            cursorPoints: (x: 160, y: 0),
            cellWidthPx: 16,
            cellHeightPx: 34,
            columns: 80,
            contentScale: 2
        )

        #expect(plan == SelectionEditPlan(
            startColumn: 10,
            cursorColumn: 20,
            leftArrows: 6,
            rightArrows: 0,
            backspaces: 2
        ))
    }

    @Test("Empty or multi-line selections produce no plan")
    func invalidTextRejected() {
        #expect(SelectionEditHandler.planEdit(
            selectionText: "",
            selectionTopLeftPoints: (x: 0, y: 0),
            cursorPoints: (x: 0, y: 0),
            cellWidthPx: 16,
            cellHeightPx: 34,
            columns: 80,
            contentScale: 2
        ) == nil)
        #expect(SelectionEditHandler.planEdit(
            selectionText: "a\nb",
            selectionTopLeftPoints: (x: 0, y: 0),
            cursorPoints: (x: 0, y: 0),
            cellWidthPx: 16,
            cellHeightPx: 34,
            columns: 80,
            contentScale: 2
        ) == nil)
    }

    @Test("Zero or negative content scale produces no plan", arguments: [0.0, -1.0, -2.0])
    func nonPositiveContentScaleRejected(contentScale: Double) {
        let plan = SelectionEditHandler.planEdit(
            selectionText: "DELETEME",
            selectionTopLeftPoints: (x: 298, y: 15),
            cursorPoints: (x: 438, y: 19),
            cellWidthPx: 16,
            cellHeightPx: 34,
            columns: 120,
            contentScale: contentScale
        )

        #expect(plan == nil)
    }

    @Test("Zero cell width produces no plan")
    func zeroCellWidthRejected() {
        let plan = SelectionEditHandler.planEdit(
            selectionText: "DELETEME",
            selectionTopLeftPoints: (x: 298, y: 15),
            cursorPoints: (x: 438, y: 19),
            cellWidthPx: 0,
            cellHeightPx: 34,
            columns: 120,
            contentScale: 2
        )

        #expect(plan == nil)
    }

    @Test("Zero cell height produces no plan")
    func zeroCellHeightRejected() {
        let plan = SelectionEditHandler.planEdit(
            selectionText: "DELETEME",
            selectionTopLeftPoints: (x: 298, y: 15),
            cursorPoints: (x: 438, y: 19),
            cellWidthPx: 16,
            cellHeightPx: 0,
            columns: 120,
            contentScale: 2
        )

        #expect(plan == nil)
    }
}
