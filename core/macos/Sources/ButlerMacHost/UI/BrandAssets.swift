import AppKit

/// Named images compiled into the app's asset catalog (`Resources/Assets.xcassets`).
///
/// Assets live in the main bundle, so they resolve in `Butler.app` (Xcode or `make app`).
/// Under a bare `swift run` there is no asset catalog; every accessor returns `nil` and
/// callers fall back to text so the UI never breaks.
public enum BrandAssets {
    static let menuBarIconName = "MenuBarIcon"
    static let logoName = "BrandLogo"

    /// Monochrome template mark for the menu bar; AppKit tints it for light/dark and highlight states.
    @MainActor
    public static func menuBarIcon(bundle: Bundle = .main) -> NSImage? {
        guard let image = bundle.image(forResource: menuBarIconName)?.copy() as? NSImage else {
            return nil
        }
        image.isTemplate = true
        image.size = NSSize(width: 18, height: 18)
        image.accessibilityDescription = "Butler"
        return image
    }

    /// Full-colour logo for in-app surfaces such as the console header.
    @MainActor
    public static func logo(bundle: Bundle = .main) -> NSImage? {
        bundle.image(forResource: logoName)
    }
}
