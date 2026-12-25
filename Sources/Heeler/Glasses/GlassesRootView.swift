import SwiftUI
import UIKit
import HeelerCore
import HeelerDomain

struct GlassesMetrics: Equatable {
    let canvas: CGSize
    let textScale: Double

    var text: CGFloat { max(11, canvas.height / 54 * textScale) }
    var listWidth: CGFloat { min(canvas.width * 0.4, max(canvas.width * 0.24, text * 17)) }
    var padding: CGFloat { text * 0.7 }

    var dynamicTypeSize: DynamicTypeSize {
        DynamicTypeSize.allCases.min {
            abs(ChatTextSettings.bodyPointSize(at: $0) - text) < abs(ChatTextSettings.bodyPointSize(at: $1) - text)
        } ?? .large
    }
}

struct GlassesRootView: View {
    let display: GlassesDisplay
    let settings: GlassesSettings

    private var isBlack: Bool { settings.look == .black }

    var body: some View {
        GeometryReader { geometry in
            ZStack {
                isBlack ? Color.black : Color.white
                if let session = display.session {
                    GlassesWindow(
                        session: session,
                        metrics: GlassesMetrics(canvas: geometry.size, textScale: settings.textScale))
                    GlassesCursor()
                        .environment(session.pointer)
                        .onChange(of: geometry.size, initial: true) { _, size in
                            session.pointer.canvasDidResize(to: size)
                        }
                        .id(ObjectIdentifier(session))
                } else {
                    GlassesNotice(
                        title: String(localized: "Heeler Is Open on iPhone"),
                        message: display.phoneShowsApp
                            ? String(localized: "Tap Back to Touchpad on iPhone to use the glasses.") : nil,
                        systemImage: "iphone")
                }
            }
            .coordinateSpace(name: GlassesSpace.name)
        }
        .ignoresSafeArea()
        .environment(\.colorScheme, isBlack ? .dark : .light)
        .environment(\.themeAppearance, isBlack ? .dark : .light)
        .environment(\.themeColors, isBlack ? .glassesBlack : .system)
        .environment(\.scenePhase, .active)
    }
}

extension ThemeColors {
    static let glassesBlack = ThemeColors(
        colorScheme: .dark, background: .black, raised: Color(white: 0.11),
        diffSurface: .theme(
            background: .black, hunkBand: UIColor(white: 0.11, alpha: 1), style: .dark))
}

struct GlassesNotice: View {
    let title: String
    var message: String?
    let systemImage: String

    var body: some View {
        VStack(spacing: 14) {
            Image(systemName: systemImage)
                .font(.system(size: 44))
                .foregroundStyle(.secondary)
            Text(title).font(.system(size: 26, weight: .semibold))
            if let message {
                Text(message)
                    .font(.system(size: 19))
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            }
        }
        .frame(maxWidth: 720)
        .padding()
    }
}

private struct GlassesWindow: View {
    let session: GlassesSession
    let metrics: GlassesMetrics

    var body: some View {
        HStack(spacing: 0) {
            if session.showsList {
                GlassesAgentList(session: session, metrics: metrics)
                    .frame(width: metrics.listWidth)
                Rectangle().fill(.primary.opacity(0.16)).frame(width: 1)
            }
            GlassesDetail(session: session, metrics: metrics)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .environment(session.pointer)
    }
}

private struct GlassesHoverBackground: ViewModifier {
    let action: GlassesAction
    var isSelected = false
    var verticalReach: CGFloat = 0
    @Environment(GlassesPointer.self) private var pointer

    func body(content: Content) -> some View {
        let isHovered = pointer.hoveredAction == action
        content
            .background(
                RoundedRectangle(cornerRadius: 10)
                    .fill(.primary.opacity(isHovered ? 0.24 : isSelected ? 0.14 : 0)))
            .overlay(
                RoundedRectangle(cornerRadius: 10)
                    .stroke(.primary.opacity(isHovered ? 0.6 : 0), lineWidth: 1.5))
            .padding(.vertical, verticalReach)
            .glassesTarget(action)
    }
}

private struct GlassesAgentList: View {
    let session: GlassesSession
    let metrics: GlassesMetrics

    private var console: ConsoleStore { session.stores.console }

    private var unreachableHosts: [Host] {
        session.stores.hosts.consoleHosts.filter { console.hostStatuses[$0.id] != .connected }
    }

    var body: some View {
        GlassesScrollView(id: "agents") {
            VStack(alignment: .leading, spacing: 0) {
                Text("Agents")
                    .font(.system(size: metrics.text * 1.25, weight: .bold))
                    .padding(.bottom, metrics.text * 0.45)
                ForEach(console.agents) { agent in
                    row(agent)
                }
                if console.agents.isEmpty {
                    Text("No Agents")
                        .font(.system(size: metrics.text))
                        .foregroundStyle(.secondary)
                }
                ForEach(unreachableHosts) { host in
                    hostRow(host)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(metrics.padding)
        }
    }

    private func row(_ agent: ConsoleAgent) -> some View {
        HStack(spacing: metrics.text * 0.6) {
            AgentStatusAvatar(
                mark: AgentKindMark(kind: agent.agent.kind), status: agent.agent.status,
                diameter: metrics.text * 1.9)
            VStack(alignment: .leading, spacing: 2) {
                Text(AgentTerminalDisplayTitle.title(for: agent))
                    .font(.system(size: metrics.text, weight: .medium))
                    .lineLimit(1)
                Text(verbatim: [agent.agent.status.displayTitle, agent.workspaceLabel, agent.hostName].compactMap(\.self).joined(separator: " · "))
                    .font(.system(size: metrics.text * 0.8))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer(minLength: 0)
        }
        .padding(metrics.text * 0.45)
        .modifier(
            GlassesHoverBackground(
                action: .agent(agent.id), isSelected: session.selectedID == agent.id,
                verticalReach: metrics.text * 0.15))
    }

    private func hostRow(_ host: Host) -> some View {
        HStack(spacing: metrics.text * 0.6) {
            Image(systemName: "arrow.clockwise").font(.system(size: metrics.text))
            VStack(alignment: .leading, spacing: 2) {
                Text(host.displayName).font(.system(size: metrics.text, weight: .medium)).lineLimit(1)
                Text(GlassesHostStatus.title(console.hostStatuses[host.id]))
                    .font(.system(size: metrics.text * 0.8))
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
            }
            Spacer(minLength: 0)
        }
        .padding(metrics.text * 0.45)
        .modifier(GlassesHoverBackground(action: .retryHost(host.id), verticalReach: metrics.text * 0.15))
    }
}

enum GlassesHostStatus {
    static func title(_ status: EventsSessionStatus?) -> String {
        switch status {
        case .connecting: String(localized: "Connecting…")
        case .reconnecting: String(localized: "Reconnecting…")
        case .failed: String(localized: "Couldn't connect. Click to try again.")
        case .connected: String(localized: "Connected")
        case .suspended, .ended, nil: String(localized: "Not connected. Click to try again.")
        }
    }
}

private struct GlassesDetail: View {
    let session: GlassesSession
    let metrics: GlassesMetrics

    var body: some View {
        VStack(spacing: 0) {
            header
            Rectangle().fill(.primary.opacity(0.16)).frame(height: 1)
            content.frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private var header: some View {
        HStack(spacing: metrics.text * 0.5) {
            Image(systemName: "sidebar.left")
                .font(.system(size: metrics.text))
                .padding(metrics.text * 0.45)
                .modifier(GlassesHoverBackground(action: .toggleList))
            if let agent = session.agent {
                Text(AgentTerminalDisplayTitle.title(for: agent))
                    .font(.system(size: metrics.text, weight: .semibold))
                    .lineLimit(1)
                Text(verbatim: [agent.agent.status.displayTitle, agent.workspaceLabel].compactMap(\.self).joined(separator: " · "))
                    .font(.system(size: metrics.text * 0.8))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer(minLength: 0)
            if session.chatProgram != nil {
                surfaceButton("Terminal", surface: .terminal)
                surfaceButton("Chat", surface: .chat)
            }
        }
        .padding(.horizontal, metrics.padding)
        .padding(.vertical, metrics.text * 0.25)
    }

    private func surfaceButton(_ title: LocalizedStringKey, surface: AgentDetailSurface) -> some View {
        Text(title)
            .font(.system(size: metrics.text * 0.9, weight: .medium))
            .padding(.horizontal, metrics.text * 0.7)
            .padding(.vertical, metrics.text * 0.35)
            .modifier(
                GlassesHoverBackground(action: .surface(surface), isSelected: session.effectiveSurface == surface))
    }

    @ViewBuilder
    private var content: some View {
        if session.selectedID == nil {
            GlassesNotice(
                title: String(localized: "Select an Agent"),
                message: String(localized: "Move the cursor with one finger on iPhone and tap to click."),
                systemImage: "cursorarrow.click")
        } else if let chat = session.chat, let composer = session.composer, session.effectiveSurface == .chat {
            GlassesChatPane(session: session, chat: chat, composer: composer, textSize: metrics.dynamicTypeSize)
                .id(ObjectIdentifier(chat))
        } else if let entry = session.entry {
            terminal(entry)
        } else if session.isSelectionGone {
            GlassesNotice(
                title: String(localized: "Agent Not Available"),
                message: String(localized: "Select another Agent."),
                systemImage: "cursorarrow.click")
        } else {
            ProgressView().controlSize(.large)
        }
    }

    private func terminal(_ entry: AgentTerminalCache.Entry) -> some View {
        let terminal = session.stores.terminal
        let theme = GlassesTerminalTheme(themes: terminal.themes, look: session.settings.look)
        return ZStack {
            GlassesTerminalPane(
                session: session, entry: entry, theme: theme,
                fontSize: GlassesTerminalPane.fontSize(canvas: metrics.canvas, scale: metrics.textScale),
                fontFamily: terminal.fonts.familyName,
                acceptsTyping: session.acceptsTyping
            )
            .id(entry.attach.terminalID)
            .glassesViewport(GlassesTerminalPane.paneID)
            if let status = TerminalStatusPresentation(status: entry.attach.terminalStatus) {
                statusCard(status)
            }
        }
        .padding(.leading, metrics.text * 0.3)
    }

    private func statusCard(_ status: TerminalStatusPresentation) -> some View {
        VStack(spacing: metrics.text * 0.5) {
            if status.kind == .connecting { ProgressView().controlSize(.large) }
            Text(status.title).font(.system(size: metrics.text * 1.1, weight: .semibold))
            if let message = status.message {
                Text(message)
                    .font(.system(size: metrics.text * 0.85))
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            }
            if status.kind == .ended {
                Text("Reattach")
                    .font(.system(size: metrics.text, weight: .medium))
                    .padding(.horizontal, metrics.text)
                    .padding(.vertical, metrics.text * 0.4)
                    .modifier(GlassesHoverBackground(action: .retryTerminal, isSelected: true))
            }
        }
        .padding(metrics.text * 1.2)
        .background(RoundedRectangle(cornerRadius: 16).fill(session.settings.look == .black ? .black : .white))
        .overlay(RoundedRectangle(cornerRadius: 16).stroke(.primary.opacity(0.3)))
        .frame(maxWidth: metrics.canvas.width * 0.45)
    }
}
