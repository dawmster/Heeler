import Foundation
import Observation
import HeelerCore
import HeelerChatCore
import HeelerDomain

@MainActor
@Observable
final class GlassesSession {
    let stores: GlassesStores
    let settings: GlassesSettings
    let pointer: GlassesPointer
    let keyboard = TerminalKeyboardControl()
    let router = AgentNotificationRouter()
    private(set) var surface: AgentDetailSurface
    private(set) var entry: AgentTerminalCache.Entry?
    private(set) var chat: AgentChatStore?
    private(set) var composerSession: AgentComposerSession?
    var showsList = true
    var keyboardRequests = 0
    var pendingLink: URL?

    @ObservationIgnored private let sceneID = UUID()
    @ObservationIgnored private let ownerID = UUID()
    @ObservationIgnored private let focus = AgentFocusCoordinator()
    @ObservationIgnored private var shownAgentID: ConsoleAgent.ID?
    @ObservationIgnored private var isRunning = false
    @ObservationIgnored private var hasEnded = false
    @ObservationIgnored weak var timeline: ChatTimelineController?
    @ObservationIgnored private var isPhoneActive = true

    init(stores: GlassesStores, settings: GlassesSettings) {
        self.stores = stores
        self.settings = settings
        pointer = GlassesPointer(settings: settings)
        surface = stores.detailSurface.preferred
    }

    private var console: ConsoleStore { stores.console }

    var selectedID: ConsoleAgent.ID? { router.path.last }

    var agent: ConsoleAgent? { selectedID.flatMap(console.detailAgent(for:)) }

    var isSelectionGone: Bool {
        guard let selectedID, agent == nil else { return false }
        guard stores.hosts.consoleHosts.contains(where: { $0.id == selectedID.hostID }) else { return true }
        return switch console.hostStatuses[selectedID.hostID] {
        case .connected, .failed, .suspended, .ended: true
        case .connecting, .reconnecting, nil: false
        }
    }

    var attach: AgentAttachStore? { entry?.attach }

    var chatProgram: ChatProgram? {
        guard let agent else { return nil }
        return console.chatProgram(for: agent, keepingTo: composerSession?.corePin)
    }

    var effectiveSurface: AgentDetailSurface { chatProgram == nil ? .terminal : surface }

    var acceptsTyping: Bool {
        guard let attach else { return false }
        return attach.input.isEnabled && attach.terminalStatus == .live && attach.lastFrame == nil
    }

    func begin(showing agentID: ConsoleAgent.ID?) {
        guard !isRunning, !hasEnded else { return }
        isRunning = true
        pointer.perform = { [weak self] in self?.perform($0) }
        releaseTerminals()
        console.sceneDidStart(sceneID)
        router.awaitsHostReport = { [console = stores.console, hosts = stores.hosts] in
            MissingAgentPresentation(agentID: $0, console: console, hosts: hosts).awaitsHost
        }
        if let agentID { router.path = [agentID] }
        stores.sceneDirectory.register(sceneID: sceneID, router: router, activate: {})
        stores.sceneDirectory.sceneDidBecomeActive(sceneID: sceneID)
        stores.start()
        refresh()
    }

    func end() {
        hasEnded = true
        guard isRunning else { return }
        isRunning = false
        pointer.perform = { _ in }
        leaveAgent()
        stores.sceneDirectory.unregister(sceneID: sceneID)
        console.sceneDidEnd(sceneID)
        releaseTerminals()
    }

    func agentsDidChange(_ agents: [ConsoleAgent]) {
        router.agentsDidChange(agents)
        refresh()
    }

    func phoneActivityDidChange(isActive: Bool) {
        isPhoneActive = isActive
        guard isRunning else { return }
        updateFocus()
    }

    func appDidActivate() {
        refresh()
        attach?.didBecomeActive(
            activation: stores.activity.activationCount,
            afterPossibleSuspension: stores.activity.lastAbsenceMayHaveSuspended)
    }

    func perform(_ action: GlassesAction) {
        switch action {
        case .agent(let id): select(id)
        case .surface(let surface): show(surface)
        case .retryHost(let id): Task { await console.retryHost(id) }
        case .retryTerminal: attach?.retryTerminal()
        case .toggleList: showsList.toggle()
        }
    }

    func select(_ id: ConsoleAgent.ID) {
        guard selectedID != id else { return }
        router.path = [id]
        refresh()
    }

    func show(_ next: AgentDetailSurface) {
        guard next != surface else { return }
        surface = next
        stores.detailSurface.select(next)
        refresh()
    }

    func open(_ target: AgentNotificationTarget?) {
        stores.sceneDirectory.open(target, preferredSceneID: sceneID)
        refresh()
    }

    func refresh() {
        guard isRunning else { return }
        guard let agent else {
            leaveAgent()
            stores.sceneDirectory.sceneRouteDidChange(sceneID: sceneID)
            return
        }
        if shownAgentID != agent.id {
            leaveAgent()
            shownAgentID = agent.id
            let session = console.composerSession(for: agent)
            composerSession = session
            session.detailDidAppear(sceneID)
            session.composer.open()
        }
        let showsChat = effectiveSurface == .chat
        stores.sceneDirectory.chatSurfaceDidChange(sceneID: sceneID, agent: showsChat ? agent.id : nil)
        stores.sceneDirectory.sceneRouteDidChange(sceneID: sceneID)
        if showsChat {
            releaseEntry()
            showChat(for: agent)
        } else {
            hideChat()
            showTerminal(for: agent)
        }
        updateFocus()
    }

    func click(terminalAt point: CGPoint) {
        guard let terminal = keyboard.terminal, acceptsTyping else { return }
        if terminal.tapAction(at: point) == .report(raisesKeyboard: true) { keyboardRequests += 1 }
        terminal.glassesClick(at: point)
    }

    private func showTerminal(for agent: ConsoleAgent) {
        if let entry, entry.isRetained, entry.terminalID == agent.agent.terminalID { return }
        let next = console.agentTerminals.acquire(
            agent: agent, console: console, ownerID: ownerID, sceneID: nil, holder: self,
            corePin: composerSession?.corePin,
            isPresented: { [weak self] in
                guard let self else { return false }
                return isRunning && shownAgentID == agent.id && effectiveSurface == .terminal
            })
        next.attach.rejoin()
        entry = next
        composerSession?.composer.bindAttachInput(next.attach.input)
    }

    private func showChat(for agent: ConsoleAgent) {
        guard let program = chatProgram else { return }
        let next = console.chatStore(for: agent, program: program)
        guard next !== chat else { return }
        hideChat()
        chat = next
        next?.show(sceneID)
    }

    private func hideChat() {
        chat?.hide(sceneID)
        if chat != nil { chat = nil }
    }

    private func releaseEntry() {
        guard let entry else { return }
        console.agentTerminals.release(entry, ownerID: ownerID)
        composerSession?.composer.bindAttachInput(nil)
        self.entry = nil
    }

    private func leaveAgent() {
        guard let shownAgentID else { return }
        self.shownAgentID = nil
        hideChat()
        releaseEntry()
        focus.leave()
        console.setAgentShown(nil, viewer: ownerID, scene: sceneID)
        console.agentTerminals.release(agentID: shownAgentID, ownerID: ownerID)
        composerSession?.detailDidDisappear(sceneID)
        composerSession = nil
    }

    private func releaseTerminals() {
        for host in stores.hosts.hosts {
            _ = console.agentTerminals.beginRemoveHost(host.id)
        }
    }

    private var viewingState: AgentFocusCoordinator.ViewingState? {
        guard let agent else { return nil }
        return .init(
            agentID: agent.id,
            terminalID: agent.agent.terminalID,
            transportGeneration: console.hostConnectionGenerations[agent.hostID],
            status: agent.agent.status,
            isHostReady: console.hostStatuses[agent.hostID] == .connected
                && !console.hostsAwaitingSnapshot.contains(agent.hostID),
            isSceneActive: isPhoneActive,
            isOnStage: isRunning,
            showsShellTerminal: false)
    }

    private func updateFocus() {
        guard let state = viewingState else { return }
        console.setAgentShown(state.showsAgent ? state.agentID : nil, viewer: ownerID, scene: sceneID)
        focus.update(state) { [weak self] id in
            guard let self, viewingState == state else { throw CancellationError() }
            try await console.focusAgent(id.paneID, on: id.hostID)
        }
    }
}
