import GhosttyKit
import GhosttyTerminal
import SwiftUI
import UIKit
import HeelerCore
import HeelerDomain

extension HeelerTerminalView {
    func glassesClick(at point: CGPoint) {
        guard isLocalInputEnabled, !holdsUserInput, isMouseCaptured else { return }
        sendMousePos(x: Double(point.x), y: Double(point.y))
        sendMouseButton(state: GHOSTTY_MOUSE_PRESS, button: GHOSTTY_MOUSE_LEFT)
        sendMouseButton(state: GHOSTTY_MOUSE_RELEASE, button: GHOSTTY_MOUSE_LEFT)
    }
}

struct GlassesTerminalTheme {
    let theme: TerminalTheme
    let colors: TerminalThemeColors?

    @MainActor
    init(themes: TerminalThemeSettings, look: GlassesSettings.Look) {
        guard look == .black else {
            theme = themes.terminalTheme(for: .light)
            colors = themes.colors(for: .light)
            return
        }
        let option = themes.selection(for: .dark)
        let isDark = option.chromeColorScheme(for: .dark) == .dark
        let source = isDark ? option.packedTheme(isDark: true) : nil
        guard let packed = source ?? TerminalThemeOption.followSystem.packedTheme(isDark: true) else {
            theme = themes.terminalTheme(for: .dark)
            colors = themes.colors(for: .dark)
            return
        }
        let black = PackedTerminalTheme(
            name: packed.name, bg: 0x000000, fg: packed.fg, cursor: packed.cursor, cursorText: packed.cursorText,
            selBg: packed.selBg, selFg: packed.selFg,
            p0: packed.p0, p1: packed.p1, p2: packed.p2, p3: packed.p3,
            p4: packed.p4, p5: packed.p5, p6: packed.p6, p7: packed.p7,
            p8: packed.p8, p9: packed.p9, p10: packed.p10, p11: packed.p11,
            p12: packed.p12, p13: packed.p13, p14: packed.p14, p15: packed.p15)
        let configuration = black.materialize().toTerminalConfiguration()
        theme = TerminalTheme(light: configuration, dark: configuration)
        colors = TerminalThemeColors(packed: black)
    }
}

struct GlassesTerminalPane: UIViewRepresentable {
    static let paneID = "terminal"
    private static let controller = TerminalController()

    let session: GlassesSession
    let entry: AgentTerminalCache.Entry
    let theme: GlassesTerminalTheme
    let fontSize: Float
    let fontFamily: String?
    let acceptsTyping: Bool

    static func fontSize(canvas: CGSize, scale: Double) -> Float {
        TerminalZoomSettings.clamped(Float(canvas.height / 60 * scale))
    }

    func makeCoordinator() -> Coordinator { Coordinator(pointer: session.pointer) }

    func makeUIView(context: Context) -> HeelerTerminalView {
        let attach = entry.attach
        var isKept = true
        let view = entry.surfaceRetention.surface(for: attach.terminalFeed) {
            isKept = false
            return TerminalScreenView.makeConfiguredTerminal(terminalController: Self.controller)
        }
        connect(view)
        apply(to: view)
        session.keyboard.terminal = view
        view.onOpenLink = { [weak session] url in session?.pendingLink = url }
        view.setKeyboardMode(.text)
        view.setTextInputStyle(.terminal)
        view.setSurfaceVisible(true)
        view.onCellPixelsChange = { [weak feed = attach.terminalFeed] width, height in
            feed?.updateDisplayFacts { $0.cell = .init(width: width, height: height) }
        }
        attach.terminalFeed.attach(view)
        if isKept {
            view.reportViewportTextSoon()
            view.reportGridSoon()
        }
        session.pointer.setPaneHandler(
            GlassesPaneHandler(
                scroll: { [weak view] translationY, point in
                    _ = view?.scrollTouch(translationY: translationY, at: point)
                },
                click: { [weak session] point in session?.click(terminalAt: point) }),
            for: Self.paneID, owner: context.coordinator)
        return view
    }

    func updateUIView(_ view: HeelerTerminalView, context: Context) {
        connect(view)
        apply(to: view)
    }

    static func dismantleUIView(_ view: HeelerTerminalView, coordinator: Coordinator) {
        coordinator.pointer.removePaneHandler(for: paneID, owner: coordinator)
    }

    private func connect(_ view: HeelerTerminalView) {
        let attach = entry.attach
        let terminalID = attach.terminalID
        view.updateCallbacks(
            onSizeChanged: { attach.viewDidResize(cols: $0, rows: $1) },
            onViewportTextChanged: { attach.viewportTextDidChange($0, from: terminalID) },
            onSend: { attach.send($0) },
            onScroll: { attach.scroll($0, rows: $1) },
            onPaste: { attach.requestPaste($0, bracketedPaste: $1) })
    }

    private func apply(to view: HeelerTerminalView) {
        view.applyTheme(theme.theme)
        view.applyFontSize(fontSize)
        view.applyFontFamily(fontFamily)
        view.setLocalInputEnabled(true)
        view.setUserInputHeld(!acceptsTyping)
        view.setRemoteScrollEnabled(acceptsTyping)
        guard let colors = theme.colors else { return }
        entry.attach.terminalFeed.updateDisplayFacts {
            $0.foreground = colors.foreground
            $0.background = colors.background
            $0.cursor = colors.cursor
        }
    }

    @MainActor
    final class Coordinator {
        let pointer: GlassesPointer

        init(pointer: GlassesPointer) {
            self.pointer = pointer
        }
    }
}
