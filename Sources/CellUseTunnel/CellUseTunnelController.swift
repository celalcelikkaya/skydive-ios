#if os(iOS)
import Foundation
import Darwin
@preconcurrency import NetworkExtension

/// Host-app controller. Retain one instance per embedded provider identifier.
/// Starting the VPN does not establish pairing or a developer-service session.
@MainActor
public final class CellUseTunnelController {
    public let providerBundleIdentifier: String
    private var manager: NETunnelProviderManager?
    private var busy = false
    private var cancelled = false
    /// Changes only when an explicit connect starts our own tunnel. Reading
    /// the initial status alone misses profiles already running at cold launch.
    public private(set) var manualStartGeneration: UInt64 = 0

    public init(providerBundleIdentifier: String) {
        self.providerBundleIdentifier = providerBundleIdentifier
    }

    private var sharedRoute: ExistingLocalRoute.Route?
    /// False in builds signed without the packet tunnel extension.
    public nonisolated static let bundlesProvider: Bool = {
        guard let folder = Bundle.main.builtInPlugInsURL,
              let items = try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil) else { return false }
        return items.contains { url in
            let info = Bundle(url: url)?.infoDictionary?["NSExtension"] as? [String: Any]
            return info?["NSExtensionPointIdentifier"] as? String == "com.apple.networkextension.packet-tunnel"
        }
    }()
    public var usingExistingRoute: Bool { sharedRoute != nil }
    public var status: NEVPNStatus {
        if let sharedRoute { return ExistingLocalRoute.current() == sharedRoute ? .connected : .disconnected }
        return manager?.connection.status ?? .invalid
    }

    /// Saves the profile (iOS can ask for consent), starts it, and waits for connected.
    /// The timeout covers tunnel startup, not time spent in the system consent dialog.
    public func connect(configuration: TunnelConfiguration = .standard,
                        displayName: String = "cell-use local connection",
                        confirmSwitch: @MainActor () async -> Bool = { false }) async throws {
        guard !busy else { throw TunnelError.operationInProgress }
        guard !providerBundleIdentifier.isEmpty else { throw TunnelError.invalidConfiguration }
        busy = true
        cancelled = false
        defer { busy = false }

        sharedRoute = nil
        // Without the bundled provider, another app has to supply the route.
        guard Self.bundlesProvider else {
            guard configuration == .standard, let route = await ExistingLocalRoute.verify() else {
                throw TunnelError.connectionStopped
            }
            try checkCancellation()
            sharedRoute = route
            return
        }
        let saved = try await NETunnelProviderManager.loadAllFromPreferences()
        try checkCancellation()
        let matches = saved.filter {
            ($0.protocolConfiguration as? NETunnelProviderProtocol)?.providerBundleIdentifier
                == providerBundleIdentifier
        }
        guard matches.count <= 1 else { throw TunnelError.invalidConfiguration }
        let manager = matches.first ?? NETunnelProviderManager()
        self.manager = manager
        // A previous connection can still be stopping when the host retries.
        // Wait for that same profile rather than asking the user to retry again.
        if manager.connection.status == .disconnecting {
            let deadline = ContinuousClock.now.advanced(by: .seconds(15))
            while manager.connection.status == .disconnecting {
                try checkCancellation()
                guard ContinuousClock.now < deadline else { throw TunnelError.connectionTimedOut }
                try await Task.sleep(for: .milliseconds(150))
            }
        }
        guard let approval = try await VPNRoutePolicy.resolve(
            candidates: ExistingLocalRoute.activeTunnels,
            reuse: {
                try self.checkCancellation()
                if try await self.reuseOwnProfile(manager, matching: configuration) { return true }
                guard configuration == .standard else { return false }
                let shared = await ExistingLocalRoute.verify()
                try self.checkCancellation()
                // Status can change while the round-trip probe is in flight.
                if try await self.reuseOwnProfile(manager, matching: configuration) { return true }
                guard let shared else { return false }
                self.sharedRoute = shared
                return true
            },
            confirm: confirmSwitch
        ) else { return }
        try checkCancellation()
        guard approval.permits(try ExistingLocalRoute.activeTunnels()) else { throw TunnelError.configurationInUse }
        let tunnel = NETunnelProviderProtocol()
        tunnel.providerBundleIdentifier = providerBundleIdentifier
        tunnel.serverAddress = configuration.deviceAddress
        tunnel.providerConfiguration = configuration.providerValues
        tunnel.disconnectOnSleep = false
        manager.protocolConfiguration = tunnel
        manager.localizedDescription = displayName
        manager.isEnabled = true
        manager.isOnDemandEnabled = false
        try await manager.saveToPreferences()
        try checkCancellation()
        // Reload the saved configuration before requesting its connection.
        try await manager.loadFromPreferences()
        try checkCancellation()
        // iOS can spend an arbitrary time in the profile permission dialog.
        guard approval.permits(try ExistingLocalRoute.activeTunnels()) else { throw TunnelError.configurationInUse }
        try manager.connection.startVPNTunnel()
        manualStartGeneration &+= 1
        do {
            try await waitUntilConnected(manager)
        } catch {
            manager.connection.stopVPNTunnel()
            throw error
        }
    }

    private func reuseOwnProfile(_ manager: NETunnelProviderManager,
                                 matching configuration: TunnelConfiguration) async throws -> Bool {
        switch manager.connection.status {
        case .connected, .connecting, .reasserting:
            let tunnel = manager.protocolConfiguration as? NETunnelProviderProtocol
            guard tunnel?.providerBundleIdentifier == providerBundleIdentifier,
                  (try? TunnelConfiguration(providerValues: tunnel?.providerConfiguration)) == configuration
            else { throw TunnelError.configurationInUse }
            try await waitUntilConnected(manager)
            return true
        case .disconnecting: throw TunnelError.operationInProgress
        default: return false
        }
    }

    /// Renew only our own still-connected, standard, manually started route.
    /// Never rewrite preferences, displace another VPN or restart after Stop.
    public func renewStalledRoute(until deadline: ContinuousClock.Instant,
                                  eligible: @MainActor () -> Bool) async throws -> Bool {
        try checkCancellation()
        guard sharedRoute == nil, !busy, let manager, manager.isEnabled, !manager.isOnDemandEnabled,
              let tunnel = manager.protocolConfiguration as? NETunnelProviderProtocol,
              tunnel.providerBundleIdentifier == providerBundleIdentifier,
              (try? TunnelConfiguration(providerValues:tunnel.providerConfiguration)) == .standard,
              manager.connection.status == .connected, eligible(),
              ContinuousClock.now.advanced(by:.seconds(2)) < deadline,
              let own = ExistingLocalRoute.current(),
              own.address == inet_addr(TunnelConfiguration.standard.interfaceAddress),
              try ExistingLocalRoute.activeTunnels() == [own.index] else { return false }
        busy = true
        defer { busy = false }
        manager.connection.stopVPNTunnel()
        while manager.connection.status != .disconnected {
            try checkCancellation()
            guard eligible(), ContinuousClock.now < deadline,
                  manager.connection.status != .invalid else { throw TunnelError.connectionStopped }
            try await Task.sleep(for:.milliseconds(100))
        }
        try checkCancellation()
        guard eligible(), ContinuousClock.now < deadline, try ExistingLocalRoute.activeTunnels().isEmpty
        else { throw TunnelError.connectionStopped }
        try manager.connection.startVPNTunnel()
        do {
            try await waitUntilConnected(manager, until:deadline, eligible:eligible)
            return true
        } catch {
            manager.connection.stopVPNTunnel()
            throw error
        }
    }

    /// Recover a tunnel lost during an active connection request. Never create,
    /// enable, or rewrite a profile, or reverse an explicit disconnect.
    public func recoverInterruptedStart() async throws -> Bool {
        try checkCancellation()
        guard sharedRoute == nil, !busy, let manager else { return false }
        busy = true
        defer { busy = false }
        try await manager.loadFromPreferences()
        try checkCancellation()
        guard manager.isEnabled, !manager.isOnDemandEnabled,
              let tunnel = manager.protocolConfiguration as? NETunnelProviderProtocol,
              tunnel.providerBundleIdentifier == providerBundleIdentifier,
              (try? TunnelConfiguration(providerValues:tunnel.providerConfiguration)) == .standard
        else { return false }
        switch manager.connection.status {
        case .connected: return true
        case .disconnected:
            // Automatic recovery has no current user decision.
            guard try ExistingLocalRoute.activeTunnels().isEmpty else { return false }
            try manager.connection.startVPNTunnel()
        case .connecting, .reasserting: break
        default: return false
        }
        try await waitUntilConnected(manager)
        return true
    }

    /// Stops only the profile selected by this controller, including pending startup.
    public func disconnect() {
        cancelled = true
        if sharedRoute != nil { sharedRoute = nil; return }
        manager?.connection.stopVPNTunnel()
    }

    private func checkCancellation() throws {
        try Task.checkCancellation()
        if cancelled { throw CancellationError() }
    }

    private func waitUntilConnected(_ manager: NETunnelProviderManager,
                                    until limit: ContinuousClock.Instant? = nil,
                                    eligible: @MainActor () -> Bool = { true }) async throws {
        let clock = ContinuousClock()
        let deadline = limit ?? clock.now.advanced(by: .seconds(15))
        var sawStarting = false
        while clock.now < deadline {
            try checkCancellation()
            guard eligible() else { throw CancellationError() }
            switch manager.connection.status {
            case .connected: return
            case .connecting, .reasserting: sawStarting = true
            case .invalid, .disconnecting: throw TunnelError.connectionStopped
            case .disconnected:
                if sawStarting { throw TunnelError.connectionStopped }
            @unknown default: throw TunnelError.connectionStopped
            }
            try await Task.sleep(for: .milliseconds(150))
        }
        throw TunnelError.connectionTimedOut
    }
}
#endif
