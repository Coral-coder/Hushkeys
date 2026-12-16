import UIKit
import ObjectiveC

/// Looks for a way to tell iOS not to draw the strip under the keyboard (the "chin" with the globe).
///
/// Nobody documents one, so this searches at run time instead of guessing: it lists every method on our
/// input view controller, its window and our root view whose name mentions the dock, the globe, a bottom
/// inset or similar, and writes the list down for the Hushkeys app to show. Then it tries the ones that
/// look like an off switch: setters that take a single BOOL, called with the value that should mean "no
/// dock" (YES for hide, NO for show, has or wants).
///
/// Safety: only methods whose type encoding says "void, takes one BOOL" are called, inside an Objective-C
/// exception catch. Before calling, it writes down that a try is under way and clears that note after. If
/// the keyboard dies mid-try, the note is still there next time and the calls are skipped for good, so a
/// bad call can only ever cost one keyboard launch.
@MainActor
enum DockProbe {
    private static let words = ["dock", "globe", "bottompadding", "bottominset", "bottomedge", "chin",
                                "placeholder", "safearea", "homeindicator", "inputmodeswitch", "footer"]
    private static let tryingKey = "dockProbeTrying"
    private static let skipKey = "dockProbeSkip"

    static func run(controller: UIInputViewController) -> [String] {
        var log: [String] = []
        let defaults = Prefs.defaults
        if defaults.bool(forKey: tryingKey) {
            defaults.set(true, forKey: skipKey)
            defaults.set(false, forKey: tryingKey)
            log.append("dock probe: the last try ended the keyboard, so the switch calls are off from now on")
        }
        var targets: [(String, NSObject, AnyClass)] = [("controller", controller, UIViewController.self)]
        if let root = controller.view { targets.append(("root view", root, UIView.self)) }
        if let window = controller.view.window { targets.append(("window", window, UIView.self)) }
        if let parent = controller.parent { targets.append(("parent", parent, UIViewController.self)) }

        var switches: [(NSObject, Selector, Bool, String)] = []
        for (label, object, stop) in targets {
            let found = methods(of: type(of: object), above: stop)
            log.append("\(label) \(NSStringFromClass(type(of: object))): \(found.isEmpty ? "no matching methods" : found.map(\.0).joined(separator: " "))")
            for (name, encoding) in found where name.hasSuffix(":") && name.filter({ $0 == ":" }).count == 1 {
                guard takesOneBool(encoding), let value = offValue(for: name) else { continue }
                switches.append((object, NSSelectorFromString(name), value, "\(label).\(name)(\(value ? "YES" : "NO"))"))
            }
        }

        guard !switches.isEmpty else {
            log.append("dock probe: no off switch found to try")
            return log
        }
        guard !defaults.bool(forKey: skipKey) else {
            log.append("dock probe: skipped \(switches.count) switches after an earlier crash")
            return log
        }
        defaults.set(true, forKey: tryingKey)
        for (object, selector, value, title) in switches {
            if let exception = HKCatchException({ callBool(object, selector, value) }) {
                log.append("tried \(title): refused (\(exception.name.rawValue))")
            } else {
                log.append("tried \(title): no error")
            }
        }
        defaults.set(false, forKey: tryingKey)
        controller.view.setNeedsLayout()
        controller.view.superview?.setNeedsLayout()
        return log
    }

    /// What `methods(of:above:)` found for each class. A class's methods don't change while the keyboard runs,
    /// and listing UIView's and UIViewController's thousands of methods again on every open was main-thread
    /// work just after the keyboard appeared.
    private static var methodLists: [[ObjectIdentifier]: [(String, String)]] = [:]

    /// Methods on `cls` and its superclasses below `stop` whose names contain one of the words.
    private static func methods(of cls: AnyClass, above stop: AnyClass) -> [(String, String)] {
        let listKey = [ObjectIdentifier(cls), ObjectIdentifier(stop)]
        if let known = methodLists[listKey] { return known }
        var result: [(String, String)] = []
        var seen = Set<String>()
        var current: AnyClass? = cls
        var depth = 0
        while let c = current, depth < 8 {
            var count: UInt32 = 0
            if let list = class_copyMethodList(c, &count) {
                for i in 0..<Int(count) {
                    let method = list[i]
                    let name = NSStringFromSelector(method_getName(method))
                    let lower = name.lowercased()
                    guard !seen.contains(name), words.contains(where: { lower.contains($0) }) else { continue }
                    seen.insert(name)
                    let encoding = method_getTypeEncoding(method).map { String(cString: $0) } ?? ""
                    result.append((name, encoding))
                }
                free(list)
            }
            if c === stop { break }
            current = class_getSuperclass(c)
            depth += 1
        }
        methodLists[listKey] = result
        return result
    }

    /// "v@:B" or "v@:c" with offsets, e.g. "v20@0:8B16".
    private static func takesOneBool(_ encoding: String) -> Bool {
        let letters = encoding.filter { !$0.isNumber }
        return letters == "v@:B" || letters == "v@:c"
    }

    /// The BOOL that should mean "no dock" for a setter's name, or nil when the name doesn't say.
    private static func offValue(for name: String) -> Bool? {
        let lower = name.lowercased()
        guard lower.contains("dock") || lower.contains("globe") || lower.contains("chin") else { return nil }
        if lower.contains("hide") || lower.contains("hidden") || lower.contains("suppress") || lower.contains("disable") {
            return true
        }
        if lower.contains("show") || lower.contains("has") || lower.contains("wants") || lower.contains("needs")
            || lower.contains("visible") || lower.contains("enable") || lower.contains("uses") {
            return false
        }
        return nil
    }

    private static func callBool(_ object: NSObject, _ selector: Selector, _ value: Bool) {
        guard let method = class_getInstanceMethod(type(of: object), selector) else { return }
        typealias Setter = @convention(c) (AnyObject, Selector, Bool) -> Void
        let imp = unsafeBitCast(method_getImplementation(method), to: Setter.self)
        imp(object, selector, value)
    }
}
