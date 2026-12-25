import SwiftUI
import UIKit

struct GlassesTouchpad: UIViewRepresentable {
    let pointer: GlassesPointer

    func makeCoordinator() -> Coordinator { Coordinator(pointer: pointer) }

    func makeUIView(context: Context) -> UIView {
        let view = UIView()
        view.isMultipleTouchEnabled = true
        view.accessibilityIdentifier = "glasses.touchpad"
        let coordinator = context.coordinator
        let move = UIPanGestureRecognizer(target: coordinator, action: #selector(Coordinator.move(_:)))
        move.maximumNumberOfTouches = 1
        let scroll = UIPanGestureRecognizer(target: coordinator, action: #selector(Coordinator.scroll(_:)))
        scroll.minimumNumberOfTouches = 2
        scroll.maximumNumberOfTouches = 2
        let click = UITapGestureRecognizer(target: coordinator, action: #selector(Coordinator.click))
        let center = UITapGestureRecognizer(target: coordinator, action: #selector(Coordinator.center))
        center.numberOfTouchesRequired = 2
        for recognizer in [move, scroll, click, center] { view.addGestureRecognizer(recognizer) }
        return view
    }

    func updateUIView(_ view: UIView, context: Context) {
        context.coordinator.pointer = pointer
    }

    @MainActor
    final class Coordinator: NSObject {
        var pointer: GlassesPointer
        private let haptic = UIImpactFeedbackGenerator(style: .light)

        init(pointer: GlassesPointer) {
            self.pointer = pointer
        }

        @objc func move(_ gesture: UIPanGestureRecognizer) {
            let translation = gesture.translation(in: gesture.view)
            gesture.setTranslation(.zero, in: gesture.view)
            let velocity = gesture.velocity(in: gesture.view)
            pointer.move(
                by: CGSize(width: translation.x, height: translation.y),
                pointsPerSecond: hypot(velocity.x, velocity.y))
        }

        @objc func scroll(_ gesture: UIPanGestureRecognizer) {
            switch gesture.state {
            case .began, .changed:
                let translation = gesture.translation(in: gesture.view)
                gesture.setTranslation(.zero, in: gesture.view)
                pointer.scroll(by: translation.y)
            default:
                pointer.scrollEnded()
            }
        }

        @objc func click() {
            haptic.impactOccurred()
            pointer.click()
        }

        @objc func center() {
            pointer.center()
        }
    }
}

struct GlassesLockedView: View {
    let unlock: () -> Void

    var body: some View {
        ZStack {
            Color.black
                .ignoresSafeArea()
                .contentShape(Rectangle())
                .onTapGesture {}
            VStack(spacing: 28) {
                Image(systemName: "lock.fill").font(.system(size: 44))
                Text("Touchpad Locked").font(.headline)
                Text("Safe to put in your pocket. The glasses keep showing Heeler.")
                    .font(.footnote)
                    .multilineTextAlignment(.center)
                GlassesUnlockSlider(unlock: unlock).padding(.top, 24)
            }
            .padding()
            .foregroundStyle(.white.opacity(0.45))
        }
        .accessibilityAction(named: "Unlock", unlock)
    }
}

private struct GlassesUnlockSlider: View {
    let unlock: () -> Void
    @State private var offset: CGFloat = 0

    private static let width: CGFloat = 280
    private static let knob: CGFloat = 56
    private static let travel = width - knob - 8

    var body: some View {
        ZStack(alignment: .leading) {
            Capsule()
                .fill(.white.opacity(0.08))
                .frame(width: Self.width, height: Self.knob + 8)
            Text("Slide to Unlock")
                .font(.subheadline)
                .frame(width: Self.width)
                .opacity(1 - offset / Self.travel)
            Circle()
                .fill(.white.opacity(0.25))
                .frame(width: Self.knob, height: Self.knob)
                .overlay(Image(systemName: "chevron.right.2").foregroundStyle(.white))
                .offset(x: 4 + offset)
                .gesture(
                    DragGesture()
                        .onChanged { offset = min(max(0, $0.translation.width), Self.travel) }
                        .onEnded { _ in
                            if offset >= Self.travel - 4 { unlock() }
                            withAnimation(.easeOut(duration: 0.2)) { offset = 0 }
                        })
        }
    }
}

@MainActor
enum GlassesPocketLock {
    private static var savedBrightness: CGFloat?

    static func engage() {
        guard let screen = UIApplication.shared.phoneWindowScenes.first?.screen else { return }
        if savedBrightness == nil { savedBrightness = screen.brightness }
        screen.brightness = 0
        UIDevice.current.isProximityMonitoringEnabled = true
    }

    static func release() {
        UIDevice.current.isProximityMonitoringEnabled = false
        restoreBrightness()
    }

    static func restoreBrightness() {
        guard let saved = savedBrightness else { return }
        UIApplication.shared.phoneWindowScenes.first?.screen.brightness = saved
        savedBrightness = nil
    }
}
