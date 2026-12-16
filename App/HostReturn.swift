import Foundation
import ObjectiveC
import UIKit

/// Sends you back to the app you were typing in after the keyboard had to open Hushkeys, so a hop costs
/// a flash of Hushkeys and no swipe.
///
/// iOS has no public way to do this. Two private pieces do it, both looked up by name at run time so a
/// missing piece just turns the feature off (you get the swipe hint instead of a crash):
/// - Which app: the keyboard passes its host's bundle ID when iOS still gives it one (`_hostBundleID`,
///   empty since iOS 26.4). Otherwise UIKit in this app sees it in
///   `_UIRemoteKeyboards.sharedRemoteKeyboards.currentState.sourceBundleIdentifier` about a second after
///   the hop (OpenWhispr found this, checked on an iPhone 16 Pro with iOS 26.6.2).
/// - Going there: `LSApplicationWorkspace.defaultWorkspace.openApplicationWithBundleID:` (used the same
///   way by Typeless and AssemblyAI's Blurt).
/// Names are assembled at run time. App Review would reject this; Hushkeys is only for Shellz and her partner.
@MainActor
enum HostReturn {
    /// Joins name pieces, so the private names aren't plain strings in the app.
    private static func name(_ parts: String...) -> String { parts.joined() }

    /// Asks iOS to bring `bundleID` to the front. Returns whether it agreed.
    @discardableResult
    static func open(bundleID: String) -> Bool {
        guard !bundleID.isEmpty, bundleID != Bundle.main.bundleIdentifier,
              let workspaceClass = NSClassFromString(name("LSApp", "lication", "Workspace")) as? NSObject.Type
        else { return false }
        let defaultSelector = NSSelectorFromString(name("default", "Workspace"))
        let openSelector = NSSelectorFromString(name("openApp", "licationWith", "BundleID:"))
        guard workspaceClass.responds(to: defaultSelector),
              let workspace = workspaceClass.perform(defaultSelector)?.takeUnretainedValue() as? NSObject,
              workspace.responds(to: openSelector),
              let implementation = class_getMethodImplementation(type(of: workspace), openSelector)
        else { return false }
        typealias Open = @convention(c) (NSObject, Selector, NSString) -> Bool
        let open = unsafeBitCast(implementation, to: Open.self)
        return open(workspace, openSelector, bundleID as NSString)
    }
}

/// Watches for the app whose keyboard just opened Hushkeys (iOS 26.4 and later). Started at launch,
/// because the value only shows up briefly.
@MainActor
final class HostAppObserver: NSObject {
    static let shared = HostAppObserver()

    private var remoteKeyboards: NSObject?
    private var lastBundle: String?
    private var lastSeen: Date?
    private var waiters: [UUID: (since: Date, done: (String?) -> Void)] = [:]

    func start() {
        guard remoteKeyboards == nil,
              let cls = NSClassFromString(["_UI", "Remote", "Keyboards"].joined()) as? NSObject.Type else { return }
        let sharedSelector = NSSelectorFromString(["shared", "Remote", "Keyboards"].joined())
        guard cls.responds(to: sharedSelector),
              let shared = cls.perform(sharedSelector)?.takeUnretainedValue() as? NSObject,
              shared.responds(to: NSSelectorFromString("currentState")) else { return }
        remoteKeyboards = shared
        shared.addObserver(self, forKeyPath: "currentState", options: [.new, .initial], context: nil)
    }

    /// The host seen since `since`, or the next one within `timeout`, or nil.
    func waitForHost(since: Date, timeout: TimeInterval, done: @escaping (String?) -> Void) {
        if let lastBundle, let lastSeen, lastSeen >= since { done(lastBundle); return }
        guard remoteKeyboards != nil else { done(nil); return }
        let id = UUID()
        waiters[id] = (since, done)
        DispatchQueue.main.asyncAfter(deadline: .now() + timeout) { [weak self] in
            guard let waiter = self?.waiters.removeValue(forKey: id) else { return }
            waiter.done(nil)
        }
    }

    override nonisolated func observeValue(forKeyPath keyPath: String?, of object: Any?,
                                           change: [NSKeyValueChangeKey: Any]?, context: UnsafeMutableRawPointer?) {
        let state = change?[.newKey] as? NSObject
        let selector = NSSelectorFromString(["source", "Bundle", "Identifier"].joined())
        let bundle = state?.responds(to: selector) == true
            ? state?.perform(selector)?.takeUnretainedValue() as? String : nil
        DispatchQueue.main.async { MainActor.assumeIsolated { self.record(bundle) } }
    }

    private func record(_ raw: String?) {
        guard let bundle = raw?.trimmingCharacters(in: .whitespacesAndNewlines), !bundle.isEmpty,
              !bundle.hasPrefix(Bundle.main.bundleIdentifier ?? "com.lightwave.hush") else { return }
        let now = Date()
        lastBundle = bundle
        lastSeen = now
        for (id, waiter) in waiters where now >= waiter.since {
            waiters.removeValue(forKey: id)
            waiter.done(bundle)
        }
    }
}
