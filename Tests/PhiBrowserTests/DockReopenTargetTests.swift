// Copyright 2026 Phinomenon Inc.
//
// Use of this source code is governed by an Apache license that can be
// found in the LICENSE file.

import XCTest
@testable import Phi

final class DockReopenTargetTests: XCTestCase {
    private func candidate(visible: Bool = true, minimized: Bool = false, active: Bool = false, agent: Bool = false) -> DockReopenTarget {
        DockReopenTarget(isVisible: visible, isMiniaturized: minimized, isOnActiveSpace: active, isAgentSpace: agent)
    }

    func testActiveDesktopBeatsFrontmostOffDesktop() {
        XCTAssertEqual(DockReopenTarget.choose(from: [candidate(), candidate(active: true)]), 1)
    }

    func testVisibleOffDesktopBeatsMinimized() {
        XCTAssertEqual(DockReopenTarget.choose(from: [candidate(visible: false, minimized: true), candidate()]), 1)
    }

    func testFrontmostMinimizedWins() {
        XCTAssertEqual(DockReopenTarget.choose(from: [candidate(visible: false, minimized: true), candidate(visible: false, minimized: true)]), 0)
    }

    func testNormalShellBeatsAgentInEitherPosition() {
        let agent = candidate(active: true, agent: true)
        let normal = candidate(visible: false, minimized: true)
        XCTAssertEqual(DockReopenTarget.choose(from: [agent, normal]), 1)
        XCTAssertEqual(DockReopenTarget.choose(from: [normal, agent]), 0)
    }

    func testAgentShellIsFallback() {
        XCTAssertEqual(DockReopenTarget.choose(from: [candidate(agent: true)]), 0)
    }

    func testIneligibleShellsAreSkipped() {
        XCTAssertEqual(DockReopenTarget.choose(from: [candidate(visible: false), candidate(agent: true)]), 1)
        XCTAssertNil(DockReopenTarget.choose(from: [candidate(visible: false)]))
    }

    func testEmptyListReturnsNil() {
        XCTAssertNil(DockReopenTarget.choose(from: []))
    }
}
