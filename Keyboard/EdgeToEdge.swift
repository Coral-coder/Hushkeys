import UIKit

/// Tries several ways to get the keyboard's look over the strips iOS 26 puts above and below it, and writes
/// down what each one found so the Hushkeys app can show it. Nothing here can crash the keyboard: every step
/// runs inside an Objective-C exception catch, and nothing private is called, only checked and logged.
///
/// 1. Bleed: the theme's background is drawn past the keyboard's top and bottom edges (see KeyboardView),
///    and clipping is turned off on every view between it and the window, so if iOS shows anything of ours
///    beyond our frame, the theme fills it.
/// 2. Paint: those same views get the theme's colour, and any system backdrop found in our own window is
///    hidden while a theme colour is set (DockTheming).
/// 3. Window: our window's clipping is turned off too, and its size is compared with the screen. If the
///    window is the keyboard's size, iOS only ever shows our frame, and the strips belong to the other app.
@MainActor
enum EdgeToEdge {
    static func apply(controller: UIInputViewController, hosting: UIView?, themeColor: UIColor?) {
        var log: [String] = ["\(Date().formatted(date: .abbreviated, time: .standard)), iOS \(UIDevice.current.systemVersion)"]
        guard Prefs.edgeToEdge else {
            log.append("experiment switched off")
            log.append(contentsOf: chinReport(controller: controller))
            Prefs.edgeLog = log
            return
        }
        if let exception = HKCatchException({
            var view: UIView? = hosting ?? controller.view
            var depth = 0
            while let current = view, depth < 14 {
                if current.clipsToBounds { current.clipsToBounds = false }
                if current.layer.masksToBounds { current.layer.masksToBounds = false }
                view = current.superview
                depth += 1
            }
            log.append("bleed: clipping off on \(depth) views up to the window")
            if let window = controller.view.window {
                window.clipsToBounds = false
                window.layer.masksToBounds = false
                let ours = controller.view.convert(controller.view.bounds, to: window)
                log.append("window \(Int(window.bounds.width))x\(Int(window.bounds.height)), keyboard at y \(Int(ours.minY)) to \(Int(ours.maxY))")
                if let screen = window.windowScene?.screen {
                    let onScreen = window.convert(ours, to: screen.coordinateSpace)
                    log.append("screen height \(Int(screen.bounds.height)); keyboard ends \(Int(screen.bounds.height - onScreen.maxY)) pt above the bottom")
                }
                log.append(ours.maxY < window.bounds.maxY - 1 || ours.minY > 1
                           ? "window is bigger than the keyboard: the bleed can reach the strips"
                           : "window is exactly the keyboard: the strips are drawn by the other app, outside our reach")
            }
        }) {
            log.append("bleed stopped: \(exception.name.rawValue) \(exception.reason ?? "")")
        }
        log.append(contentsOf: chinReport(controller: controller))
        log.append(contentsOf: DockTheming.apply(to: controller, background: themeColor))
        // The old off-switch probe (DockProbe) is no longer run: it called private iOS setters on every open,
        // found no switch, and could leave iOS's own keyboard views in a state that fails later.
        Prefs.edgeLog = log
    }

    /// The strip under the keys ("chin"): how tall it is, what iOS says should be in it, and what views of ours
    /// sit there. Read only; nothing is changed.
    private static func chinReport(controller: UIInputViewController) -> [String] {
        var lines: [String] = []
        if let exception = HKCatchException({
            let modes = UITextInputMode.activeInputModes
            let names = modes.compactMap { $0.primaryLanguage }.joined(separator: ", ")
            lines.append("chin: \(modes.count) keyboard(s) on [\(names)]; iOS asks for a globe key: \(controller.needsInputModeSwitchKey ? "yes" : "no"); dictation mic in strip: \(controller.hasDictationKey ? "yes" : "no")")
            guard let window = controller.view.window else {
                lines.append("chin: no window yet")
                return
            }
            let ours = controller.view.convert(controller.view.bounds, to: window)
            let safe = window.safeAreaInsets.bottom
            if let screen = window.windowScene?.screen {
                let onScreen = window.convert(ours, to: screen.coordinateSpace)
                let below = screen.bounds.height - onScreen.maxY
                lines.append("chin: \(Int(below.rounded())) pt from the keys to the screen bottom (home bar area \(Int(safe)) pt, so about \(Int(max(below - safe, 0).rounded())) pt of strip)")
            }
            lines.append("chin: our view's bottom inset \(Int(controller.view.safeAreaInsets.bottom)) pt, input view height \(Int(controller.inputView?.bounds.height ?? 0)) pt")
            // Anything in our own window that lies below the keys.
            var found: [String] = []
            func scan(_ view: UIView, depth: Int) {
                guard depth < 8, found.count < 12 else { return }
                for sub in view.subviews where !sub.isHidden && sub.alpha > 0.01 {
                    let f = sub.convert(sub.bounds, to: window)
                    if f.minY >= ours.maxY - 1, f.height > 0 {
                        found.append("\(type(of: sub)) \(Int(f.width))x\(Int(f.height)) at y \(Int(f.minY))")
                    }
                    scan(sub, depth: depth + 1)
                }
            }
            scan(window, depth: 0)
            lines.append(found.isEmpty
                         ? "chin: nothing of ours below the keys; the strip is drawn outside our window"
                         : "chin contents: " + found.joined(separator: "; "))
        }) {
            lines.append("chin report stopped: \(exception.name.rawValue) \(exception.reason ?? "")")
        }
        return lines
    }
}
