import AppKit
import XCTest
@testable import MemoLine

final class InteractionTests: XCTestCase {
    @MainActor
    func testMarkedChineseTextPublishesOnlyAfterConfirmation() {
        let editor = MemoInputView(frame: .zero)
        editor.string = "備忘 🌿 "
        let end = NSRange(location: (editor.string as NSString).length, length: 0)
        editor.setSelectedRange(end)
        var commits: [String] = []
        editor.onCommit = { commits.append($0) }
        let currentSelection = NSRange(location: NSNotFound, length: 0)

        editor.setMarkedText("zhong", selectedRange: NSRange(location: 5, length: 0),
                             replacementRange: currentSelection)
        XCTAssertTrue(editor.hasMarkedText())
        XCTAssertEqual(editor.string, "備忘 🌿 zhong")
        XCTAssertTrue(commits.isEmpty)

        editor.setMarkedText("中", selectedRange: NSRange(location: 1, length: 0),
                             replacementRange: currentSelection)
        XCTAssertTrue(commits.isEmpty)
        editor.insertText("中文", replacementRange: currentSelection)
        XCTAssertFalse(editor.hasMarkedText())
        XCTAssertEqual(commits, ["備忘 🌿 中文"])

        editor.setMarkedText("筆記", selectedRange: NSRange(location: 2, length: 0),
                             replacementRange: currentSelection)
        editor.unmarkText()
        editor.unmarkText()
        XCTAssertEqual(commits, ["備忘 🌿 中文", "備忘 🌿 中文筆記"])
    }

    @MainActor
    func testDragExportsUnicodeAndOnlyAllowsExternalCopy() {
        let text = "中文 🌿\nMemo"
        let item = GrabView.dragPasteboardItem(for: text)
        XCTAssertEqual(item.string(forType: .string), text)
        XCTAssertEqual(GrabView.operation(for: .outsideApplication), .copy)
        XCTAssertEqual(GrabView.operation(for: .withinApplication), [])
    }

    @MainActor
    func testEmptyCardDragRestoresOrderAndSuppressesClickOutside() throws {
        _ = NSApplication.shared
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }

        let line = Line(storeURL: directory.appendingPathComponent("memos.json"), playsSounds: false)
        line.panelWidth = 720
        line.visibleCount = 4
        let id = line.add()
        let other = line.add(text: "second")
        let card = GrabView(frame: NSRect(x: 80, y: 20, width: 120, height: 100))
        card.line = line
        card.memo = try XCTUnwrap(line.memos.first)
        let content = NSView(frame: NSRect(x: 0, y: 0, width: line.panelWidth, height: 150))
        let panel = LinePanel(content: content)
        panel.setContentSize(NSSize(width: line.panelWidth, height: 150))
        content.addSubview(card)
        let start = NSPoint(x: 140, y: 65)

        card.mouseDown(with: try mouse(.leftMouseDown, at: start, in: panel))
        XCTAssertEqual(line.pressedID, id)
        let secondSlot = Layout.x(index: 1, count: 2, width: line.panelWidth,
                                  visible: line.visibleCount, scroll: 0)
        card.mouseDragged(with: try mouse(.leftMouseDragged, at: NSPoint(x: secondSlot, y: start.y), in: panel))
        XCTAssertEqual(line.memos.map(\.id), [other, id])
        XCTAssertEqual(line.reorderID, id)
        card.mouseDragged(with: try mouse(.leftMouseDragged, at: NSPoint(x: start.x, y: -20), in: panel))
        XCTAssertNil(line.pressedID)
        card.mouseUp(with: try mouse(.leftMouseUp, at: NSPoint(x: start.x, y: -20), in: panel))
        XCTAssertNil(line.editingID)
        XCTAssertNil(line.draggingID)
        XCTAssertNil(line.reorderID)
        XCTAssertEqual(line.memos.map(\.id), [id, other])

        card.mouseDown(with: try mouse(.leftMouseDown, at: start, in: panel))
        card.mouseDragged(with: try mouse(.leftMouseDragged, at: NSPoint(x: secondSlot, y: start.y), in: panel))
        card.mouseUp(with: try mouse(.leftMouseUp, at: NSPoint(x: secondSlot, y: start.y), in: panel))
        XCTAssertNil(line.reorderID)
        let reloaded = Line(storeURL: directory.appendingPathComponent("memos.json"), playsSounds: false)
        XCTAssertEqual(reloaded.memos.map(\.id), [other, id])

        card.mouseDown(with: try mouse(.leftMouseDown, at: start, in: panel))
        card.mouseUp(with: try mouse(.leftMouseUp, at: start, in: panel))
        XCTAssertEqual(line.editingID, id)
    }

    @MainActor
    func testPanelRepositionsOnCurrentDisplayWithoutOrderingIn() throws {
        _ = NSApplication.shared
        let screens = NSScreen.screens
        try XCTSkipIf(screens.isEmpty, "No WindowServer displays")
        let panel = LinePanel(content: NSView())
        for screen in screens {
            panel.placeOnScreen(screen)
            let placedFrame = panel.frame
            panel.setFrameOrigin(NSPoint(x: placedFrame.minX + 50, y: placedFrame.minY - 30))

            panel.screenParametersChanged()

            XCTAssertEqual(panel.placementScreen, screen)
            XCTAssertEqual(panel.frame, placedFrame)
            XCTAssertEqual(panel.frame.maxY, screen.visibleFrame.maxY)
        }
        XCTAssertFalse(panel.isVisible)
        XCTAssertFalse(panel.canBecomeKey)
    }

    @MainActor
    func testImmediateRevealCancelsPendingRetraction() {
        _ = NSApplication.shared
        let panel = LinePanel(content: NSView())
        panel.alphaValue = 0
        panel.collectionBehavior = [.ignoresCycle]
        panel.setContentSize(NSSize(width: 1, height: 1))
        defer { panel.orderOut(nil) }

        panel.showLine()
        XCTAssertTrue(panel.isVisible)
        panel.retractLine()
        panel.showLine()
        RunLoop.main.run(until: Date().addingTimeInterval(0.4))
        XCTAssertTrue(panel.isVisible)
        XCTAssertFalse(panel.isKeyWindow)

        panel.retractLine()
        RunLoop.main.run(until: Date().addingTimeInterval(0.4))
        XCTAssertFalse(panel.isVisible)
        XCTAssertTrue(panel.ignoresMouseEvents)
    }

    @MainActor
    private func mouse(_ type: NSEvent.EventType, at point: NSPoint, in panel: LinePanel) throws -> NSEvent {
        try XCTUnwrap(NSEvent.mouseEvent(with: type, location: point, modifierFlags: [],
                                       timestamp: 0, windowNumber: panel.windowNumber,
                                       context: nil, eventNumber: 0, clickCount: 1, pressure: 1))
    }
}
