import SwiftUI

/// Visual values for the bar. The host builds this from the generated `DesignTokens`, so the
/// bar shares one source of truth with the rest of Butler without depending on the host module.
public struct QuickBarTheme {
    public struct Palette {
        public let accent: Color
        public let onAccent: Color
        public let warning: Color
        public let textPrimary: Color
        public let textSecondary: Color
        public let line: Color
        /// Hairline highlight on the glass edge, per appearance.
        public let rimLight: Color
        public let rimDark: Color

        public init(accent: Color, onAccent: Color, warning: Color, textPrimary: Color, textSecondary: Color,
                    line: Color, rimLight: Color, rimDark: Color) {
            self.accent = accent
            self.onAccent = onAccent
            self.warning = warning
            self.textPrimary = textPrimary
            self.textSecondary = textSecondary
            self.line = line
            self.rimLight = rimLight
            self.rimDark = rimDark
        }
    }

    public struct Metrics {
        public let width: CGFloat
        public let inputHeight: CGFloat
        public let itemHeight: CGFloat
        public let radius: CGFloat
        public let controlRadius: CGFloat
        public let controlHeight: CGFloat
        public let gap: CGFloat
        public let inset: CGFloat
        public let inputFontSize: CGFloat
        public let bodySize: CGFloat
        public let captionSize: CGFloat
        /// Transparent margin around the bar so its shadow is not clipped by the window.
        public let shadowMargin: CGFloat

        public init(width: CGFloat, inputHeight: CGFloat, itemHeight: CGFloat, radius: CGFloat,
                    controlRadius: CGFloat, controlHeight: CGFloat, gap: CGFloat, inset: CGFloat,
                    inputFontSize: CGFloat, bodySize: CGFloat, captionSize: CGFloat, shadowMargin: CGFloat) {
            self.width = width
            self.inputHeight = inputHeight
            self.itemHeight = itemHeight
            self.radius = radius
            self.controlRadius = controlRadius
            self.controlHeight = controlHeight
            self.gap = gap
            self.inset = inset
            self.inputFontSize = inputFontSize
            self.bodySize = bodySize
            self.captionSize = captionSize
            self.shadowMargin = shadowMargin
        }
    }

    public struct Spring {
        public let response: Double
        public let damping: Double

        public init(response: Double, damping: Double) {
            self.response = response
            self.damping = damping
        }

        var animation: Animation { .spring(response: response, dampingFraction: damping) }
    }

    public let palette: Palette
    public let metrics: Metrics
    /// Movement: the row growing, items changing.
    public let move: Spring
    /// Answers to a press: entrance, buttons.
    public let pop: Spring
    /// Crossfade used instead of movement when Reduce Motion is on.
    public let reducedDuration: Double

    public init(palette: Palette, metrics: Metrics, move: Spring, pop: Spring, reducedDuration: Double) {
        self.palette = palette
        self.metrics = metrics
        self.move = move
        self.pop = pop
        self.reducedDuration = reducedDuration
    }

    /// Full window size: the tallest bar plus the shadow margin on every side.
    public var windowSize: CGSize {
        CGSize(width: metrics.width + metrics.shadowMargin * 2,
               height: metrics.inputHeight + metrics.itemHeight + 1 + metrics.shadowMargin * 2)
    }

    func motion(_ spring: Spring, reduce: Bool) -> Animation {
        reduce ? .easeOut(duration: reducedDuration) : spring.animation
    }
}
