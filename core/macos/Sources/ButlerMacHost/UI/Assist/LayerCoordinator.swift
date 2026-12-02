import AppKit
import ButlerCore
import SwiftUI

/// Owns the chip, card, confirmation and flash panels and enforces the layer rules
/// (task-uiux 3.6): one chip per context, card focus only on explicit open, confirmation
/// blocks until answered. Dismissal on "click outside" comes from Accessibility focus and
/// app-activation changes, never from a global event monitor.
@MainActor
final class LayerCoordinator {
    private let chip = ContextChipPanel()
    private let card = ContextCardPanel()
    private let confirmation = ConfirmationPanel()
    private let flash = FlashPanel()

    var onCardEscape: (() -> Void)? {
        didSet { card.onEscape = onCardEscape }
    }

    var isCardVisible: Bool { card.isVisible }
    var isConfirming: Bool { confirmation.isVisible }

    // MARK: Chip

    func showChip(style: OfferStyle, shortcut: String, appName: String, anchor: CGRect?,
                  label: String? = nil, onOpen: @escaping () -> Void, onDisableApp: @escaping () -> Void) {
        let size = chip.host(ChipView(style: style, shortcut: shortcut, appName: appName,
                                      onOpen: onOpen, onDisableApp: onDisableApp, labelOverride: label))
        chip.setFrame(frame(for: size, anchor: anchor), display: true)
        chip.orderFrontRegardless()
        NSAccessibility.post(element: chip, notification: .created)
    }

    func hideChip() {
        chip.orderOut(nil)
    }

    // MARK: Card

    func showCard<V: View>(_ view: V, anchor: CGRect?, focus: Bool) {
        hideChip()
        let size = card.host(view)
        let wasVisible = card.isVisible
        let target = wasVisible
            ? NSRect(origin: CGPoint(x: card.frame.minX, y: card.frame.maxY - size.height), size: size)
            : frame(for: size, anchor: anchor)
        card.setFrame(target, display: true)
        if focus {
            card.makeKeyAndOrderFront(nil)
        } else {
            card.orderFrontRegardless()
        }
    }

    func hideCard() {
        card.orderOut(nil)
    }

    // MARK: Confirmation

    func confirm(title: String, scope: String, segments: [DiffSegment], destructive: Bool,
                 onConfirm: @escaping () -> Void, onCancel: @escaping () -> Void) {
        let finish: (Bool) -> Void = { [weak self] confirmed in
            self?.confirmation.orderOut(nil)
            confirmed ? onConfirm() : onCancel()
        }
        let size = confirmation.host(ConfirmationView(
            title: title, scope: scope, segments: segments, destructive: destructive,
            onConfirm: { finish(true) }, onCancel: { finish(false) }
        ))
        confirmation.onEscape = { finish(false) }
        let screen = NSScreen.main?.visibleFrame ?? .zero
        confirmation.setFrame(NSRect(x: screen.midX - size.width / 2, y: screen.midY - size.height / 2,
                                     width: size.width, height: size.height), display: true)
        confirmation.makeKeyAndOrderFront(nil)
    }

    // MARK: Flash

    /// 160 ms highlight over the changed range, then fade (skipped with Reduce Motion).
    func flash(over anchor: CGRect?) {
        guard let anchor, !ButlerStyle.reduceMotion else { return }
        let view = NSView(frame: NSRect(origin: .zero, size: anchor.size))
        view.wantsLayer = true
        view.layer?.backgroundColor = DesignTokens.Palette.accent.withAlphaComponent(0.25).cgColor
        view.layer?.cornerRadius = 3
        flash.contentView = view
        flash.setFrame(anchor.insetBy(dx: -2, dy: -2), display: true)
        flash.alphaValue = 1
        flash.orderFrontRegardless()
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = DesignTokens.Motion.base
            ctx.timingFunction = CAMediaTimingFunction(name: .easeOut)
            flash.animator().alphaValue = 0
        } completionHandler: { [flash] in
            Task { @MainActor in flash.orderOut(nil) }
        }
    }

    func hideAll() {
        hideChip()
        hideCard()
    }

    private func frame(for size: CGSize, anchor: CGRect?) -> NSRect {
        let screen = anchor.flatMap { rect in NSScreen.screens.first { $0.frame.intersects(rect) } } ?? NSScreen.main
        let visible = screen?.visibleFrame ?? .zero
        guard let anchor else {
            return NSRect(x: visible.maxX - size.width - 16, y: visible.maxY - size.height - 16,
                          width: size.width, height: size.height)
        }
        return ChipPlacement.frame(for: size, anchor: anchor, visible: visible)
    }
}

/// Polite VoiceOver announcements that never interrupt typing (task-uiux 9.1).
@MainActor
final class Announcer {
    static let typingQuietPeriod: Duration = .seconds(1)

    private var lastTyping: ContinuousClock.Instant?
    private var pending: Task<Void, Never>?

    func noteTyping() {
        lastTyping = .now
    }

    func announce(_ text: String) {
        pending?.cancel()
        pending = Task { [weak self] in
            while let last = self?.lastTyping, ContinuousClock.now - last < Self.typingQuietPeriod {
                try? await Task.sleep(for: .milliseconds(250))
                if Task.isCancelled { return }
            }
            NSAccessibility.post(
                element: NSApp as Any,
                notification: .announcementRequested,
                userInfo: [
                    .announcement: text,
                    .priority: NSAccessibilityPriorityLevel.medium.rawValue
                ]
            )
        }
    }
}
