import SwiftUI
import UIKit
import HeelerCore
import HeelerChatCore
import HeelerDomain

struct GlassesChatPane: View {
    static let paneID = "chat"

    let session: GlassesSession
    let chat: AgentChatStore
    let composer: AgentComposerStore
    let textSize: DynamicTypeSize

    private struct Feed: Equatable {
        var generation: Int
        var revision: Int
        var turnsRevision: Int
        var older: ChatOlderHistory
        var pending: [ChatPendingEcho]
        var history: BlockedHistory
        var outputs: ChatToolOutputs
        var shellCommands: ChatShellCommandHistory
        var signals: ChatTurnSignals
        var isReady: Bool
    }

    private var console: ConsoleStore { session.stores.console }

    private var hostStatus: EventsSessionStatus? { console.hostStatuses[chat.agentID.hostID] }

    private var pending: [ChatPendingEcho] {
        ChatComposerEchoes.pending(composer.messages, statuses: chat.sendStatuses)
    }

    private var sentMessages: [AgentChatStore.SentMessage] {
        guard let rules = session.chatSendRules else { return [] }
        return ChatComposerEchoes.sentMessages(composer.messages, rules: rules)
    }

    private var presentation: ChatSurfacePresentation {
        ChatSurfacePresentation(
            conversation: chat.conversation,
            hasPendingEchoes: !pending.isEmpty || !chat.shellCommands.isEmpty,
            isHostConnected: hostStatus == .connected)
    }

    private var feed: Feed {
        let conversation = chat.conversation
        let pending = pending
        var isReady = !conversation.transcript.entries.isEmpty || !pending.isEmpty || !chat.shellCommands.isEmpty
        if case .locating = conversation.phase {} else { isReady = true }
        return Feed(
            generation: chat.conversationGeneration, revision: conversation.revision,
            turnsRevision: chat.timelineTurnsRevision, older: conversation.older, pending: pending,
            history: chat.blocked.history, outputs: chat.outputs, shellCommands: chat.shellCommands,
            signals: ChatTurnSignals(
                activity: ChatAgentActivity(chat.agent.status),
                isBackgroundWorkRunning: chat.isBackgroundWorkRunningForTurns,
                foldsFinishedTurns: true,
                isLive: ChatTurnSignals.isLive(hostStatus: hostStatus, conversation: conversation),
                olderAwaitsUser: conversation.olderAwaitsUser || conversation.seeksLatestPrompt),
            isReady: isReady)
    }

    var body: some View {
        ZStack {
            GlassesTimeline(session: session, chat: chat, state: chat.timeline.state, textSize: textSize)
                .opacity(presentation == .timeline ? 1 : 0)
            if presentation != .timeline {
                GlassesChatPlaceholder(presentation: presentation)
            }
        }
        .glassesViewport(Self.paneID)
        .onChange(of: feed, initial: true) { _, feed in update(feed) }
        .onChange(of: sentMessages, initial: true) { _, messages in chat.updateSends(messages) }
        .onChange(of: chat.sendStatuses, initial: true) { _, statuses in
            composer.settleUnknownOutcomes(recorded: Set(statuses.filter { $0.value == .recorded }.keys))
        }
        .onChange(of: chat.composerSessionID, initial: true) { _, id in
            guard chat.program.pinsComposerToSession || chat.tracksConversationDraft else { return }
            composer.bindChatDraft(to: id, program: chat.program)
        }
        .onChange(of: chat.followGeneration, initial: true) { _, generation in
            composer.conversationDidChange(to: generation)
        }
        .onChange(of: composer.composedDraft) { _, draft in chat.draftDidChange(to: draft) }
        .onChange(of: hostStatus == .connected, initial: true) { _, isConnected in
            chat.hostConnectionChanged(isConnected)
        }
    }

    private func update(_ feed: Feed) {
        let transcript = chat.conversation.transcript
        let entries = feed.outputs.marking(feed.history.marking(transcript.entries))
        let merged = feed.shellCommands.merging(into: entries, turns: chat.timelineTurns)
        chat.timeline.updateIfNeeded(
            conversation: feed.generation,
            input: ChatTimelineInput(entries: merged.entries, pending: feed.pending, older: feed.older),
            turns: merged.turns, precedingTurnEnd: transcript.precedingTurnEnd, signals: feed.signals,
            isReady: feed.isReady)
    }
}

private struct GlassesChatPlaceholder: View {
    let presentation: ChatSurfacePresentation

    var body: some View {
        switch presentation {
        case .timeline:
            EmptyView()
        case .locating:
            ProgressView().controlSize(.large)
        case .unavailable(let reason):
            GlassesNotice(title: reason.title, message: reason.explanation, systemImage: reason.systemImage)
        case .empty:
            GlassesNotice(title: String(localized: "No Messages Yet"), systemImage: "text.bubble")
        case .departed:
            GlassesNotice(title: String(localized: "The Agent left this Pane"), systemImage: "terminal")
        case .awaitingHost, .disconnected:
            GlassesNotice(title: String(localized: "Host Not Connected"), systemImage: "wifi.slash")
        case .readFailed, .readTimedOut:
            GlassesNotice(
                title: String(localized: "Couldn't Read the Conversation"),
                message: String(localized: "Switch to Terminal to keep working with this Agent."),
                systemImage: "exclamationmark.bubble")
        }
    }
}

private struct GlassesTimeline: UIViewControllerRepresentable {
    let session: GlassesSession
    let chat: AgentChatStore
    let state: ChatTimelineState
    let textSize: DynamicTypeSize

    @MainActor
    final class Coordinator {
        let pointer: GlassesPointer
        var isScrolling = false

        init(pointer: GlassesPointer) {
            self.pointer = pointer
        }

        func scroll(_ controller: ChatTimelineController, by translationY: CGFloat) {
            let list = controller.timeline
            if !isScrolling {
                isScrolling = true
                controller.scrollViewWillBeginDragging(list)
            }
            let y = min(max(list.contentOffset.y - translationY, list.minOffsetY), list.maxOffsetY)
            list.contentOffset = CGPoint(x: list.contentOffset.x, y: y)
        }

        func scrollEnded(_ controller: ChatTimelineController) {
            guard isScrolling else { return }
            isScrolling = false
            controller.scrollViewDidEndDragging(controller.timeline, willDecelerate: false)
        }
    }

    func makeCoordinator() -> Coordinator { Coordinator(pointer: session.pointer) }

    func makeUIViewController(context: Context) -> ChatTimelineController {
        let controller = ChatTimelineController(actions: actions)
        controller.timelineModel = chat.timeline
        controller.setTypography(size: textSize, font: .system)
        controller.apply(state)
        session.timeline = controller
        let coordinator = context.coordinator
        session.pointer.setPaneHandler(
            GlassesPaneHandler(
                scroll: { [weak controller, weak coordinator] translationY, _ in
                    guard let controller else { return }
                    coordinator?.scroll(controller, by: translationY)
                },
                scrollEnded: { [weak controller, weak coordinator] in
                    guard let controller else { return }
                    coordinator?.scrollEnded(controller)
                },
                click: { [weak controller, weak chat] point in
                    guard let controller, let chat else { return }
                    Self.click(controller, chat: chat, at: point)
                }),
            for: GlassesChatPane.paneID, owner: coordinator)
        return controller
    }

    func updateUIViewController(_ controller: ChatTimelineController, context: Context) {
        controller.actions = actions
        controller.setTypography(size: textSize, font: .system)
        controller.apply(state)
    }

    static func dismantleUIViewController(_ controller: ChatTimelineController, coordinator: Coordinator) {
        coordinator.pointer.removePaneHandler(for: GlassesChatPane.paneID, owner: coordinator)
    }

    private static func click(_ controller: ChatTimelineController, chat: AgentChatStore, at point: CGPoint) {
        let location = controller.timeline.convert(point, from: controller.view)
        guard let id = controller.visibleRowIDs.first(where: { controller.cellFrame(of: $0)?.contains(location) == true })
        else { return }
        if id == .olderHistory {
            chat.loadOlder()
        } else {
            controller.toggle(id)
        }
    }

    private var actions: ChatTimelineActions {
        ChatTimelineActions(
            loadOlder: { [weak chat] in chat?.loadOlder() },
            canLoadOlder: { [weak chat] in chat?.canLoadOlder ?? false },
            loadOlderAutomatically: { [weak chat] in chat?.loadOlder(automatic: true) },
            loadOutput: { [weak chat] in chat?.loadOutput($0) },
            loadImage: { [weak chat] path in
                guard let chat else { throw ChatImagePreviewError.unavailable }
                return try await chat.readImage(at: path)
            },
            thumbnails: chat.thumbnails)
    }
}
