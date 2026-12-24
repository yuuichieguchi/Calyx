//
//  NestedTabGroupsTests.swift
//  CalyxTests
//
//  Model and persistence coverage for one-level nested tab groups (#62):
//  - canonicalizeGroups clamps orphan/self/depth>1/cycle parent links and orders pre-order
//  - addGroup places child groups contiguously after parent's existing children
//  - totalTabCount(in:) and unreadNotificationCount(in:) aggregate direct + child tabs
//  - removeTab retains a 0-direct-tab parent while it still has children, migrates
//    activeGroupID to a child, and cascades parent removal when the last child empties
//  - moveTab moving a parent's sole direct tab into its own child keeps the parent alive;
//    moving the last child's sole tab out cascades removal of the 0-direct-tab parent
//  - moveGroup moves a top-level parent with its children as one block and reorders
//    sibling subgroups inside a parent
//  - nextGroup / previousGroup skip 0-direct-tab parent containers
//  - SessionSnapshot round-trips parentGroupID, omits key when nil, decodes legacy JSON
//    without parentGroupID as nil, and removingEmptyTabGroups preserves 0-direct-tab parents
//

import XCTest
@testable import Calyx

@MainActor
final class NestedTabGroupsTests: XCTestCase {

    // MARK: - Canonicalization

    func test_canonicalizeGroups_clampsOrphanSelfDepthAndOrdersPreOrder() {
        let orphan = TabGroup(name: "Orphan", tabs: [Tab(title: "o")], parentGroupID: UUID())
        let selfRefID = UUID()
        let selfRef = TabGroup(id: selfRefID, name: "Self", tabs: [Tab(title: "s")], parentGroupID: selfRefID)
        let root = TabGroup(name: "Root", tabs: [])
        let child = TabGroup(name: "Child", tabs: [Tab(title: "c")], parentGroupID: root.id)
        let grandChild = TabGroup(name: "Grand", tabs: [Tab(title: "g")], parentGroupID: child.id)
        let other = TabGroup(name: "Other", tabs: [Tab(title: "x")])

        let canonical = WindowSession.canonicalizeGroups([child, grandChild, other, root, orphan, selfRef])

        XCTAssertNil(orphan.parentGroupID)
        XCTAssertNil(selfRef.parentGroupID)
        XCTAssertNil(grandChild.parentGroupID)
        XCTAssertEqual(child.parentGroupID, root.id)
        XCTAssertEqual(canonical.map(\.id), [grandChild.id, other.id, root.id, child.id, orphan.id, selfRef.id])
    }

    func test_canonicalizeGroups_breaksParentCycle() {
        let idA = UUID()
        let idB = UUID()
        let groupA = TabGroup(id: idA, name: "A", tabs: [Tab(title: "a")], parentGroupID: idB)
        let groupB = TabGroup(id: idB, name: "B", tabs: [Tab(title: "b")], parentGroupID: idA)

        let canonical = WindowSession.canonicalizeGroups([groupA, groupB])

        XCTAssertNil(groupA.parentGroupID)
        XCTAssertNil(groupB.parentGroupID)
        XCTAssertEqual(canonical.map(\.id), [idA, idB])
    }

    // MARK: - addGroup & Aggregation

    func test_addGroup_insertsChildrenContiguouslyAfterParent() {
        let p1 = TabGroup(name: "P1", tabs: [Tab(title: "p1")])
        let p2 = TabGroup(name: "P2", tabs: [Tab(title: "p2")])
        let session = WindowSession(groups: [p1, p2], activeGroupID: p1.id)

        let c1 = TabGroup(name: "C1", tabs: [Tab(title: "c1")], parentGroupID: p1.id)
        let c2 = TabGroup(name: "C2", tabs: [Tab(title: "c2")], parentGroupID: p1.id)
        session.addGroup(c1)
        session.addGroup(c2)

        XCTAssertEqual(session.groups.map(\.id), [p1.id, c1.id, c2.id, p2.id])
        XCTAssertEqual(session.topLevelGroups.map(\.id), [p1.id, p2.id])
        XCTAssertEqual(session.childGroups(of: p1.id).map(\.id), [c1.id, c2.id])
        XCTAssertTrue(session.parentGroup(of: c1) === p1)
    }

    func test_totalTabCountAndUnreadNotificationCount_aggregateDirectAndChildTabs() {
        let orch = Tab(title: "Orchestrator")
        orch.unreadNotifications = 1
        let w1 = Tab(title: "W1")
        w1.unreadNotifications = 2
        let w2 = Tab(title: "W2")
        let w3 = Tab(title: "W3")
        w3.unreadNotifications = 3

        let parent = TabGroup(name: "Project", isCollapsed: true, tabs: [orch], activeTabID: orch.id)
        let child = TabGroup(name: "Agents", isCollapsed: true, tabs: [w1, w2, w3], activeTabID: w1.id, parentGroupID: parent.id)
        let session = WindowSession(groups: [parent, child], activeGroupID: parent.id)

        XCTAssertEqual(session.totalTabCount(in: parent), 4)
        XCTAssertEqual(session.totalTabCount(in: child), 3)
        XCTAssertEqual(session.unreadNotificationCount(in: parent), 6)
        XCTAssertEqual(session.unreadNotificationCount(in: child), 5)
        XCTAssertEqual(session.totalTabCount, 4)
    }

    // MARK: - removeTab & Cascade Cleanup

    func test_removeTab_keepsEmptyParentWhileChildExists_thenCascadesWhenChildEmpties() {
        let pTab = Tab(title: "Orch")
        let cTab = Tab(title: "Worker")
        let parent = TabGroup(name: "Project", tabs: [pTab], activeTabID: pTab.id)
        let child = TabGroup(name: "Agents", tabs: [cTab], activeTabID: cTab.id, parentGroupID: parent.id)
        let otherTab = Tab(title: "Other")
        let other = TabGroup(name: "Other", tabs: [otherTab], activeTabID: otherTab.id)
        let session = WindowSession(groups: [parent, child, other], activeGroupID: parent.id)

        let res1 = session.removeTab(id: pTab.id, fromGroup: parent.id)
        if case .switchedGroup(let gid, let tid) = res1 {
            XCTAssertEqual(gid, child.id)
            XCTAssertEqual(tid, cTab.id)
        } else {
            XCTFail("Expected .switchedGroup to child, got \(res1)")
        }
        XCTAssertEqual(session.groups.map(\.id), [parent.id, child.id, other.id])
        XCTAssertTrue(parent.tabs.isEmpty)
        XCTAssertEqual(session.activeGroupID, child.id)

        let res2 = session.removeTab(id: cTab.id, fromGroup: child.id)
        if case .switchedGroup(let gid, let tid) = res2 {
            XCTAssertEqual(gid, other.id)
            XCTAssertEqual(tid, otherTab.id)
        } else {
            XCTFail("Expected .switchedGroup to other, got \(res2)")
        }
        XCTAssertEqual(session.groups.map(\.id), [other.id])
        XCTAssertEqual(session.activeGroupID, other.id)
    }

    // MARK: - moveTab

    func test_moveTab_parentSoleTabIntoOwnChild_keepsParentAlive() {
        let pTab = Tab(title: "Orch")
        let cTab = Tab(title: "Worker")
        let parent = TabGroup(name: "Project", tabs: [pTab], activeTabID: pTab.id)
        let child = TabGroup(name: "Agents", tabs: [cTab], activeTabID: cTab.id, parentGroupID: parent.id)
        let session = WindowSession(groups: [parent, child], activeGroupID: parent.id)

        XCTAssertTrue(session.moveTab(id: pTab.id, toGroup: child.id, at: child.tabs.count))

        XCTAssertEqual(session.groups.map(\.id), [parent.id, child.id])
        XCTAssertTrue(parent.tabs.isEmpty)
        XCTAssertEqual(child.tabs.map(\.id), [cTab.id, pTab.id])
        XCTAssertEqual(session.activeGroupID, child.id)
        XCTAssertEqual(child.activeTabID, pTab.id)
    }

    func test_moveTab_lastChildSoleTabOut_cascadesEmptyParentRemoval() {
        let cTab = Tab(title: "Worker")
        let otherTab = Tab(title: "Other")
        let parent = TabGroup(name: "Project", tabs: [])
        let child = TabGroup(name: "Agents", tabs: [cTab], activeTabID: cTab.id, parentGroupID: parent.id)
        let other = TabGroup(name: "Other", tabs: [otherTab], activeTabID: otherTab.id)
        let session = WindowSession(groups: [parent, child, other], activeGroupID: child.id)

        XCTAssertTrue(session.moveTab(id: cTab.id, toGroup: other.id, at: other.tabs.count))

        XCTAssertEqual(session.groups.map(\.id), [other.id])
        XCTAssertEqual(session.activeGroupID, other.id)
        XCTAssertEqual(other.activeTabID, cTab.id)
    }

    // MARK: - moveGroup

    func test_moveGroup_topLevelCarriesChildrenAsBlock_andSubgroupReordersAmongSiblings() {
        let p1 = TabGroup(name: "P1", tabs: [Tab(title: "p1")])
        let c1 = TabGroup(name: "C1", tabs: [Tab(title: "c1")], parentGroupID: p1.id)
        let c2 = TabGroup(name: "C2", tabs: [Tab(title: "c2")], parentGroupID: p1.id)
        let p2 = TabGroup(name: "P2", tabs: [Tab(title: "p2")])
        let session = WindowSession(groups: [p1, c1, c2, p2], activeGroupID: c1.id)

        session.moveGroup(id: c2.id, toSiblingIndex: 0)
        XCTAssertEqual(session.groups.map(\.id), [p1.id, c2.id, c1.id, p2.id])
        XCTAssertEqual(session.activeGroupID, c1.id)

        session.moveGroup(fromIndex: 0, toIndex: 1)
        XCTAssertEqual(session.groups.map(\.id), [p2.id, p1.id, c2.id, c1.id])
        XCTAssertEqual(session.activeGroupID, c1.id)
    }

    // MARK: - Group Navigation

    func test_nextAndPreviousGroup_skipZeroDirectTabParentContainers() {
        let c1 = TabGroup(name: "C1", tabs: [Tab(title: "c1")])
        let parent = TabGroup(name: "Container", tabs: [])
        c1.parentGroupID = parent.id
        let other = TabGroup(name: "Other", tabs: [Tab(title: "o1")])
        let session = WindowSession(groups: [parent, c1, other], activeGroupID: c1.id)

        session.nextGroup()
        XCTAssertEqual(session.activeGroupID, other.id)

        session.nextGroup()
        XCTAssertEqual(session.activeGroupID, c1.id)

        session.previousGroup()
        XCTAssertEqual(session.activeGroupID, other.id)
    }

    // MARK: - Persistence (SessionSnapshot)

    func test_tabGroupSnapshot_omitsParentGroupIDWhenNil_andRoundTripsWhenPresent() throws {
        let parentID = UUID()
        let top = TabGroup(name: "Top", tabs: [Tab(title: "t")])
        let child = TabGroup(name: "Child", isCollapsed: true, tabs: [Tab(title: "c")], parentGroupID: parentID)

        let topData = try JSONEncoder().encode(top.snapshot())
        let topJSON = try XCTUnwrap(JSONSerialization.jsonObject(with: topData) as? [String: Any])
        XCTAssertFalse(topJSON.keys.contains("parentGroupID"))

        let childSnap = child.snapshot()
        let childData = try JSONEncoder().encode(childSnap)
        let decodedChildSnap = try JSONDecoder().decode(TabGroupSnapshot.self, from: childData)
        XCTAssertEqual(decodedChildSnap.parentGroupID, parentID)
        let restoredChild = TabGroup(snapshot: decodedChildSnap)
        XCTAssertEqual(restoredChild.parentGroupID, parentID)
        XCTAssertTrue(restoredChild.isCollapsed)
    }

    func test_tabGroupSnapshot_legacyJSONWithoutParentGroupID_decodesNil() throws {
        let json = """
        {
            "id": "00000000-0000-0000-0000-000000000010",
            "name": "Legacy",
            "color": "blue",
            "tabs": [],
            "activeTabID": null,
            "isCollapsed": false
        }
        """
        let decoded = try JSONDecoder().decode(TabGroupSnapshot.self, from: Data(json.utf8))
        XCTAssertNil(decoded.parentGroupID)
    }

    func test_windowSnapshot_removingEmptyTabGroups_keepsZeroDirectTabParentWithChild_andMigratesActiveGroup() {
        let childTab = TabSnapshot(title: "Worker")
        let parent = TabGroupSnapshot(name: "Project", tabs: [], activeTabID: nil, isCollapsed: false)
        let child = TabGroupSnapshot(name: "Agents", tabs: [childTab], activeTabID: childTab.id, isCollapsed: true, parentGroupID: parent.id)
        let emptyChild = TabGroupSnapshot(name: "EmptyAgents", tabs: [], activeTabID: nil, isCollapsed: false, parentGroupID: parent.id)
        let emptyTop = TabGroupSnapshot(name: "EmptyTop", tabs: [], activeTabID: nil, isCollapsed: false)

        let windowSnap = WindowSnapshot(
            groups: [emptyTop, child, emptyChild, parent],
            activeGroupID: parent.id
        )

        let cleaned = windowSnap.removingEmptyTabGroups()
        XCTAssertNotNil(cleaned)
        XCTAssertEqual(cleaned?.groups.map(\.id), [parent.id, child.id])
        XCTAssertEqual(cleaned?.activeGroupID, child.id)
    }
}
