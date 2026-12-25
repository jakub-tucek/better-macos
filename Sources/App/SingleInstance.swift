import AppKit

/// Copies share preferences, shortcuts and recovery journals, so only one may run.
enum SingleInstance {
    struct Candidate: Equatable {
        let pid: Int32
        let launched: Date
    }

    /// The earliest launch wins, so two simultaneous launches agree on one owner.
    static func owner(current: Candidate, others: [Candidate]) -> Candidate? {
        others.filter { ($0.launched, $0.pid) < (current.launched, current.pid) }
            .min { ($0.launched, $0.pid) < ($1.launched, $1.pid) }
    }

    static func otherInstances() -> [NSRunningApplication] {
        guard let identifier = Bundle.main.bundleIdentifier else { return [] }
        return NSRunningApplication.runningApplications(withBundleIdentifier: identifier).filter {
            $0.processIdentifier != ProcessInfo.processInfo.processIdentifier && !$0.isTerminated && $0.activationPolicy != .prohibited
        }
    }

    static func runningOwner() -> NSRunningApplication? {
        let others = otherInstances()
        let current = Candidate(pid: ProcessInfo.processInfo.processIdentifier, launched: NSRunningApplication.current.launchDate ?? Date())
        let owner = owner(current: current, others: others.map { Candidate(pid: $0.processIdentifier, launched: $0.launchDate ?? .distantPast) })
        return others.first { $0.processIdentifier == owner?.pid }
    }

    static func linkHandlerStatus(handler: URL?, handlerIdentifier: String?, bundle: URL, identifier: String?) -> String {
        guard let handler, let identifier, handlerIdentifier == identifier else { return "external" }
        return handler.standardizedFileURL.path == bundle.standardizedFileURL.path ? "ready" : "unavailable"
    }

    static func linkHandlerStatus() -> String {
        let handler = URL(string: "https://example.com").flatMap { NSWorkspace.shared.urlForApplication(toOpen: $0) }
        return linkHandlerStatus(handler: handler, handlerIdentifier: handler.flatMap { Bundle(url: $0)?.bundleIdentifier },
                                 bundle: Bundle.main.bundleURL, identifier: Bundle.main.bundleIdentifier)
    }
}

/// Runs instead of the normal host: passes links to the running copy, then exits.
final class InstanceHandoffDelegate: NSObject, NSApplicationDelegate {
    private let owner: URL
    private let open: ([URL], URL, @escaping () -> Void) -> Void
    private let finish: () -> Void
    private var forwarded = false

    init(owner: URL, open: @escaping ([URL], URL, @escaping () -> Void) -> Void = InstanceHandoffDelegate.openInOwner,
         finish: @escaping () -> Void = { exit(0) }) {
        self.owner = owner
        self.open = open
        self.finish = finish
    }

    func application(_ application: NSApplication, open urls: [URL]) { forward(urls) }

    func applicationDidFinishLaunching(_ notification: Notification) {
        // A launch link can arrive just after this callback.
        DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [self] in
            if !forwarded { forward([]) }
        }
    }

    func forward(_ urls: [URL]) {
        forwarded = true
        open(urls, owner) { [self] in DispatchQueue.main.async { self.finish() } }
    }

    private static func openInOwner(_ urls: [URL], owner: URL, completion: @escaping () -> Void) {
        let configuration = NSWorkspace.OpenConfiguration()
        if urls.isEmpty {
            NSWorkspace.shared.openApplication(at: owner, configuration: configuration) { _, _ in completion() }
        } else {
            NSWorkspace.shared.open(urls, withApplicationAt: owner, configuration: configuration) { _, _ in completion() }
        }
    }
}
