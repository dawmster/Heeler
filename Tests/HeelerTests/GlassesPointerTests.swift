import CoreGraphics
import Foundation
import Testing
@testable import Heeler

@MainActor
struct GlassesPointerTests {
    private final class Owner {}

    private func makePointer() throws -> GlassesPointer {
        let defaults = InMemoryUserDefaults()
        let settings = GlassesSettings(defaults: defaults)
        settings.sensitivity = 1
        let pointer = GlassesPointer(settings: settings)
        pointer.canvasDidResize(to: CGSize(width: 1000, height: 500))
        return pointer
    }

    @Test func startsCenteredAndStaysOnTheCanvas() throws {
        let pointer = try makePointer()
        #expect(pointer.cursor == CGPoint(x: 500, y: 250))
        pointer.move(by: CGSize(width: 5000, height: -5000), pointsPerSecond: 0)
        #expect(pointer.cursor == CGPoint(x: 999, y: 0))
        pointer.canvasDidResize(to: CGSize(width: 400, height: 300))
        #expect(pointer.cursor == CGPoint(x: 399, y: 0))
        pointer.center()
        #expect(pointer.cursor == CGPoint(x: 200, y: 150))
    }

    @Test func accelerationFollowsFingerSpeedNotTheNumberOfEvents() throws {
        let once = try makePointer()
        let often = try makePointer()
        once.move(by: CGSize(width: 40, height: 20), pointsPerSecond: 720)
        for _ in 0..<10 { often.move(by: CGSize(width: 4, height: 2), pointsPerSecond: 720) }
        #expect(once.cursor == CGPoint(x: 580, y: 290))
        #expect(abs(once.cursor.x - often.cursor.x) < 0.001)
        #expect(abs(once.cursor.y - often.cursor.y) < 0.001)
    }

    @Test func clickPerformsOnlyTheTargetUnderTheCursor() throws {
        let pointer = try makePointer()
        var performed: [GlassesAction] = []
        pointer.perform = { performed.append($0) }
        pointer.click()
        #expect(performed.isEmpty)
        let token = UUID()
        pointer.setTarget(
            GlassesTarget(action: .toggleList, frame: CGRect(x: 450, y: 200, width: 100, height: 100)), for: token)
        #expect(pointer.hoveredAction == .toggleList)
        pointer.click()
        #expect(performed == [.toggleList])
        pointer.removeTarget(token)
        pointer.click()
        #expect(performed == [.toggleList])
    }

    @Test func aTargetScrolledOutOfItsViewportIsNotClickable() throws {
        let pointer = try makePointer()
        pointer.setViewport(CGRect(x: 0, y: 0, width: 1000, height: 200), for: "agents")
        pointer.setTarget(
            GlassesTarget(
                action: .retryTerminal, frame: CGRect(x: 0, y: 0, width: 1000, height: 500), viewport: "agents"),
            for: UUID())
        #expect(pointer.hoveredAction == nil)
        pointer.move(by: CGSize(width: 0, height: -60), pointsPerSecond: 0)
        #expect(pointer.hoveredAction == .retryTerminal)
    }

    @Test func scrollStopsAtBothEnds() throws {
        let pointer = try makePointer()
        pointer.setViewport(CGRect(x: 0, y: 0, width: 1000, height: 500), for: "agents")
        pointer.setContentHeight(800, for: "agents")
        pointer.scroll(by: 100)
        #expect(pointer.scrollOffsets["agents"] ?? 0 == 0)
        pointer.scroll(by: -1000)
        #expect(pointer.scrollOffsets["agents"] == -300)
        pointer.setContentHeight(600, for: "agents")
        #expect(pointer.scrollOffsets["agents"] == -100)
    }

    @Test func aPaneGetsClicksAndScrollsInItsOwnCoordinates() throws {
        let pointer = try makePointer()
        let owner = Owner()
        var clicks: [CGPoint] = []
        var scrolls: [CGFloat] = []
        var ends = 0
        pointer.setViewport(CGRect(x: 300, y: 100, width: 700, height: 400), for: "terminal")
        pointer.setPaneHandler(
            GlassesPaneHandler(
                scroll: { translation, _ in scrolls.append(translation) },
                scrollEnded: { ends += 1 },
                click: { clicks.append($0) }),
            for: "terminal", owner: owner)
        pointer.click()
        pointer.scroll(by: 10)
        pointer.scrollEnded()
        #expect(clicks == [CGPoint(x: 200, y: 150)])
        #expect(scrolls == [15])
        #expect(ends == 1)
    }

    @Test func aReplacedPaneCannotRemoveItsReplacement() throws {
        let pointer = try makePointer()
        let old = Owner()
        let new = Owner()
        var clicks = 0
        pointer.setViewport(CGRect(x: 0, y: 0, width: 1000, height: 500), for: "terminal")
        pointer.setPaneHandler(GlassesPaneHandler(scroll: { _, _ in }, click: { _ in }), for: "terminal", owner: old)
        pointer.setPaneHandler(
            GlassesPaneHandler(scroll: { _, _ in }, click: { _ in clicks += 1 }), for: "terminal", owner: new)
        pointer.removePaneHandler(for: "terminal", owner: old)
        pointer.click()
        #expect(clicks == 1)
        pointer.removePaneHandler(for: "terminal", owner: new)
        pointer.click()
        #expect(clicks == 1)
    }

    @Test func settingsPersistAndStayInRange() throws {
        let defaults = InMemoryUserDefaults()
        let settings = GlassesSettings(defaults: defaults)
        #expect(settings.look == .black)
        settings.look = .light
        settings.textScale = 1.4
        #expect(GlassesSettings(defaults: defaults).look == .light)
        #expect(GlassesSettings(defaults: defaults).textScale == 1.4)
        defaults.set(99.0, forKey: "glasses-text-scale")
        #expect(GlassesSettings(defaults: defaults).textScale == 2)
    }
}
