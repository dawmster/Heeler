import Observation
import SwiftUI
import HeelerCore
import HeelerDomain

enum GlassesAction: Hashable {
    case agent(ConsoleAgent.ID)
    case surface(AgentDetailSurface)
    case retryHost(Host.ID)
    case retryTerminal
    case toggleList
}

struct GlassesTarget: Equatable {
    var action: GlassesAction
    var frame: CGRect
    var viewport: String?
}

@MainActor
struct GlassesPaneHandler {
    var scroll: (_ translationY: CGFloat, _ point: CGPoint) -> Void
    var scrollEnded: () -> Void = {}
    var click: (_ point: CGPoint) -> Void
}

@MainActor
@Observable
final class GlassesPointer {
    private(set) var cursor = CGPoint(x: 400, y: 300)
    private(set) var isPressed = false
    private(set) var hoveredAction: GlassesAction?
    private(set) var scrollOffsets: [String: CGFloat] = [:]
    @ObservationIgnored let settings: GlassesSettings
    @ObservationIgnored var perform: (GlassesAction) -> Void = { _ in }
    @ObservationIgnored private(set) var canvasSize = CGSize.zero
    @ObservationIgnored private var targets: [UUID: GlassesTarget] = [:]
    @ObservationIgnored private var viewports: [String: CGRect] = [:]
    @ObservationIgnored private var contentHeights: [String: CGFloat] = [:]
    @ObservationIgnored private var paneHandlers: [String: (owner: ObjectIdentifier, handler: GlassesPaneHandler)] = [:]
    @ObservationIgnored private var scrollingPane: String?
    @ObservationIgnored private var hasPlacedCursor = false
    @ObservationIgnored private var releaseTask: Task<Void, Never>?

    init(settings: GlassesSettings) {
        self.settings = settings
    }

    func canvasDidResize(to size: CGSize) {
        guard size != canvasSize, size.width > 0, size.height > 0 else { return }
        canvasSize = size
        if hasPlacedCursor {
            place(cursor)
        } else {
            hasPlacedCursor = true
            center()
        }
        clampAllScroll()
    }

    func move(by delta: CGSize, pointsPerSecond: CGFloat) {
        let gain = settings.sensitivity * (1 + min(pointsPerSecond / 720, 2.5))
        place(CGPoint(x: cursor.x + delta.width * gain, y: cursor.y + delta.height * gain))
    }

    func center() {
        place(CGPoint(x: canvasSize.width / 2, y: canvasSize.height / 2))
    }

    func scroll(by translationY: CGFloat) {
        guard let pane = scrollingPane ?? hoveredViewport else { return }
        scrollingPane = pane
        let delta = (settings.naturalScrolling ? translationY : -translationY) * 1.5
        if let entry = paneHandlers[pane], let frame = viewports[pane] {
            entry.handler.scroll(delta, CGPoint(x: cursor.x - frame.minX, y: cursor.y - frame.minY))
            return
        }
        setScrollOffset((scrollOffsets[pane] ?? 0) + delta, in: pane)
    }

    func scrollEnded() {
        defer { scrollingPane = nil }
        guard let pane = scrollingPane else { return }
        paneHandlers[pane]?.handler.scrollEnded()
    }

    func click() {
        isPressed = true
        releaseTask?.cancel()
        releaseTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(120))
            guard !Task.isCancelled else { return }
            self?.isPressed = false
        }
        if let hoveredAction {
            perform(hoveredAction)
        } else if let pane = hoveredViewport, let entry = paneHandlers[pane], let frame = viewports[pane] {
            entry.handler.click(CGPoint(x: cursor.x - frame.minX, y: cursor.y - frame.minY))
        }
    }

    func setTarget(_ target: GlassesTarget, for token: UUID) {
        targets[token] = target
        updateHover()
    }

    func removeTarget(_ token: UUID) {
        targets[token] = nil
        updateHover()
    }

    func setViewport(_ frame: CGRect, for id: String) {
        viewports[id] = frame
        clampScroll(id)
        updateHover()
    }

    func removeViewport(_ id: String) {
        viewports[id] = nil
        contentHeights[id] = nil
        updateHover()
    }

    func setContentHeight(_ height: CGFloat, for id: String) {
        contentHeights[id] = height
        clampScroll(id)
    }

    func setPaneHandler(_ handler: GlassesPaneHandler, for id: String, owner: AnyObject) {
        paneHandlers[id] = (ObjectIdentifier(owner), handler)
    }

    func removePaneHandler(for id: String, owner: AnyObject) {
        guard paneHandlers[id]?.owner == ObjectIdentifier(owner) else { return }
        paneHandlers[id] = nil
    }

    private var hoveredViewport: String? {
        viewports.first { $0.value.contains(cursor) }?.key
    }

    private func place(_ point: CGPoint) {
        guard canvasSize != .zero else { return }
        cursor = CGPoint(
            x: min(max(point.x, 0), canvasSize.width - 1),
            y: min(max(point.y, 0), canvasSize.height - 1))
        updateHover()
    }

    private func updateHover() {
        let found = targets.values.first { target in
            guard target.frame.contains(cursor) else { return false }
            guard let viewport = target.viewport else { return true }
            return viewports[viewport]?.contains(cursor) == true
        }?.action
        if found != hoveredAction { hoveredAction = found }
    }

    private func setScrollOffset(_ offset: CGFloat, in pane: String) {
        let overflow = max(0, (contentHeights[pane] ?? 0) - (viewports[pane]?.height ?? 0))
        let clamped = min(0, max(offset, -overflow))
        if scrollOffsets[pane] != clamped { scrollOffsets[pane] = clamped }
    }

    private func clampScroll(_ pane: String) {
        guard let offset = scrollOffsets[pane] else { return }
        setScrollOffset(offset, in: pane)
    }

    private func clampAllScroll() {
        for pane in scrollOffsets.keys { clampScroll(pane) }
    }
}

enum GlassesSpace {
    static let name = "glasses"
}

extension EnvironmentValues {
    @Entry var glassesViewport: String? = nil
}

private struct GlassesTargetModifier: ViewModifier {
    let action: GlassesAction
    @Environment(GlassesPointer.self) private var pointer
    @Environment(\.glassesViewport) private var viewport
    @State private var token = UUID()

    func body(content: Content) -> some View {
        content
            .onGeometryChange(for: CGRect.self) {
                $0.frame(in: .named(GlassesSpace.name))
            } action: { frame in
                pointer.setTarget(GlassesTarget(action: action, frame: frame, viewport: viewport), for: token)
            }
            .onDisappear { pointer.removeTarget(token) }
    }
}

private struct GlassesViewportModifier: ViewModifier {
    let id: String
    @Environment(GlassesPointer.self) private var pointer

    func body(content: Content) -> some View {
        content
            .onGeometryChange(for: CGRect.self) {
                $0.frame(in: .named(GlassesSpace.name))
            } action: { frame in
                pointer.setViewport(frame, for: id)
            }
            .onDisappear { pointer.removeViewport(id) }
    }
}

extension View {
    func glassesTarget(_ action: GlassesAction) -> some View {
        modifier(GlassesTargetModifier(action: action)).id(action)
    }

    func glassesViewport(_ id: String) -> some View {
        modifier(GlassesViewportModifier(id: id))
    }
}

struct GlassesScrollView<Content: View>: View {
    let id: String
    @ViewBuilder let content: Content
    @Environment(GlassesPointer.self) private var pointer

    var body: some View {
        Color.clear
            .overlay(alignment: .top) {
                content
                    .fixedSize(horizontal: false, vertical: true)
                    .onGeometryChange(for: CGFloat.self) {
                        $0.size.height
                    } action: { height in
                        pointer.setContentHeight(height, for: id)
                    }
                    .offset(y: pointer.scrollOffsets[id] ?? 0)
            }
            .clipped()
            .environment(\.glassesViewport, id)
            .glassesViewport(id)
    }
}

struct GlassesCursor: View {
    @Environment(GlassesPointer.self) private var pointer

    var body: some View {
        let side: CGFloat = pointer.isPressed ? 20 : 26
        Circle()
            .fill(.white.opacity(pointer.isPressed ? 0.95 : 0.75))
            .overlay(Circle().stroke(.black.opacity(0.7), lineWidth: 2))
            .frame(width: side, height: side)
            .animation(.easeOut(duration: 0.08), value: pointer.isPressed)
            .position(pointer.cursor)
            .allowsHitTesting(false)
    }
}
