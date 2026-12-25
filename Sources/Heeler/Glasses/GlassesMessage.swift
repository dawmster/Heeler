import Foundation
import HeelerCore
import HeelerChatCore
import HeelerDomain

extension GlassesSession {
    var composer: AgentComposerStore? { composerSession?.composer }

    var chatSendRules: ChatSendRules? {
        guard let agent, let program = chat?.program else { return nil }
        return ChatSendRules(
            program: program,
            commands: ChatCommandMenu.commands(
                skills: [], agentIsIdle: ChatAgentActivity(agent.agent.status) == .idle, program: program))
    }

    var stopInterrupt: AgentComposerInterrupt? {
        guard let agent, let attach else { return nil }
        return stores.console.terminalInterrupt(
            for: agent, keepingTo: composerSession?.corePin, attach: attach
        ) { [keyboard] in
            keyboard.noteReliableInputBegan()
            return attach.sendEscapeKey()
                ? .sent : .failed(String(localized: "The terminal isn't connected, so Esc wasn't sent."))
        }
    }

    func send() async {
        guard let composer, let policy = sendPolicy else { return }
        timeline?.followLatest()
        await composer.send(policy: policy)
    }

    func sendAnyway() async {
        guard let composer, let policy = sendPolicy else { return }
        await composer.sendAnyway(policy: policy)
    }

    func retry(_ id: AgentComposerStore.Message.ID) async {
        guard let composer, let policy = sendPolicy else { return }
        await composer.retry(id, policy: policy)
    }

    private var readScreen: (@MainActor () async throws -> ANSIScreen)? {
        guard let agent else { return nil }
        let paneID = agent.agent.paneID
        let hostID = agent.hostID
        let corePin = composerSession?.corePin
        return { [console = stores.console] in
            try await console.readAgentScreen(paneID, on: hostID, keepingTo: corePin)
        }
    }

    private var sendPolicy: ComposerDeliveryPolicy? {
        guard let agent, let session = composerSession, let readScreen else { return nil }
        guard effectiveSurface == .chat else {
            return session.terminalSendPolicy(attach: attach, kind: agent.agent.kind, readScreen: readScreen)
        }
        guard let chat, let rules = chatSendRules else { return nil }
        return chatPolicy(chat: chat, rules: rules, session: session, agentID: agent.id, readScreen: readScreen)
    }

    private func chatPolicy(
        chat: AgentChatStore, rules: ChatSendRules, session: AgentComposerSession, agentID: ConsoleAgent.ID,
        readScreen: @escaping @MainActor () async throws -> ANSIScreen
    ) -> ComposerDeliveryPolicy {
        let composer = session.composer
        let console = stores.console
        var confirmSession: (@MainActor () async -> String?)?
        if chat.confirmsSessionBeforeSend {
            confirmSession = { await chat.confirmSessionBeforeSend(for: composer) }
        }
        let activity: @MainActor () -> ChatAgentActivity = {
            ChatAgentActivity(console.agents.first { $0.id == agentID }?.agent.status ?? chat.agent.status)
        }
        var policy = ComposerDeliveryPolicy.chat(
            rules: rules,
            activity: activity,
            readScreen: readScreen,
            droidTarget: chat.droidScreen.droidTarget,
            displayedDroidTarget: { chat.displayedDroidTarget },
            confirmSession: confirmSession,
            heldSession: { chat.sessionRefusalBeforeCheck() },
            sendConcern: { chat.sendConcern(for: $0, after: $1) },
            willReadScreen: { chat.updateSends(ChatComposerEchoes.sentMessages(composer.messages, rules: rules)) },
            conversation: { chat.followGeneration },
            parallelPreflight: true,
            onScreenConfirmed: { chat.inputBoxWasRead($0) },
            isAlreadyConfirmed: {
                guard let id = ComposerDeliveryVerificationContext.messageID else { return false }
                return composer.isMessageConfirmed(id) || chat.isSendRecorded(id) || chat.isSideQuestionObserved(id)
            },
            confirmNotDeliveredDelay: DeliveryCheck.confirmNotDeliveredDelay,
            pressKeys: { keys, stillShows in
                try await chat.screenIO.type(.keys(keys), whileShowing: stillShows)
            })
        policy.sessionWrite = chat.composerWriteCheck(for: composer)
        if chat.tracksConversationDraft, !rules.program.pinsComposerToSession {
            policy.shownDraftOwner = { chat.composerSessionID }
        }
        if rules.program == .amp {
            let connection = chat.ampConnection
            let displayed = chat.displayedAmpBinding
            policy.submitChat = { id, text in
                guard let connection else { return .refused(.inputNotReady(AmpChatProblem.changed.explanation)) }
                return await connection.send(id: id, text: text, target: displayed, preflightVerified: true)
            }
            policy.verify = nil
            let hasFiles = !composer.imageAttachments.isEmpty
            policy.prependingPreflight { _ in
                hasFiles ? .inputNotReady(String(localized: "Send attachments from the Amp terminal.")) : nil
            }
        }
        policy.prependingPreflight { _ in
            if session.settingOverrides.isSwitchingConversation || session.settingOverrides.switchingSetting != nil {
                return .inputNotReady(
                    String(
                        localized: "The Agent is reading or changing a setting. Try again in a moment.",
                        comment: "Terminal input refusal while an Agent reads or changes a setting."))
            }
            return session.heldSend()
        }
        return policy
    }
}
