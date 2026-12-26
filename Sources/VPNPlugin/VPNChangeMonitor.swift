import Foundation
import OSLog
import SystemConfiguration

private let logger = Logger(subsystem: "com.statusbar", category: "VPNChangeMonitor")

/// Reports changes to VPN sessions and to the configuration store without polling.
///
/// `onChange` runs on an internal queue. It also runs once after each source starts,
/// so a change made before the source was active is not missed.
///
/// All mutable state is confined to `queue`.
final class VPNChangeMonitor: @unchecked Sendable {
    /// The system saves the store twice within a few milliseconds.
    private static let coalescingDelay: DispatchTimeInterval = .milliseconds(200)

    private let queue = DispatchQueue(label: "com.statusbar.vpn.monitor", qos: .utility)
    private let configurationPath: String
    private let retryInterval: DispatchTimeInterval
    private let onChange: @Sendable () -> Void

    private var isRunning = false
    private var isNotificationPending = false
    private var isRetryPending = false
    private var sessionStore: SCDynamicStore?
    private var fileSource: DispatchSourceFileSystemObject?

    init(
        configurationPath: String = VPNConfigurationStore.defaultPath,
        retryInterval: DispatchTimeInterval = .seconds(5),
        onChange: @escaping @Sendable () -> Void
    ) {
        self.configurationPath = configurationPath
        self.retryInterval = retryInterval
        self.onChange = onChange
    }

    deinit {
        fileSource?.cancel()
        if let sessionStore { SCDynamicStoreSetDispatchQueue(sessionStore, nil) }
    }

    func start() {
        queue.async { [self] in
            guard !isRunning else { return }
            isRunning = true
            connect()
        }
    }

    func stop() {
        queue.async { [self] in
            isRunning = false
            fileSource?.cancel()
            fileSource = nil
            if let sessionStore { SCDynamicStoreSetDispatchQueue(sessionStore, nil) }
            sessionStore = nil
        }
    }

    /// Starts the sources that are not active, and tries again later if one fails.
    private func connect() {
        guard isRunning else { return }
        if sessionStore == nil {
            sessionStore = makeSessionStore()
            if sessionStore != nil { notifySoon() }
        }
        if fileSource == nil { watchConfiguration() }

        guard sessionStore == nil || fileSource == nil, !isRetryPending else { return }
        logger.debug("cannot watch every VPN source, retrying")
        isRetryPending = true
        queue.asyncAfter(deadline: .now() + retryInterval) { [weak self] in
            self?.isRetryPending = false
            self?.connect()
        }
    }

    private func notifySoon() {
        guard isRunning, !isNotificationPending else { return }
        isNotificationPending = true
        queue.asyncAfter(deadline: .now() + Self.coalescingDelay) { [weak self] in
            guard let self else { return }
            isNotificationPending = false
            if isRunning { onChange() }
        }
    }

    // MARK: - Sessions

    private final class WeakMonitor {
        weak var monitor: VPNChangeMonitor?
        init(_ monitor: VPNChangeMonitor) { self.monitor = monitor }
    }

    private func makeSessionStore() -> SCDynamicStore? {
        let weakMonitor = WeakMonitor(self)
        // The store retains `weakMonitor` through these callbacks when it is created.
        var context = SCDynamicStoreContext(
            version: 0,
            info: Unmanaged.passUnretained(weakMonitor).toOpaque(),
            retain: { UnsafeRawPointer(Unmanaged<WeakMonitor>.fromOpaque($0).retain().toOpaque()) },
            release: { Unmanaged<WeakMonitor>.fromOpaque($0).release() },
            copyDescription: nil
        )
        let callback: SCDynamicStoreCallBack = { _, _, info in
            guard let info else { return }
            Unmanaged<WeakMonitor>.fromOpaque(info).takeUnretainedValue().monitor?.notifySoon()
        }
        let created = withExtendedLifetime(weakMonitor) {
            SCDynamicStoreCreate(nil, "VPNPlugin" as CFString, callback, &context)
        }
        guard let store = created,
              SCDynamicStoreSetNotificationKeys(store, nil, [VPNService.sessionKeyPattern] as CFArray),
              SCDynamicStoreSetDispatchQueue(store, queue)
        else { return nil }
        return store
    }

    // MARK: - Configuration store

    /// Watches the configuration file or, while it does not exist, its directory.
    private func watchConfiguration() {
        fileSource?.cancel()
        fileSource = nil

        var descriptor = open(configurationPath, O_EVTONLY)
        if descriptor < 0, errno == ENOENT {
            descriptor = open((configurationPath as NSString).deletingLastPathComponent, O_EVTONLY)
        }
        guard descriptor >= 0 else { return }

        let source = DispatchSource.makeFileSystemObjectSource(
            fileDescriptor: descriptor,
            eventMask: [.write, .extend, .delete, .rename],
            queue: queue
        )
        source.setRegistrationHandler { [weak self] in self?.configurationMayHaveChanged(descriptor) }
        source.setEventHandler { [weak self] in self?.configurationMayHaveChanged(descriptor) }
        source.setCancelHandler { close(descriptor) }
        fileSource = source
        source.resume()
    }

    /// The system saves by replacing the file, which leaves `descriptor` on the old
    /// one. Checking on registration too covers a file replaced while the watch was
    /// being set up.
    private func configurationMayHaveChanged(_ descriptor: Int32) {
        guard isRunning else { return }
        var watched = stat()
        var current = stat()
        let exists = stat(configurationPath, &current) == 0
        let isWatchingDirectory = fstat(descriptor, &watched) == 0 && watched.st_mode & S_IFMT == S_IFDIR
        if !exists, isWatchingDirectory { return }

        notifySoon()
        if !exists || watched.st_ino != current.st_ino {
            watchConfiguration()
            connect()
        }
    }
}
