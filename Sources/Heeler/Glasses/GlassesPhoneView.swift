import SwiftUI
import UIKit
import HeelerExtensionCore
import HeelerCore
import HeelerChatCore
import HeelerDomain

struct GlassesPhoneRoot<Content: View>: View {
    let stores: GlassesStores
    var isEnabled = true
    @ViewBuilder let content: Content
    @SceneStorage("dev.bybee.heeler.agentRoute") private var storedRoute: String?

    private var display: GlassesDisplay { .shared }

    var body: some View {
        if isEnabled, UIDevice.current.userInterfaceIdiom == .phone {
            ZStack {
                if let session = display.session {
                    GlassesPhoneView(session: session, storedRoute: $storedRoute)
                        .id(ObjectIdentifier(session))
                } else {
                    VStack(spacing: 0) {
                        if display.phoneShowsApp { backToTouchpad }
                        content
                    }
                }
            }
            .background(GlassesOffer().accessibilityHidden(true))
            .onAppear { display.attach(stores) }
        } else {
            content
        }
    }

    private var backToTouchpad: some View {
        Button {
            display.setPhoneShowsApp(false)
        } label: {
            Label("Back to Touchpad", systemImage: "eyeglasses")
                .font(.subheadline.weight(.semibold))
                .frame(maxWidth: .infinity)
                .padding(.vertical, 8)
        }
        .buttonStyle(.borderedProminent)
        .buttonBorderShape(.roundedRectangle(radius: 0))
    }
}

struct GlassesPhoneView: View {
    let session: GlassesSession
    @Binding var storedRoute: String?
    @State private var isKeyboardUp = false
    @State private var isLocked = false
    @State private var showsSettings = false
    @FocusState private var isMessageFocused: Bool
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.openURL) private var openURL

    private var console: ConsoleStore { session.stores.console }
    private var showsTerminal: Bool { session.effectiveSurface == .terminal }

    var body: some View {
        VStack(spacing: 12) {
            topBar
            if let store = blockedCard {
                BlockedCardView(store: store, maxHeight: 320) { session.show(.terminal) }
            }
            touchpad
            if session.agent != nil {
                if showsTerminal { quickKeys }
                if blockedCard == nil { messageBox }
            }
        }
        .padding()
        .background(Color(uiColor: .systemBackground))
        .background {
            GlassesPhoneKeyboard(control: session.keyboard, isUp: $isKeyboardUp)
                .frame(width: 1, height: 1)
                .accessibilityHidden(true)
        }
        .allowsHitTesting(!isLocked)
        .overlay { if isLocked { GlassesLockedView { isLocked = false } } }
        .persistentSystemOverlays(.hidden)
        .defersSystemGestures(on: isLocked ? .all : [])
        .modifier(GlassesPhoneObservers(session: session, storedRoute: $storedRoute))
        .modifier(GlassesPhonePrompts(session: session))
        .sheet(isPresented: $showsSettings) { GlassesSettingsSheet(settings: session.settings) }
        .onChange(of: isLocked) { _, locked in
            if locked {
                isKeyboardUp = false
                isMessageFocused = false
                GlassesPocketLock.engage()
            } else {
                GlassesPocketLock.release()
            }
        }
        .onChange(of: scenePhase) { _, phase in
            guard isLocked else { return }
            if phase == .active { GlassesPocketLock.engage() } else { GlassesPocketLock.restoreBrightness() }
        }
        .onChange(of: session.keyboardRequests) { isKeyboardUp = true }
        .onChange(of: showsTerminal) { _, showsTerminal in if !showsTerminal { isKeyboardUp = false } }
        .onDisappear { GlassesPocketLock.release() }
    }

    private var blockedCard: BlockedCardStore? {
        guard let blocked = session.chat?.blocked, blocked.replacesComposer else { return nil }
        return blocked
    }

    private var topBar: some View {
        HStack(spacing: 14) {
            Label("Glasses", systemImage: "eyeglasses").font(.headline)
            Spacer()
            Button("Lock", systemImage: "lock.fill") { isLocked = true }
            Button("Glasses Settings", systemImage: "slider.horizontal.3") { showsSettings = true }
            Button("Open Heeler on iPhone", systemImage: "iphone") {
                GlassesDisplay.shared.setPhoneShowsApp(true)
            }
        }
        .labelStyle(.iconOnly)
        .font(.title3)
    }

    private var touchpad: some View {
        GlassesTouchpad(pointer: session.pointer)
            .background(Color(uiColor: .secondarySystemBackground))
            .clipShape(RoundedRectangle(cornerRadius: 24))
            .overlay(alignment: .bottom) {
                VStack(spacing: 4) {
                    Text("1 finger: move · Tap: click")
                    Text("2 fingers: scroll · 2-finger tap: center")
                }
                .font(.footnote)
                .foregroundStyle(.secondary)
                .padding(.bottom, 16)
                .allowsHitTesting(false)
            }
            .frame(minHeight: 120)
    }

    private var quickKeys: some View {
        HStack(spacing: 8) {
            Button("Keyboard", systemImage: isKeyboardUp ? "keyboard.chevron.compact.down" : "keyboard") {
                isKeyboardUp.toggle()
            }
            .labelStyle(.iconOnly)
            .buttonStyle(.borderedProminent)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    modifierKey("Ctrl", .control)
                    modifierKey("Alt", .option)
                    ForEach(Self.keys, id: \.self) { key in
                        Button { session.keyboard.sendQuickKey(key) } label: { keyLabel(key) }
                            .accessibilityLabel(key.accessibilityLabel)
                    }
                    PasteButton(payloadType: String.self) { texts in
                        Task { @MainActor in session.keyboard.terminal?.requestPaste(texts.first) }
                    }
                    .labelStyle(.iconOnly)
                }
                .buttonStyle(.bordered)
            }
            .disabled(!session.acceptsTyping)
        }
    }

    private static let keys: [AgentQuickKey] = [
        .escape, .tab, .shiftTab, .up, .down, .left, .right, .enter, .pageUp, .pageDown,
    ]

    @ViewBuilder
    private func keyLabel(_ key: AgentQuickKey) -> some View {
        if let image = key.systemImageName {
            Image(systemName: image)
        } else {
            Text(verbatim: key.title ?? "")
        }
    }

    private func modifierKey(_ title: String, _ modifier: TerminalKeyModifiers) -> some View {
        Button { session.keyboard.toggleModifier(modifier) } label: { Text(verbatim: title) }
            .tint(session.keyboard.isModifierArmed(modifier) ? .orange : nil)
    }

    private func sendProblem(
        _ composer: AgentComposerStore
    ) -> (id: AgentComposerStore.Message.ID, detail: String, canRetry: Bool)? {
        for message in composer.messages.reversed() where !message.isSideQuestion {
            switch message.state {
            case .failed(let detail):
                return (message.id, detail, true)
            case .outcomeUnknown:
                return (
                    message.id,
                    String(localized: "The Host did not answer, so the message may or may not have reached the Agent. Check the terminal. It will not be sent again."),
                    false
                )
            case .sending, .delivered, .undelivered:
                continue
            }
        }
        return nil
    }

    @ViewBuilder
    private var messageBox: some View {
        if let composer = session.composer {
            VStack(alignment: .leading, spacing: 6) {
                if let notice = composer.notice {
                    HStack {
                        Text(notice.refusal.message).font(.footnote).foregroundStyle(.orange)
                        Spacer(minLength: 0)
                        if composer.canSendAnyway {
                            Button("Send Anyway") { Task { await session.sendAnyway() } }.font(.footnote)
                        }
                    }
                }
                if let problem = sendProblem(composer) {
                    VStack(alignment: .leading, spacing: 6) {
                        Label(problem.detail, systemImage: "exclamationmark.triangle")
                            .font(.footnote)
                            .foregroundStyle(.errorInk)
                            .lineLimit(3)
                        HStack(spacing: 8) {
                            if problem.canRetry {
                                Button("Retry") { Task { await session.retry(problem.id) } }
                                    .disabled(!composer.isConnectionAvailable)
                            }
                            Button("Edit Draft") {
                                composer.withdrawToDraft(problem.id)
                                isMessageFocused = true
                            }
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                    }
                }
                HStack(alignment: .bottom, spacing: 8) {
                    TextField(
                        "Message",
                        text: Binding(get: { composer.draft }, set: { composer.replaceDraft(with: $0) }),
                        axis: .vertical
                    )
                    .lineLimit(1...4)
                    .focused($isMessageFocused)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8)
                    .background(Color(uiColor: .secondarySystemBackground), in: .rect(cornerRadius: 18))
                    if showsTerminal, composer.draft.isEmpty, let interrupt = session.stopInterrupt {
                        Button("Stop", systemImage: "stop.circle.fill") {
                            composer.stop.stop(waiting: interrupt.wait, using: interrupt.perform)
                        }
                        .labelStyle(.iconOnly)
                        .font(.title)
                    } else {
                        Button("Send", systemImage: "arrow.up.circle.fill") { Task { await session.send() } }
                            .labelStyle(.iconOnly)
                            .font(.title)
                            .disabled(!composer.canSend)
                    }
                }
            }
        }
    }
}

private struct GlassesPhoneObservers: ViewModifier {
    let session: GlassesSession
    @Binding var storedRoute: String?
    @Environment(\.scenePhase) private var scenePhase

    private var stores: GlassesStores { session.stores }

    private struct Attachment: Equatable {
        var terminalID: String?
        var generation: UInt64?
        var program: ChatProgram?
    }

    private var attachment: Attachment {
        Attachment(
            terminalID: session.agent?.agent.terminalID,
            generation: session.selectedID.flatMap { stores.console.hostConnectionGenerations[$0.hostID] },
            program: session.chatProgram)
    }

    func body(content: Content) -> some View {
        content
            .task {
                session.begin(showing: storedRoute.flatMap(AgentRoute.init(sceneStorageValue:))?.agentID)
                session.phoneActivityDidChange(isActive: scenePhase == .active)
            }
            .onChange(of: stores.console.agents) { _, agents in session.agentsDidChange(agents) }
            .onChange(of: session.router.path) { _, path in
                storedRoute = path.last.map { AgentRoute(agentID: $0).sceneStorageValue }
                session.refresh()
            }
            .onChange(of: attachment) { session.refresh() }
            .onChange(of: stores.activity.activationCount) { session.appDidActivate() }
            .onChange(of: scenePhase) { _, phase in session.phoneActivityDidChange(isActive: phase == .active) }
            .onChange(of: KeyboardInteractivePrompts.shared.current?.id, initial: true) {
                KeyboardInteractivePromptPresenter.shared.sync()
            }
            .onOpenURL { url in
                guard let link = AgentActivityLink.target(from: url) else { return }
                session.open(link.agent(in: stores.hosts.hosts))
            }
    }
}

private struct GlassesPhonePrompts: ViewModifier {
    let session: GlassesSession
    @Environment(\.openURL) private var openURL

    private var attach: AgentAttachStore? { session.attach }

    func body(content: Content) -> some View {
        @Bindable var session = session
        content
            .sheet(
                isPresented: Binding(
                    get: { attach?.pendingPaste != nil },
                    set: { if !$0 { attach?.cancelPaste() } })
            ) {
                if let attach, let review = attach.pendingPaste {
                    GlassesPasteReview(attach: attach, review: review)
                }
            }
            .alert(
                "Paste Not Sent",
                isPresented: Binding(
                    get: { attach?.pasteErrorMessage != nil },
                    set: { if !$0 { attach?.clearPasteError() } })
            ) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(attach?.pasteErrorMessage ?? "")
            }
            .confirmationDialog(
                "Open Link on iPhone?",
                isPresented: Binding(
                    get: { session.pendingLink != nil },
                    set: { if !$0 { session.pendingLink = nil } }),
                titleVisibility: .visible, presenting: session.pendingLink
            ) { url in
                Button("Open") { openURL(url) }
            } message: { url in
                Text(verbatim: url.absoluteString)
            }
    }
}

private struct GlassesPasteReview: View {
    let attach: AgentAttachStore
    let review: TerminalInputController.PasteReview

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    Text("\(review.lineCount) lines, \(review.characterCount) characters")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                    Text(verbatim: review.preview)
                        .font(.footnote.monospaced())
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .padding()
            }
            .navigationTitle("Review Paste")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { attach.cancelPaste() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Paste") { attach.confirmPaste() }.disabled(!attach.canConfirmPaste)
                }
            }
        }
        .presentationDetents([.medium, .large])
    }
}

private struct GlassesSettingsSheet: View {
    @Bindable var settings: GlassesSettings
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Form {
                Section("Glasses") {
                    Picker("Background", selection: $settings.look) {
                        Text("Black").tag(GlassesSettings.Look.black)
                        Text("Light").tag(GlassesSettings.Look.light)
                    }
                    LabeledContent("Text Size") {
                        Slider(value: $settings.textScale, in: GlassesSettings.textScales, step: 0.1)
                    }
                }
                Section("Touchpad") {
                    LabeledContent("Cursor Speed") {
                        Slider(value: $settings.sensitivity, in: GlassesSettings.sensitivities)
                    }
                    Toggle("Natural Scrolling", isOn: $settings.naturalScrolling)
                }
            }
            .navigationTitle("Glasses Settings")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
        .presentationDetents([.medium])
    }
}
