//
//  InitialGridSizeEstimationTests.swift
//  CalyxTests
//
//  Covers CalyxWindowController.estimatedSingleTerminalGridSize: the grid
//  a new full-width tab/group hands its shell as the initial size. A tab
//  opened from a split pane must not inherit that pane's narrower grid,
//  or its shell keeps the stale width (no later resize corrects it).
//

import GhosttyKit
import XCTest
@testable import Calyx

@MainActor
final class InitialGridSizeEstimationTests: XCTestCase {

    /// A pane of `columns` x `rows` cells of 16x32 px, plus 24 px / 16 px
    /// of padding around the grid.
    private func surfaceSize(columns: UInt16, rows: UInt16) -> ghostty_surface_size_s {
        ghostty_surface_size_s(
            columns: columns,
            rows: rows,
            width_px: UInt32(columns) * 16 + 24,
            height_px: UInt32(rows) * 32 + 16,
            cell_width_px: 16,
            cell_height_px: 32
        )
    }

    func test_unsplitTab_usesTheFocusedPanesGridAsIs() {
        let grid = CalyxWindowController.estimatedSingleTerminalGridSize(
            focusedSurfaceSize: surfaceSize(columns: 184, rows: 42),
            isFocusedTabSplit: false,
            targetSize: NSSize(width: 1485, height: 680),
            scaleFactor: 2
        )
        XCTAssertEqual(grid, SessionInitialGridSize(columns: 184, rows: 42))
    }

    func test_splitTab_derivesTheFullWidthGridInsteadOfInheritingOnePanesShare() {
        // The focused pane is the left half (91 columns); the new tab is
        // the full 1485 pt (2970 px) wide.
        let grid = CalyxWindowController.estimatedSingleTerminalGridSize(
            focusedSurfaceSize: surfaceSize(columns: 91, rows: 42),
            isFocusedTabSplit: true,
            targetSize: NSSize(width: 1485, height: 680),
            scaleFactor: 2
        )
        XCTAssertEqual(grid, SessionInitialGridSize(columns: 184, rows: 42))
    }

    func test_splitTab_withoutATargetSize_fallsBackToTheFocusedPanesGrid() {
        let grid = CalyxWindowController.estimatedSingleTerminalGridSize(
            focusedSurfaceSize: surfaceSize(columns: 91, rows: 42),
            isFocusedTabSplit: true,
            targetSize: nil,
            scaleFactor: 2
        )
        XCTAssertEqual(grid, SessionInitialGridSize(columns: 91, rows: 42))
    }

    func test_splitTab_withUnknownCellSize_fallsBackToTheFocusedPanesGrid() {
        var size = surfaceSize(columns: 91, rows: 42)
        size.cell_width_px = 0
        let grid = CalyxWindowController.estimatedSingleTerminalGridSize(
            focusedSurfaceSize: size,
            isFocusedTabSplit: true,
            targetSize: NSSize(width: 1485, height: 680),
            scaleFactor: 2
        )
        XCTAssertEqual(grid, SessionInitialGridSize(columns: 91, rows: 42))
    }

    func test_surfaceWithoutAnEstablishedGrid_yieldsNil() {
        XCTAssertNil(CalyxWindowController.estimatedSingleTerminalGridSize(
            focusedSurfaceSize: surfaceSize(columns: 0, rows: 42),
            isFocusedTabSplit: true,
            targetSize: NSSize(width: 1485, height: 680),
            scaleFactor: 2
        ))
        XCTAssertNil(CalyxWindowController.estimatedSingleTerminalGridSize(
            focusedSurfaceSize: surfaceSize(columns: 91, rows: 0),
            isFocusedTabSplit: false,
            targetSize: nil,
            scaleFactor: 2
        ))
    }
}
