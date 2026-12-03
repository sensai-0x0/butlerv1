import ButlerQuickBar
import SwiftUI

extension QuickBarTheme {
    /// Edge highlight on glass (Glass & Enso "rim"); no token yet because tokens carry opaque hex only.
    private static let rimLightOpacity = 0.55
    private static let rimDarkOpacity = 0.12
    private static let shadowMargin: CGFloat = 32
    private static let inputFontSize: CGFloat = 17

    /// The bar's look, drawn from the generated design tokens.
    @MainActor static var butler: QuickBarTheme {
        QuickBarTheme(
            palette: .init(
                accent: ButlerStyle.accent,
                onAccent: ButlerStyle.onAccent,
                warning: ButlerStyle.warning,
                textPrimary: ButlerStyle.textPrimary,
                textSecondary: ButlerStyle.textSecondary,
                line: ButlerStyle.line,
                rimLight: .white.opacity(rimLightOpacity),
                rimDark: .white.opacity(rimDarkOpacity)
            ),
            metrics: .init(
                width: DesignTokens.Size.quickBarWidth,
                inputHeight: DesignTokens.Size.quickBarInputHeight,
                itemHeight: DesignTokens.Size.quickBarItemHeight,
                radius: DesignTokens.Radius.lg,
                controlRadius: DesignTokens.Radius.sm + 2,
                controlHeight: DesignTokens.Size.minTarget,
                gap: DesignTokens.Spacing.s3,
                inset: DesignTokens.Spacing.s4,
                inputFontSize: inputFontSize,
                bodySize: DesignTokens.TypeSize.body,
                captionSize: DesignTokens.TypeSize.caption,
                shadowMargin: shadowMargin
            ),
            move: .init(response: DesignTokens.Motion.springResponse, damping: DesignTokens.Motion.springDamping),
            pop: .init(response: DesignTokens.Motion.popResponse, damping: DesignTokens.Motion.popDamping),
            reducedDuration: DesignTokens.Motion.fast
        )
    }
}
