import UIKit

/// Tries to carry the keyboard's theme past its own view, toward the strips iOS 26 draws above the keys and
/// below them (the "dock" with the globe, the mic and the glass rim).
///
/// What the evidence says (December 2026): those strips belong to the app being typed into, not to this
/// extension. The extension's view is shown there as a remote view inside the app's keyboard window
/// (`UIRemoteKeyboardWindow` > `UIInputSetHostView` > `UIKeyboardDockView`), and developers who compared view
/// hierarchies report that the inset is a host-owned constraint and that nothing on the extension side changes
/// it. So this only does what can reach: paint the views between our view and our own window, hide a system
/// backdrop only if one turns up in our own window, and report what it saw so the app can show it.
///
/// Call it once from `viewWillAppear` or `viewDidAppear`, and again when the theme changes. It never calls a
/// private method; it only checks whether a few private selectors exist and logs the answer. Every step is
/// wrapped so an Objective-C exception becomes a log line instead of a crash.
@MainActor
enum DockTheming {
    /// Private selectors people have guessed at for hiding the dock. None of them appear in UIKit's header
    /// dumps; they're checked and logged, never called.
    private static let probes = [
        "_setDockHidden:", "setHasDockView:", "_hostWantsDock", "_setAutosizeToCurrentKeyboard:",
        "_alignsToContentViewController",
    ]
    /// Class-name fragments of the system's keyboard backdrop views.
    private static let backdropHints = ["Backdrop", "VisualEffect", "KBInputBackdrop", "KeyboardDock"]
    /// How far up the superview chain to look. The chain in an extension is short; this only bounds a surprise.
    private static let maxDepth = 12

    /// Paints `background` (or clear, so the system glass shows through evenly, when it's nil) behind our view
    /// and its superviews in this process, and returns what it found.
    @discardableResult
    static func apply(to controller: UIInputViewController, background: UIColor?) -> [String] {
        var log: [String] = []
        guard controller.isViewLoaded, let root = controller.view else {
            return ["view not loaded; nothing done"]
        }
        let fill = background ?? .clear
        let hideBackdrops = background != nil

        if let exception = HKCatchException({ run(controller, root, fill, hideBackdrops, &log) }) {
            log.append("stopped by \(exception.name.rawValue): \(exception.reason ?? "")")
        }
        return log
    }

    private static func run(_ controller: UIInputViewController, _ root: UIView, _ fill: UIColor,
                            _ hideBackdrops: Bool, _ log: inout [String]) {
        log.append("fill: \(hideBackdrops ? "theme color" : "clear (system glass shows through)")")
        log.append("globe needed: \(controller.needsInputModeSwitchKey), own mic: \(controller.hasDictationKey)")

        // Our own root view. In an extension it's a UIInputView; its style and self-sizing don't move the dock,
        // but they're logged so a change in a later iOS shows up.
        if let input = root as? UIInputView {
            log.append("root \(name(of: input)) style=\(input.inputViewStyle.rawValue) "
                + "selfSizing=\(input.allowsSelfSizing) frame=\(input.frame.integral)")
        } else {
            log.append("root \(name(of: root)) frame=\(root.frame.integral)")
        }
        root.backgroundColor = fill

        // The superviews between our view and our window, all in this process. Paint each one; for anything
        // beside the chain that looks like a system backdrop, hide it while a theme color is set.
        var child: UIView = root
        var current = root.superview
        var depth = 0
        while let view = current, depth < maxDepth {
            depth += 1
            log.append("up \(depth): \(name(of: view)) frame=\(view.frame.integral) clips=\(view.clipsToBounds)")
            view.backgroundColor = fill
            for sibling in view.subviews where sibling !== child && looksLikeBackdrop(sibling) {
                sibling.isHidden = hideBackdrops
                log.append("  \(hideBackdrops ? "hid" : "showed") \(name(of: sibling)) frame=\(sibling.frame.integral)")
            }
            child = view
            current = view.superview
        }

        guard let window = root.window else {
            log.append("no window yet; call again after the view appears")
            return
        }
        // If our window is taller than our view, the painted window covers the gap. Reports say it isn't:
        // the window matches our view and the strips are outside it, in the host app.
        let inWindow = root.convert(root.bounds, to: window)
        let above = inWindow.minY - window.bounds.minY
        let below = window.bounds.maxY - inWindow.maxY
        log.append("window \(name(of: window)) bounds=\(window.bounds.integral) "
            + "gap above=\(Int(above.rounded())) below=\(Int(below.rounded())) safe=\(window.safeAreaInsets)")
        if let hosted = boolValue(window, "_isHostedInAnotherProcess") {
            log.append("window hosted in another process: \(hosted)")
        }
        if let screen = window.windowScene?.screen {
            log.append("screen height=\(Int(screen.bounds.height)), our view ends \(Int(inWindow.maxY.rounded()))"
                + " pt into the window")
        }

        // Private selectors: presence only.
        let found = probes.filter { controller.responds(to: NSSelectorFromString($0)) }
        log.append("private selectors on controller: \(found.isEmpty ? "none" : found.joined(separator: ", "))")
        let dockClasses = ["UIKeyboardDockView", "UIInputSetHostView", "UIKBInputBackdropView",
                           "_UIRemoteKeyboardPlaceholderView"].filter { NSClassFromString($0) != nil }
        log.append("system classes loaded here: \(dockClasses.isEmpty ? "none" : dockClasses.joined(separator: ", "))"
            + " (loaded is not the same as in our window)")
    }

    private static func looksLikeBackdrop(_ view: UIView) -> Bool {
        let className = name(of: view)
        return backdropHints.contains { className.contains($0) }
    }

    private static func name(of object: AnyObject) -> String {
        NSStringFromClass(type(of: object))
    }

    /// Reads a BOOL getter only if the object answers to it, through KVC, inside the caller's exception catch.
    private static func boolValue(_ object: NSObject, _ getter: String) -> Bool? {
        guard object.responds(to: NSSelectorFromString(getter)) else { return nil }
        return (object.value(forKey: getter) as? NSNumber)?.boolValue
    }
}
