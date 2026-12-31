import Foundation
import Network
import Combine
import CryptoKit
import Security

@MainActor
final class KVMDeviceManager: NSObject, ObservableObject {
    @Published var availableDevices: [KVMDevice] = []
    @Published var connectedDevice: KVMDevice?
    @Published private var connectionAttempt: UUID?
    var isStartingConnection: Bool { connectionAttempt != nil }
    @Published private(set) var automaticConnectionAddress: String?
    @Published var glkvmClient: GLKVMClient?
    @Published var isScanning = false
    @Published var scanProgress: Double = 0.0
    @Published var autoScanEnabled: Bool = false
    /// Credential keys (`host:port`) of devices with a password saved in the Keychain.
    @Published private(set) var savedPasswordDeviceKeys: Set<String> = []
    
    private var networkMonitor: NWPathMonitor?
    private var scanTimer: Timer?
    private var deviceDiscoverySessions: [NWBrowser] = []

    // Discovery probes send no credentials, so they accept any certificate and pin nothing.
    private let probeSession: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 2
        config.timeoutIntervalForResource = 3
        return URLSession(configuration: config, delegate: DeviceTLSDelegate.unpinned(), delegateQueue: nil)
    }()

    private let commonProbeTargets: [(host: String, port: Int)] = [
        ("192.168.200.5", 443),
        ("192.168.200.1", 443),
        ("192.168.200.1", 80),
    ]

    private static let savedDevicesKey = "overlook.saved_devices.v1"
    private static let automaticConnectionKey = "overlook.connectOnLaunch.v1"
    private var didCheckStartupConnection = false

    private struct PersistedDevice: Codable, Hashable {
        let host: String
        let port: Int
        let name: String
        let type: KVMDeviceType
        // Tokens are kept in the Keychain and written here as "". The field remains so older
        // builds can still read the list; it holds a token only until its Keychain write succeeds.
        var authToken: String
        let capabilities: Set<KVMCapability>
        // Optional so records saved before this setting existed still decode (as Automatic).
        var pasteKeymap: String?
        var customName: String?
    }
    
    private let deviceDefaults: UserDefaults

    private let credentials: any DeviceCredentialStoring
    /// Tests replace this to answer device requests in memory.
    private let clientConfiguration: URLSessionConfiguration

    init(deviceDefaults: UserDefaults, credentials: any DeviceCredentialStoring,
         clientConfiguration: URLSessionConfiguration = .default) {
        self.deviceDefaults = deviceDefaults
        self.credentials = credentials
        self.clientConfiguration = clientConfiguration
        super.init()
        loadPersistedDevices()
        if let address = deviceDefaults.string(forKey: Self.automaticConnectionKey), !address.isEmpty {
            automaticConnectionAddress = address
        }
        applySingleDeviceDefaultIfNeeded()
    }

    override convenience init() {
        self.init(deviceDefaults: .standard, credentials: DeviceCredentialStore())
        setupNetworkMonitoring()
        migratePlaintextTokens()
        Task {
            savedPasswordDeviceKeys = await credentials.accounts(of: .password)
        }
    }
    
    private func setupNetworkMonitoring() {
        networkMonitor = NWPathMonitor()
        networkMonitor?.pathUpdateHandler = { [weak self] path in
            Task { @MainActor in
                if path.status == .satisfied, self?.autoScanEnabled == true {
                    self?.scanForDevices()
                }
            }
        }
        
        let queue = DispatchQueue(label: "com.overlook.network")
        networkMonitor?.start(queue: queue)
    }
    
    func scanForDevices() {
        guard !isScanning else { return }
        
        isScanning = true
        scanProgress = 0.0
        let pinnedDevices = availableDevices.filter { $0.id.hasPrefix("manual-") || $0.id.hasPrefix("saved-") }
        availableDevices = pinnedDevices
        
        // Start multiple discovery methods
        Task {
            await withTaskGroup(of: [KVMDevice].self) { group in
                // GL.iNet Comet discovery
                group.addTask {
                    await self.discoverGLiNetDevices()
                }
                
                // Generic KVM discovery
                group.addTask {
                    await self.discoverGenericKVMDevices()
                }
                
                // Network scan for known ports
                group.addTask {
                    await self.scanKnownPorts()
                }

                // Quick probe for common/default KVM addresses
                group.addTask {
                    await self.probeCommonTargets()
                }
                
                // Tailscale network discovery
                group.addTask {
                    await self.discoverTailscaleDevices()
                }
                
                // Collect results
                var allDevices: [KVMDevice] = []
                for await devices in group {
                    allDevices.append(contentsOf: devices)

                    let uniqueDevices = self.removeDuplicates(from: allDevices)
                    await MainActor.run {
                        let pinnedDevices = self.availableDevices.filter { $0.id.hasPrefix("manual-") || $0.id.hasPrefix("saved-") }
                        let combined = self.removeDuplicates(from: pinnedDevices + uniqueDevices)
                        self.availableDevices = combined.sorted { $0.displayName < $1.displayName }
                    }
                }

                await MainActor.run {
                    self.isScanning = false
                    self.scanProgress = 1.0
                    self.scanTimer?.invalidate()
                    self.scanTimer = nil
                }
            }
        }
        
        // Update progress
        scanTimer = Timer.scheduledTimer(withTimeInterval: 0.1, repeats: true) { _ in
            Task { @MainActor in
                if self.scanProgress < 0.9 {
                    self.scanProgress += 0.05
                }
            }
        }
    }
    
    private func discoverGLiNetDevices() async -> [KVMDevice] {
        actor DeviceCollector {
            private var devices: [KVMDevice] = []
            func add(_ device: KVMDevice) {
                devices.append(device)
            }
            func all() -> [KVMDevice] {
                devices
            }
        }

        let collector = DeviceCollector()
        
        // GL.iNet Comet uses mDNS/Bonjour discovery
        let browser = NWBrowser(for: .bonjourWithTXTRecord(type: "_comet._tcp", domain: nil), using: .tcp)
        
        return await withCheckedContinuation { continuation in
            browser.browseResultsChangedHandler = { results, changes in
                for result in results {
                    let device = Self.createGLiNetDevice(from: result.endpoint)
                    Task {
                        await collector.add(device)
                    }
                }
            }
            
            browser.start(queue: DispatchQueue(label: "com.overlook.glinet"))
            
            // Stop after 5 seconds
            DispatchQueue.main.asyncAfter(deadline: .now() + 5) {
                Task {
                    let devices = await collector.all()
                    browser.cancel()
                    continuation.resume(returning: devices)
                }
            }
        }
    }
    
    nonisolated private static func createGLiNetDevice(from endpoint: NWEndpoint) -> KVMDevice {
        var name = "GL.iNet Comet"
        var host = ""
        let port = 443
        
        if case .service(let serviceName, let type, let domain, _) = endpoint {
            name = serviceName
            host = "\(serviceName).\(type).\(domain)"
        }
        
        return KVMDevice(
            id: "glinet-\(UUID().uuidString)",
            name: name,
            host: host,
            port: port,
            type: .glinetComet,
            authToken: "",
            capabilities: [.videoStreaming, .keyboardInput, .mouseInput, .virtualMedia, .powerManagement]
        )
    }
    
    private func discoverGenericKVMDevices() async -> [KVMDevice] {
        actor DeviceCollector {
            private var devices: [KVMDevice] = []
            func add(_ device: KVMDevice) {
                devices.append(device)
            }
            func all() -> [KVMDevice] {
                devices
            }
        }

        let collector = DeviceCollector()
        
        // Generic KVM discovery via mDNS
        let browser = NWBrowser(for: .bonjourWithTXTRecord(type: "_kvm._tcp", domain: nil), using: .tcp)
        
        return await withCheckedContinuation { continuation in
            browser.browseResultsChangedHandler = { results, changes in
                for result in results {
                    let device = Self.createGenericKVMDevice(from: result.endpoint)
                    Task {
                        await collector.add(device)
                    }
                }
            }
            
            browser.start(queue: DispatchQueue(label: "com.overlook.generic"))
            
            DispatchQueue.main.asyncAfter(deadline: .now() + 5) {
                Task {
                    let devices = await collector.all()
                    browser.cancel()
                    continuation.resume(returning: devices)
                }
            }
        }
    }
    
    nonisolated private static func createGenericKVMDevice(from endpoint: NWEndpoint) -> KVMDevice {
        var name = "Generic KVM"
        var host = ""
        let port = 8080
        
        if case .service(let serviceName, let type, let domain, _) = endpoint {
            name = serviceName
            host = "\(serviceName).\(type).\(domain)"
        }
        
        return KVMDevice(
            id: "generic-\(UUID().uuidString)",
            name: name,
            host: host,
            port: port,
            type: .generic,
            authToken: "",
            capabilities: [.videoStreaming, .keyboardInput, .mouseInput]
        )
    }
    
    private func scanKnownPorts() async -> [KVMDevice] {
        var devices: [KVMDevice] = []
        
        // Common KVM ports to scan
        let knownPorts = [443, 8443, 80, 8080]
        let localNetwork = getLocalNetworkRange()

        let maxConcurrent = 64
        var targets: [(host: String, port: Int)] = []
        targets.reserveCapacity(localNetwork.count * knownPorts.count)
        for host in localNetwork {
            for port in knownPorts {
                targets.append((host: host, port: port))
            }
        }
        
        await withTaskGroup(of: KVMDevice?.self) { group in
            var nextIndex = 0
            var inFlight = 0

            while nextIndex < targets.count || inFlight > 0 {
                while inFlight < maxConcurrent && nextIndex < targets.count {
                    let target = targets[nextIndex]
                    nextIndex += 1
                    inFlight += 1
                    group.addTask {
                        await self.checkKVMService(host: target.host, port: target.port)
                    }
                }

                if let device = await group.next() {
                    inFlight -= 1
                    if let device {
                        devices.append(device)
                    }
                }
            }
        }
        
        return devices
    }
    
    private func getLocalNetworkRange() -> [String] {
        var prefixes: Set<String> = []
        var hosts: [String] = []

        var ifaddr: UnsafeMutablePointer<ifaddrs>?
        if getifaddrs(&ifaddr) == 0, let first = ifaddr {
            defer { freeifaddrs(ifaddr) }

            var ptr: UnsafeMutablePointer<ifaddrs>? = first
            while let p = ptr {
                defer { ptr = p.pointee.ifa_next }
                guard let addr = p.pointee.ifa_addr else { continue }
                if addr.pointee.sa_family != UInt8(AF_INET) { continue }

                let flags = Int32(p.pointee.ifa_flags)
                if (flags & IFF_LOOPBACK) != 0 { continue }

                var hostname = [CChar](repeating: 0, count: Int(NI_MAXHOST))
                let result = getnameinfo(
                    addr,
                    socklen_t(addr.pointee.sa_len),
                    &hostname,
                    socklen_t(hostname.count),
                    nil,
                    0,
                    NI_NUMERICHOST
                )
                if result != 0 { continue }
                let ip = String(cString: hostname)

                let parts = ip.split(separator: ".")
                guard parts.count == 4 else { continue }

                // Only scan typical private IPv4 ranges.
                let p0 = Int(parts[0]) ?? 0
                let p1 = Int(parts[1]) ?? 0
                let isPrivate = (p0 == 10) || (p0 == 192 && p1 == 168) || (p0 == 172 && (16...31).contains(p1))
                guard isPrivate else { continue }

                // Pragmatic /24 scan based on the interface IP.
                prefixes.insert("\(parts[0]).\(parts[1]).\(parts[2])")
            }
        }

        if prefixes.isEmpty {
            prefixes = [
                "192.168.1",
                "192.168.0",
                "10.0.0",
            ]
        }

        prefixes.insert("192.168.200")

        for prefix in prefixes {
            for i in 1...254 {
                hosts.append("\(prefix).\(i)")
            }
        }

        return hosts
    }

    private func probeCommonTargets() async -> [KVMDevice] {
        var devices: [KVMDevice] = []
        for target in commonProbeTargets {
            if let device = await checkKVMService(host: target.host, port: target.port) {
                devices.append(device)
                continue
            }

            // If the port is open but the HTTP probe didn't identify the service,
            // still surface it for the common/default targets (helps with devices
            // that redirect/behave oddly on probe endpoints).
            if await probeTCPPortOpen(host: target.host, port: target.port) {
                devices.append(
                    KVMDevice(
                        id: "scanned-\(target.host)-\(target.port)",
                        name: "KVM @ \(target.host):\(target.port)",
                        host: target.host,
                        port: target.port,
                        type: .glinetComet,
                        authToken: "",
                        capabilities: [.videoStreaming, .keyboardInput, .mouseInput, .virtualMedia, .powerManagement]
                    )
                )
            }
        }
        return devices
    }

    private func probeTCPPortOpen(host: String, port: Int) async -> Bool {
        guard let endpointPort = NWEndpoint.Port(rawValue: UInt16(port)) else {
            return false
        }

        final class Flag {
            var value: Bool = false
        }

        let queue = DispatchQueue(label: "com.overlook.probe.port")
        let connection = NWConnection(host: NWEndpoint.Host(host), port: endpointPort, using: .tcp)

        return await withCheckedContinuation { continuation in
            let finished = Flag()

            let timeoutWorkItem = DispatchWorkItem {
                if finished.value { return }
                finished.value = true
                connection.stateUpdateHandler = nil
                connection.cancel()
                continuation.resume(returning: false)
            }

            queue.asyncAfter(deadline: .now() + 0.7, execute: timeoutWorkItem)

            connection.stateUpdateHandler = { state in
                switch state {
                case .ready:
                    if finished.value { return }
                    finished.value = true
                    timeoutWorkItem.cancel()
                    connection.stateUpdateHandler = nil
                    connection.cancel()
                    continuation.resume(returning: true)
                case .failed, .cancelled:
                    if finished.value { return }
                    finished.value = true
                    timeoutWorkItem.cancel()
                    connection.stateUpdateHandler = nil
                    connection.cancel()
                    continuation.resume(returning: false)
                default:
                    break
                }
            }

            connection.start(queue: queue)
        }
    }
    
    private func checkKVMService(host: String, port: Int) async -> KVMDevice? {
        if await probeGLKVM(host: host, port: port) {
            return KVMDevice(
                id: "scanned-\(host)-\(port)",
                name: "GLKVM @ \(host):\(port)",
                host: host,
                port: port,
                type: .glinetComet,
                authToken: "",
                capabilities: [.videoStreaming, .keyboardInput, .mouseInput, .virtualMedia, .powerManagement]
            )
        }

        if await probeWebUIKeywords(host: host, port: port) {
            return KVMDevice(
                id: "scanned-\(host)-\(port)",
                name: "KVM @ \(host):\(port)",
                host: host,
                port: port,
                type: .generic,
                authToken: "",
                capabilities: [.videoStreaming, .keyboardInput, .mouseInput]
            )
        }

        return nil
    }

    private func probeGLKVM(host: String, port: Int) async -> Bool {
        let preferredSchemes: [String] = (port == 443 || port == 8443) ? ["https", "http"] : ["http", "https"]

        let paths = [
            "api/auth/check",
            "api/init/is_inited",
        ]

        for scheme in preferredSchemes {
            for path in paths {
                guard let url = URL(string: "\(scheme)://\(host):\(port)/\(path)") else { continue }
                var request = URLRequest(url: url)
                request.httpMethod = "GET"
                request.timeoutInterval = 3

                do {
                    let (_, response) = try await probeSession.data(for: request)
                    guard let http = response as? HTTPURLResponse else { continue }

                    switch http.statusCode {
                    case 200, 401, 403, 301, 302, 307, 308:
                        return true
                    default:
                        continue
                    }
                } catch {
                    continue
                }
            }
        }

        return false
    }

    private func probeWebUIKeywords(host: String, port: Int) async -> Bool {
        let preferredSchemes: [String] = (port == 443 || port == 8443) ? ["https", "http"] : ["http", "https"]

        for scheme in preferredSchemes {
            guard let url = URL(string: "\(scheme)://\(host):\(port)/") else { continue }
            var request = URLRequest(url: url)
            request.httpMethod = "GET"
            request.timeoutInterval = 2

            do {
                let (data, response) = try await probeSession.data(for: request)
                guard let http = response as? HTTPURLResponse else { continue }
                guard (200...399).contains(http.statusCode) else { continue }
                let text = String(decoding: data.prefix(4096), as: UTF8.self).lowercased()

                if text.contains("kvmd") || text.contains("glkvm") || text.contains("comet") || text.contains("kvm") {
                    return true
                }
            } catch {
                continue
            }
        }

        return false
    }
    
    private func discoverTailscaleDevices() async -> [KVMDevice] {
        var devices: [KVMDevice] = []
        
        // Check if Tailscale is available and discover devices on Tailscale network
        let tailscaleHosts = await getTailscaleHosts()
        
        for host in tailscaleHosts {
            if let device = await checkTailscaleKVM(host: host) {
                devices.append(device)
            }
        }
        
        return devices
    }
    
    private func getTailscaleHosts() async -> [String] {
        // Get Tailscale network hosts
        // This would typically involve calling tailscale API or parsing status output
        return []
    }
    
    private func checkTailscaleKVM(host: String) async -> KVMDevice? {
        // Check common KVM ports on Tailscale hosts
        let ports = [8443, 8080, 443]
        
        for port in ports {
            if let device = await checkKVMService(host: host, port: port) {
                var tailscaleDevice = device
                tailscaleDevice.type = .tailscale
                tailscaleDevice.name = "\(device.name) (Tailscale)"
                return tailscaleDevice
            }
        }
        
        return nil
    }
    
    private func removeDuplicates(from devices: [KVMDevice]) -> [KVMDevice] {
        var uniqueDevices: [KVMDevice] = []
        var seenHosts: Set<String> = []
        
        for device in devices {
            let hostKey = device.connectionString.lowercased()
            if !seenHosts.contains(hostKey) {
                seenHosts.insert(hostKey)
                uniqueDevices.append(device)
            }
        }
        
        return uniqueDevices
    }
    
    @discardableResult
    func addManualDevice(host: String, port: Int, type: KVMDeviceType, authToken: String = "", customName: String? = nil) -> KVMDevice {
        let name = KVMDevice.normalizedName(customName)
        if authToken.isEmpty, let saved = availableDevices.first(where: { $0.id.hasPrefix("saved-") && $0.matches(host: host, port: port) }) {
            return name.map { renameDevice(saved, to: $0) } ?? saved
        }
        let device = KVMDevice(
            id: "manual-\(UUID().uuidString)",
            name: "Manual KVM @ \(host):\(port)",
            host: host,
            port: port,
            type: type,
            authToken: authToken,
            capabilities: [.videoStreaming, .keyboardInput, .mouseInput],
            customName: name
        )
        
        availableDevices.append(device)
        return device
    }
    
    @discardableResult
    func saveManualDevice(host: String, port: Int, customName: String? = nil) -> KVMDevice {
        let matches = availableDevices.filter { $0.matches(host: host, port: port) }
        let device = matches.first(where: { $0.id.hasPrefix("saved-") }) ?? matches.first
            ?? addManualDevice(host: host, port: port, type: .glinetComet)
        if let name = KVMDevice.normalizedName(customName) { return renameDevice(device, to: name) }
        return device.id.hasPrefix("saved-") ? device : persistDevice(device)
    }

    @discardableResult
    func renameDevice(_ device: KVMDevice, to name: String) -> KVMDevice {
        let matches = availableDevices.filter { $0.matches(host: device.host, port: device.port) }
        let latest = matches.first(where: { $0.id.hasPrefix("saved-") }) ?? matches.first ?? device
        if latest.id.hasPrefix("saved-"), latest.customName == KVMDevice.normalizedName(name) { return latest }
        let saved = persistDevice(latest, renameTo: name)
        if connectedDevice?.matches(host: saved.host, port: saved.port) == true {
            connectedDevice?.customName = saved.customName
        }
        return saved
    }

    func automaticallyConnects(to device: KVMDevice) -> Bool {
        automaticConnectionAddress == device.connectionString.lowercased()
    }

    func setAutomaticConnection(to device: KVMDevice?) {
        guard let device else {
            rememberAutomaticConnection(nil)
            return
        }
        guard let current = availableDevices.first(where: { $0.matches(host: device.host, port: device.port) }) else { return }
        let saved = current.id.hasPrefix("saved-") ? current : persistDevice(current)
        rememberAutomaticConnection(saved)
    }

    private func rememberAutomaticConnection(_ device: KVMDevice?) {
        let address = device?.connectionString.lowercased()
        // An empty value is an explicit opt-out. A missing value belongs to a new or older installation.
        deviceDefaults.set(address ?? "", forKey: Self.automaticConnectionKey)
        automaticConnectionAddress = address
    }

    private func applySingleDeviceDefaultIfNeeded() {
        guard deviceDefaults.object(forKey: Self.automaticConnectionKey) == nil else { return }
        let saved = availableDevices.filter { $0.id.hasPrefix("saved-") }
        guard !saved.isEmpty else { return }
        rememberAutomaticConnection(saved.count == 1 ? saved[0] : nil)
    }

    func takeStartupDevice() -> KVMDevice? {
        guard !didCheckStartupConnection else { return nil }
        didCheckStartupConnection = true
        guard connectedDevice == nil else { return nil }
        return availableDevices.first { $0.id.hasPrefix("saved-") && automaticallyConnects(to: $0) }
    }

    /// Startup, window and menu-bar connections all acquire the same slot. A late
    /// completion must never clear the slot belonging to a newer connection.
    func beginConnectionAttempt() -> UUID? {
        guard !isStartingConnection else { return nil }
        didCheckStartupConnection = true
        let attempt = UUID()
        connectionAttempt = attempt
        return attempt
    }

    func isCurrentAttempt(_ attempt: UUID) -> Bool {
        !Task.isCancelled && connectionAttempt == attempt
    }

    private func checkAttempt(_ attempt: UUID) throws {
        guard isCurrentAttempt(attempt) else { throw CancellationError() }
    }

    func endConnectionAttempt(_ attempt: UUID) {
        if connectionAttempt == attempt { connectionAttempt = nil }
    }

    /// The API session is already visible while the HID request is outstanding.
    /// Disconnect or a replacement client must prevent both video and audio startup.
    func finishConnection(to device: KVMDevice, attempt: UUID,
                          prepareInput: (GLKVMClient) -> Void,
                          startStream: @MainActor () async throws -> Void) async throws {
        guard isCurrentAttempt(attempt), connectedDevice?.id == device.id, let client = glkvmClient else { return }
        prepareInput(client)
        try? await client.setHidConnected(true)
        guard isCurrentAttempt(attempt), connectedDevice?.id == device.id, glkvmClient === client else { return }
        try await startStream()
    }

    func removeDevice(_ device: KVMDevice) {
        availableDevices.removeAll { $0.id == device.id }
        
        if connectedDevice?.id == device.id {
            disconnectFromDevice()
        }
    }

    @discardableResult
    func forgetDevice(_ device: KVMDevice) -> Task<Void, Never> {
        let host = device.host
        let port = device.port

        var current = readPersistedDevices()
        current.removeAll { $0.host == host && $0.port == port }
        if automaticallyConnects(to: device) { rememberAutomaticConnection(nil) }
        writePersistedDevices(current)
        deviceDefaults.removeObject(forKey: device.audioPreferenceKey)
        deviceDefaults.removeObject(forKey: RemoteKeyboardShortcuts.connectionKey(device.connectionString))

        let key = credentialKey(host: host, port: port)
        let deletion = Task { [credentials] in
            await credentials.delete(.authToken, account: key)
            await credentials.delete(.password, account: key)
        }
        savedPasswordDeviceKeys.remove(key)
        DeviceCertificatePins.removePin(host: host, port: port, from: deviceDefaults)

        availableDevices.removeAll { $0.host == host && $0.port == port }
        if connectedDevice?.host == host, connectedDevice?.port == port {
            disconnectFromDevice()
        }
        return deletion
    }
    
    func hasSavedPassword(for device: KVMDevice) -> Bool {
        savedPasswordDeviceKeys.contains(credentialKey(host: device.host, port: device.port))
    }

    /// The saved password, read off the main thread. Used only to prefill the password
    /// prompt; Overlook never signs in with it without the user confirming.
    func savedPassword(for device: KVMDevice) async -> String? {
        guard hasSavedPassword(for: device) else { return nil }
        let key = credentialKey(host: device.host, port: device.port)
        return await credentials.read(.password, account: key)
    }

    func forgetSavedPassword(for device: KVMDevice) {
        let key = credentialKey(host: device.host, port: device.port)
        savedPasswordDeviceKeys.remove(key)
        Task { [credentials] in
            await credentials.delete(.password, account: key)
        }
    }

    /// `rememberPassword` applies only after a successful login with `password`:
    /// `true` saves it in the Keychain, `false` removes a saved one, `nil` changes nothing.
    /// `twoFactorCode` is not sent if the device has 2FA off, and is never saved.
    @discardableResult
    func connectToDevice(_ device: KVMDevice, attempt: UUID, authToken: String? = nil, password: String? = nil,
                         twoFactorCode: String? = nil, rememberPassword: Bool? = nil,
                         user: String = "admin") async throws -> KVMDevice {
        try checkAttempt(attempt)
        let isValid = try await validateDeviceConnection(device)
        try checkAttempt(attempt)
        guard isValid else {
            throw KVMError.connectionFailed
        }
        
        // Update device auth token if provided
        var finalDevice: KVMDevice
        if let token = authToken {
            var updatedDevice = device
            updatedDevice.authToken = token

            // Update in available devices
            if let index = availableDevices.firstIndex(where: { $0.id == device.id }) {
                availableDevices[index].authToken = token
            }

            finalDevice = updatedDevice
        } else {
            finalDevice = device
            if finalDevice.authToken.isEmpty {
                let key = credentialKey(host: device.host, port: device.port)
                if let storedToken = await credentials.read(.authToken, account: key) {
                    finalDevice.authToken = storedToken
                }
            }
        }

        try checkAttempt(attempt)
        guard let client = try? GLKVMClient(device: finalDevice, allowInsecureTLS: true, configuration: clientConfiguration) else {
            throw KVMError.connectionFailed
        }

        do {
            try await client.authCheck()
        } catch let mismatch as DeviceCertificateMismatch {
            // Stopped during the TLS handshake: no token was sent, and no password must be.
            throw mismatch
        } catch {
            try checkAttempt(attempt)
            // nil if the device did not give a usable answer.
            let needsTwoFactorCode = try await client.isTwoFactorEnabled()
            try checkAttempt(attempt)
            if let password, !password.isEmpty {
                let code = needsTwoFactorCode == false ? "" : (twoFactorCode ?? "").filter { !$0.isWhitespace }
                if needsTwoFactorCode == true, code.isEmpty {
                    // The login would fail without the code, so the password is not sent.
                    throw KVMError.twoFactorCodeRequired
                }
                let token: String
                do {
                    token = try await client.authLogin(user: user, password: password, twoFactorCode: code)
                } catch GLKVMClient.ClientError.httpError(let statusCode, _) where statusCode < 500 {
                    try checkAttempt(attempt)
                    if needsTwoFactorCode != false {
                        // The device does not say which of the two was wrong, so a saved
                        // password is kept: a mistyped or expired code is more likely.
                        throw KVMError.twoFactorLoginRejected
                    }
                    await forgetSavedPassword(ifEqualTo: password, for: finalDevice)
                    throw KVMError.passwordRejected
                }
                try checkAttempt(attempt)
                client.authToken = token
                if let rememberPassword {
                    await updateSavedPassword(password, remember: rememberPassword, for: finalDevice)
                    try checkAttempt(attempt)
                }

                var updated = finalDevice
                updated.authToken = token
                if let index = availableDevices.firstIndex(where: { $0.id == updated.id }) {
                    availableDevices[index].authToken = token
                }
                finalDevice = updated
            } else {
                throw needsTwoFactorCode == true ? KVMError.twoFactorCodeRequired : KVMError.authenticationFailed
            }
        }

        try checkAttempt(attempt)
        // Trust on first use: pin the certificate of the first successful connection.
        if DeviceCertificatePins.pin(host: finalDevice.host, port: finalDevice.port) == nil,
           let fingerprint = client.serverCertificateFingerprint {
            DeviceCertificatePins.setPin(fingerprint, host: finalDevice.host, port: finalDevice.port)
        }

        let tokenInKeychain = await storeToken(of: finalDevice)
        try checkAttempt(attempt)
        let persisted = persistDevice(finalDevice, pendingToken: tokenInKeychain ? "" : finalDevice.authToken)
        connectedDevice = persisted
        glkvmClient = client
        return persisted
    }

    /// A saved password the device rejected is known to be wrong; remove it so it is not offered again.
    private func forgetSavedPassword(ifEqualTo password: String, for device: KVMDevice) async {
        guard let saved = await savedPassword(for: device), saved == password else { return }
        forgetSavedPassword(for: device)
    }

    private func updateSavedPassword(_ password: String, remember: Bool, for device: KVMDevice) async {
        let key = credentialKey(host: device.host, port: device.port)
        if remember {
            if await credentials.save(password, as: .password, account: key) {
                savedPasswordDeviceKeys.insert(key)
            }
        } else if savedPasswordDeviceKeys.contains(key) {
            savedPasswordDeviceKeys.remove(key)
            await credentials.delete(.password, account: key)
        }
    }

    /// Replaces the pin with the certificate the device presented in `mismatch`. Only that exact
    /// certificate is trusted; if the device presents yet another one, the warning appears again.
    func trustNewCertificate(_ mismatch: DeviceCertificateMismatch) {
        DeviceCertificatePins.setPin(mismatch.presentedFingerprint, host: mismatch.host, port: mismatch.port)
    }

    /// Saves the device's token in the Keychain off the main thread, so a Keychain
    /// permission prompt never blocks the UI. Returns false if the write failed.
    private func storeToken(of device: KVMDevice) async -> Bool {
        let token = device.authToken
        guard !token.isEmpty else { return true }
        let key = credentialKey(host: device.host, port: device.port)
        return await credentials.save(token, as: .authToken, account: key)
    }

    private func persistDevice(_ device: KVMDevice, pendingToken: String? = nil, renameTo newName: String? = nil) -> KVMDevice {
        var current = readPersistedDevices()
        let recordIndex = current.firstIndex { $0.host == device.host && $0.port == device.port }
        let existingRecord = recordIndex.map { current[$0] }
        // A reconnect may finish with an older snapshot after a rename or a reset to the automatic name.
        let customName: String?
        if let newName {
            customName = KVMDevice.normalizedName(newName)
        } else if let existingRecord {
            customName = existingRecord.customName
        } else {
            customName = device.customName
        }
        let record = PersistedDevice(
            host: device.host,
            port: device.port,
            name: device.name,
            type: device.type,
            // If the Keychain write failed, keep the token here so it is not lost;
            // the migration at the next launch moves it.
            authToken: pendingToken ?? existingRecord?.authToken ?? "",
            capabilities: device.capabilities,
            pasteKeymap: device.pasteKeymap ?? existingRecord?.pasteKeymap,
            customName: customName
        )

        if let index = recordIndex {
            current[index] = record
        } else {
            current.append(record)
        }
        writePersistedDevices(current)

        var saved = device
        saved.id = savedDeviceId(host: device.host, port: device.port)
        saved.pasteKeymap = record.pasteKeymap
        saved.customName = record.customName

        let others = availableDevices.filter { !$0.matches(host: saved.host, port: saved.port) }
        availableDevices = removeDuplicates(from: others + [saved]).sorted { $0.displayName < $1.displayName }
        applySingleDeviceDefaultIfNeeded()
        return saved
    }

    private func loadPersistedDevices() {
        let records = readPersistedDevices()
        guard !records.isEmpty else { return }

        let devices: [KVMDevice] = records.map { record in
            KVMDevice(
                id: savedDeviceId(host: record.host, port: record.port),
                name: record.name,
                host: record.host,
                port: record.port,
                type: record.type,
                authToken: record.authToken,
                capabilities: record.capabilities,
                pasteKeymap: record.pasteKeymap,
                customName: record.customName
            )
        }
        availableDevices = removeDuplicates(from: devices).sorted { $0.displayName < $1.displayName }
    }

    /// Earlier versions stored tokens in plain text in UserDefaults. Moves them to the Keychain
    /// off the main thread, then blanks each one whose Keychain write succeeded. A failed write
    /// leaves the token in place (and in memory) to be retried at the next launch.
    private func migratePlaintextTokens() {
        let pending = readPersistedDevices()
            .filter { !$0.authToken.isEmpty }
            .map { (key: credentialKey(host: $0.host, port: $0.port), token: $0.authToken) }
        guard !pending.isEmpty else { return }

        Task {
            var migrated: [(key: String, token: String)] = []
            for item in pending {
                if await credentials.save(item.token, as: .authToken, account: item.key) {
                    migrated.append(item)
                }
            }
            guard !migrated.isEmpty else { return }

            var current = readPersistedDevices()
            var changed = false
            for index in current.indices {
                let key = credentialKey(host: current[index].host, port: current[index].port)
                // Skip records whose token changed since the migration started.
                guard migrated.contains(where: { $0.key == key && $0.token == current[index].authToken }) else { continue }
                current[index].authToken = ""
                changed = true
            }
            if changed {
                writePersistedDevices(current)
            }
        }
    }

    /// Sets the keyboard layout used to type pasted text on the remote computer.
    /// `nil` means Automatic: the keymap configured on the device itself.
    func setPasteKeymap(_ keymap: String?, for device: KVMDevice) {
        let host = device.host
        let port = device.port

        var current = readPersistedDevices()
        if let index = current.firstIndex(where: { $0.host == host && $0.port == port }) {
            current[index].pasteKeymap = keymap
            writePersistedDevices(current)
        }

        for index in availableDevices.indices where availableDevices[index].host == host && availableDevices[index].port == port {
            availableDevices[index].pasteKeymap = keymap
        }
        if connectedDevice?.host == host, connectedDevice?.port == port {
            connectedDevice?.pasteKeymap = keymap
        }
    }

    private func credentialKey(host: String, port: Int) -> String {
        "\(host):\(port)"
    }

    private func savedDeviceId(host: String, port: Int) -> String {
        let safeHost = host.replacingOccurrences(of: ":", with: "_")
        return "saved-\(safeHost)-\(port)"
    }

    private func readPersistedDevices() -> [PersistedDevice] {
        guard let data = deviceDefaults.data(forKey: Self.savedDevicesKey) else { return [] }
        return (try? JSONDecoder().decode([PersistedDevice].self, from: data)) ?? []
    }

    private func writePersistedDevices(_ devices: [PersistedDevice]) {
        guard let data = try? JSONEncoder().encode(devices) else { return }
        deviceDefaults.set(data, forKey: Self.savedDevicesKey)
    }
    
    private func validateDeviceConnection(_ device: KVMDevice) async throws -> Bool {
        guard let port = NWEndpoint.Port(rawValue: UInt16(device.port)) else {
            return false
        }

        final class Flag {
            var value: Bool = false
        }

        let queue = DispatchQueue(label: "com.overlook.validate")
        let connection = NWConnection(host: NWEndpoint.Host(device.host), port: port, using: .tcp)

        return await withCheckedContinuation { continuation in
            let finished = Flag()

            let timeoutWorkItem = DispatchWorkItem {
                if finished.value { return }
                finished.value = true
                connection.stateUpdateHandler = nil
                connection.cancel()
                continuation.resume(returning: false)
            }

            queue.asyncAfter(deadline: .now() + 5, execute: timeoutWorkItem)

            connection.stateUpdateHandler = { (state: NWConnection.State) in
                switch state {
                case .ready:
                    if finished.value { return }
                    finished.value = true
                    timeoutWorkItem.cancel()
                    connection.stateUpdateHandler = nil
                    connection.cancel()
                    continuation.resume(returning: true)
                case .failed, .cancelled:
                    if finished.value { return }
                    finished.value = true
                    timeoutWorkItem.cancel()
                    connection.stateUpdateHandler = nil
                    connection.cancel()
                    continuation.resume(returning: false)
                default:
                    break
                }
            }

            connection.start(queue: queue)
        }
    }
    
    func disconnectFromDevice() {
        connectionAttempt = nil
        didCheckStartupConnection = true
        connectedDevice = nil
        glkvmClient = nil
    }
    
    deinit {
        networkMonitor?.cancel()
        scanTimer?.invalidate()
        deviceDiscoverySessions.forEach { $0.cancel() }
    }
}

// MARK: - KVM Device Model
struct KVMDevice: Identifiable, Codable {
    var id: String
    var name: String
    let host: String
    let port: Int
    var type: KVMDeviceType
    var authToken: String
    let capabilities: Set<KVMCapability>
    /// Keyboard layout (kvmd keymap name) used to type pasted text; `nil` uses the device's keymap.
    var pasteKeymap: String? = nil
    var customName: String? = nil
    var displayName: String { customName ?? name }

    static func normalizedName(_ text: String?) -> String? {
        guard let text else { return nil }
        let name = text.components(separatedBy: .newlines).joined(separator: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return name.isEmpty ? nil : name
    }

    func matches(host: String, port: Int) -> Bool {
        self.port == port && self.host.caseInsensitiveCompare(host) == .orderedSame
    }

    /// Resolve against the live list so the picker and its actions always use the
    /// same device. Discovery and saving can give the same endpoint a new ID.
    static func selection(in devices: [KVMDevice], preferring choice: KVMDevice?) -> KVMDevice? {
        guard let choice else { return devices.first }
        return devices.first { $0.id == choice.id }
            ?? devices.first { $0.matches(host: choice.host, port: choice.port) }
            ?? devices.first
    }
    
    var connectionString: String {
        return "\(host):\(port)"
    }

    var audioPreferenceKey: String { "overlook.audio.connection.v1.\(connectionString.lowercased())" }

    var httpScheme: String {
        GLKVMClient.defaultHTTPScheme(for: port)
    }

    var webSocketScheme: String {
        GLKVMClient.defaultWebSocketScheme(for: port)
    }

    var originURL: String {
        return "\(httpScheme)://\(host):\(port)"
    }
    
    var webRTCURL: String {
        return "\(webSocketScheme)://\(host):\(port)/janus/ws"
    }
}

extension KVMDevice: Hashable {
    static func == (lhs: KVMDevice, rhs: KVMDevice) -> Bool {
        lhs.id == rhs.id
    }

    func hash(into hasher: inout Hasher) {
        hasher.combine(id)
    }
}

struct ConnectionAudioPreferences: Codable, Equatable {
    var playback = false
    var microphone = false
    var volume = 1.0

    static func load(for device: KVMDevice, from defaults: UserDefaults) -> Self {
        guard let data = defaults.data(forKey: device.audioPreferenceKey),
              var preferences = try? JSONDecoder().decode(Self.self, from: data) else { return Self() }
        preferences.volume = min(1, max(0, preferences.volume))
        return preferences
    }

    func save(for device: KVMDevice, in defaults: UserDefaults) {
        guard let data = try? JSONEncoder().encode(self) else { return }
        defaults.set(data, forKey: device.audioPreferenceKey)
    }
}

/// Before a KVM is selected, remember only the controls the user actually changed.
/// Both the settings UI and a connection started without a window use this same value.
struct ConnectionAudioSettings {
    private let defaults: UserDefaults
    private var playback: Bool?
    private var microphone: Bool?
    private var volume: Double?

    init(defaults: UserDefaults) {
        self.defaults = defaults
    }

    var hasPendingChanges: Bool { playback != nil || microphone != nil || volume != nil }

    func preferences(for device: KVMDevice?) -> ConnectionAudioPreferences {
        var value = device.map { ConnectionAudioPreferences.load(for: $0, from: defaults) } ?? .init()
        if let playback { value.playback = playback }
        if let microphone { value.microphone = microphone }
        if let volume { value.volume = volume }
        return value
    }

    mutating func update(for device: KVMDevice?, playback: Bool? = nil, microphone: Bool? = nil, volume: Double? = nil) {
        if let playback { self.playback = playback }
        if let microphone { self.microphone = microphone }
        if let volume, volume.isFinite { self.volume = min(1, max(0, volume)) }
        if let device { select(device) }
    }

    mutating func select(_ device: KVMDevice) {
        guard hasPendingChanges else { return }
        preferences(for: device).save(for: device, in: defaults)
        self = Self(defaults: defaults)
    }
}

enum KVMDeviceType: String, Codable, CaseIterable {
    case glinetComet = "glinet_comet"
    case generic = "generic"
    case tailscale = "tailscale"
    case custom = "custom"
    
    var displayName: String {
        switch self {
        case .glinetComet:
            return "GL.iNet Comet"
        case .generic:
            return "Generic KVM"
        case .tailscale:
            return "Tailscale KVM"
        case .custom:
            return "Custom KVM"
        }
    }
}

enum KVMCapability: String, Codable, CaseIterable {
    case videoStreaming = "video_streaming"
    case keyboardInput = "keyboard_input"
    case mouseInput = "mouse_input"
    case virtualMedia = "virtual_media"
    case powerManagement = "power_management"
    case ocrSupport = "ocr_support"
    
    var displayName: String {
        switch self {
        case .videoStreaming:
            return "Video Streaming"
        case .keyboardInput:
            return "Keyboard Input"
        case .mouseInput:
            return "Mouse Input"
        case .virtualMedia:
            return "Virtual Media"
        case .powerManagement:
            return "Power Management"
        case .ocrSupport:
            return "OCR Support"
        }
    }
}

enum KVMError: Error, LocalizedError {
    case deviceNotFound
    case connectionFailed
    case authenticationFailed
    case unsupportedCapability
    case networkUnavailable
    case passwordRejected
    /// The device has 2FA enabled and no code was given.
    case twoFactorCodeRequired
    /// The device refused the password or the code, and 2FA is on or could not be checked.
    case twoFactorLoginRejected
    
    var errorDescription: String? {
        switch self {
        case .deviceNotFound:
            return "KVM device not found"
        case .connectionFailed:
            return "Failed to connect to KVM device"
        case .authenticationFailed:
            return "Authentication failed"
        case .unsupportedCapability:
            return "Device does not support this capability"
        case .networkUnavailable:
            return "Network is not available"
        case .passwordRejected:
            return "The password was not accepted"
        case .twoFactorCodeRequired:
            return "A 2FA code is required"
        case .twoFactorLoginRejected:
            return "The password or 2FA code was not accepted"
        }
    }

    /// Errors the user resolves by entering a password.
    var promptsForPassword: Bool {
        self == .authenticationFailed || self == .passwordRejected || needsTwoFactorCode
    }

    /// The password prompt must also ask for a 2FA code.
    var needsTwoFactorCode: Bool {
        self == .twoFactorCodeRequired || self == .twoFactorLoginRejected
    }

    /// Prompt text that names where the password is sent, so the user can check the address.
    func passwordPromptMessage(for device: KVMDevice, prefilled: Bool) -> String {
        let target = device.displayName.contains(device.connectionString)
            ? device.connectionString
            : "\(device.displayName) (\(device.connectionString))"
        var message: String
        switch self {
        case .passwordRejected:
            message = "\(target) did not accept the password. Check it and try again."
        case .twoFactorLoginRejected:
            message = "\(target) did not accept the password or 2FA code. Check both and try again with a current code."
        case .twoFactorCodeRequired:
            message = prefilled
                ? "Enter the 2FA code to sign in to \(target) with the password saved in the Keychain."
                : "Enter the password and 2FA code for \(target)."
        default:
            message = prefilled
                ? "Sign in to \(target) with the password saved in the Keychain?"
                : "Enter the password for \(target)."
        }
        if device.httpScheme == "http" {
            message += " This connection is not encrypted."
        }
        return message
    }
}

// MARK: - Keychain

protocol DeviceCredentialStoring: Sendable {
    typealias Kind = DeviceCredentialStore.Kind
    func read(_ kind: Kind, account: String) async -> String?
    func save(_ value: String, as kind: Kind, account: String) async -> Bool
    func delete(_ kind: Kind, account: String) async
    func accounts(of kind: Kind) async -> Set<String>
}

/// Stores device credentials as generic-password items in the macOS Keychain:
/// service `<bundle ID>.auth-token` or `<bundle ID>.password`, account `host:port`.
/// Items are never synchronized through iCloud and are only readable after the first
/// unlock on this Mac. This actor keeps blocking Keychain calls off the main actor.
actor DeviceCredentialStore: DeviceCredentialStoring {
    enum Kind: String, Sendable {
        case authToken = "auth-token"
        case password

        var service: String {
            "\(Bundle.main.bundleIdentifier ?? "com.rcawston.Overlook").\(rawValue)"
        }
    }

    /// The data protection keychain needs a keychain access group (provisioning profile).
    /// Builds without one get errSecMissingEntitlement and use the login keychain instead.
    private let keychains = [true, false]

    private func baseQuery(_ kind: Kind, account: String?, dataProtection: Bool) -> [String: Any] {
        var query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: kind.service,
            kSecAttrSynchronizable as String: kCFBooleanFalse as Any,
        ]
        if let account {
            query[kSecAttrAccount as String] = account
        }
        if dataProtection {
            query[kSecUseDataProtectionKeychain as String] = true
        }
        return query
    }

    func read(_ kind: Kind, account: String) -> String? {
        for dataProtection in keychains {
            var query = baseQuery(kind, account: account, dataProtection: dataProtection)
            query[kSecReturnData as String] = true
            query[kSecMatchLimit as String] = kSecMatchLimitOne

            var result: CFTypeRef?
            let status = SecItemCopyMatching(query as CFDictionary, &result)
            if status == errSecSuccess, let data = result as? Data, let value = String(data: data, encoding: .utf8) {
                return value
            }
            if status != errSecItemNotFound, status != errSecMissingEntitlement {
                log("read", kind, status)
            }
        }
        return nil
    }

    func save(_ value: String, as kind: Kind, account: String) -> Bool {
        let attributes: [String: Any] = [
            kSecValueData as String: Data(value.utf8),
            kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly,
        ]

        for dataProtection in keychains {
            let status = SecItemUpdate(baseQuery(kind, account: account, dataProtection: dataProtection) as CFDictionary, attributes as CFDictionary)
            if status == errSecSuccess {
                return true
            }
            if status != errSecItemNotFound, status != errSecMissingEntitlement {
                log("update", kind, status)
            }
        }

        for dataProtection in keychains {
            var item = baseQuery(kind, account: account, dataProtection: dataProtection)
            item.merge(attributes) { _, new in new }
            item[kSecAttrLabel as String] = "Overlook \(kind == .password ? "password" : "session") for \(account)"

            let status = SecItemAdd(item as CFDictionary, nil)
            if status == errSecSuccess {
                return true
            }
            if status != errSecMissingEntitlement {
                log("add", kind, status)
                return false
            }
        }
        return false
    }

    func delete(_ kind: Kind, account: String) {
        for dataProtection in keychains {
            let status = SecItemDelete(baseQuery(kind, account: account, dataProtection: dataProtection) as CFDictionary)
            if status != errSecSuccess, status != errSecItemNotFound, status != errSecMissingEntitlement {
                log("delete", kind, status)
            }
        }
    }

    /// Accounts that have an item of this kind. Reads attributes only, never secrets.
    func accounts(of kind: Kind) -> Set<String> {
        var accounts: Set<String> = []
        for dataProtection in keychains {
            var query = baseQuery(kind, account: nil, dataProtection: dataProtection)
            query[kSecReturnAttributes as String] = true
            query[kSecMatchLimit as String] = kSecMatchLimitAll

            var result: CFTypeRef?
            let status = SecItemCopyMatching(query as CFDictionary, &result)
            if status == errSecSuccess, let items = result as? [[String: Any]] {
                for item in items {
                    if let account = item[kSecAttrAccount as String] as? String {
                        accounts.insert(account)
                    }
                }
            } else if status != errSecItemNotFound, status != errSecMissingEntitlement {
                log("list", kind, status)
            }
        }
        return accounts
    }

    private func log(_ operation: String, _ kind: Kind, _ status: OSStatus) {
        NSLog("[Overlook keychain] %@ %@ failed: %@", kind.rawValue, operation, "\(status)")
    }
}

// MARK: - Certificate pinning

/// SHA-256 fingerprints of device certificates, pinned on first use per `host:port`.
/// GLKVM devices serve self-signed certificates that the system cannot verify, so the
/// fingerprint seen on the first successful connection is saved and every later TLS
/// connection to that address must present the same certificate. Fingerprints are not
/// secret, so they live in UserDefaults next to the saved device list.
enum DeviceCertificatePins {
    private static let defaultsKey = "overlook.certificate_pins.v1"

    private static func key(host: String, port: Int) -> String {
        "\(host.lowercased()):\(port)"
    }

    /// True if both addresses share one pin: same port, host names compared ignoring case.
    static func sameAddress(host: String, port: Int, as otherHost: String, port otherPort: Int) -> Bool {
        key(host: host, port: port) == key(host: otherHost, port: otherPort)
    }

    private static func readAll() -> [String: String] {
        UserDefaults.standard.dictionary(forKey: defaultsKey) as? [String: String] ?? [:]
    }

    static func pin(host: String, port: Int) -> String? {
        readAll()[key(host: host, port: port)]
    }

    static func setPin(_ fingerprint: String, host: String, port: Int) {
        var pins = readAll()
        pins[key(host: host, port: port)] = fingerprint
        UserDefaults.standard.set(pins, forKey: defaultsKey)
    }

    static func removePin(host: String, port: Int, from defaults: UserDefaults) {
        var pins = defaults.dictionary(forKey: defaultsKey) as? [String: String] ?? [:]
        guard pins.removeValue(forKey: key(host: host, port: port)) != nil else { return }
        defaults.set(pins, forKey: defaultsKey)
    }

    /// SHA-256 of the leaf certificate's DER encoding, as uppercase hex pairs separated by
    /// colons (the format of `openssl x509 -noout -fingerprint -sha256`).
    static func leafFingerprint(of trust: SecTrust) -> String? {
        guard let chain = SecTrustCopyCertificateChain(trust) as? [SecCertificate],
              let leaf = chain.first else {
            return nil
        }
        let der = SecCertificateCopyData(leaf) as Data
        return SHA256.hash(data: der).map { String(format: "%02X", $0) }.joined(separator: ":")
    }

    /// The first and last four bytes, for comparing fingerprints at a glance.
    static func shortForm(_ fingerprint: String) -> String {
        let bytes = fingerprint.split(separator: ":")
        guard bytes.count > 8 else { return fingerprint }
        return bytes.prefix(4).joined(separator: ":") + "…" + bytes.suffix(4).joined(separator: ":")
    }
}

/// A device presented a different certificate than the one pinned for its address.
/// The connection was stopped during the TLS handshake, before any request, token or
/// password was sent.
struct DeviceCertificateMismatch: Error, CustomStringConvertible {
    let host: String
    let port: Int
    let pinnedFingerprint: String
    let presentedFingerprint: String

    var hostPort: String {
        "\(host):\(port)"
    }

    /// True if `device` is reached at the address whose pin did not match, compared the way
    /// pins are looked up (host names ignoring case).
    func concerns(_ device: KVMDevice) -> Bool {
        DeviceCertificatePins.sameAddress(host: host, port: port, as: device.host, port: device.port)
    }

    /// The warning shown in the main window and from the menu bar.
    var warningMessage: String {
        """
        \(hostPort) presented a different certificate than the one Overlook saved for it. Overlook stopped the connection and sent nothing.

        Saved: \(DeviceCertificatePins.shortForm(pinnedFingerprint))
        Now: \(DeviceCertificatePins.shortForm(presentedFingerprint))

        This is expected after a firmware update, a reset or a regenerated certificate. Otherwise, another device may be answering at this address. Trust the new certificate only if you know why it changed.
        """
    }

    var description: String {
        "The certificate of \(hostPort) has changed (saved \(DeviceCertificatePins.shortForm(pinnedFingerprint)), now \(DeviceCertificatePins.shortForm(presentedFingerprint))). The connection was stopped and nothing was sent."
    }
}

/// The one place where Overlook evaluates TLS server trust for device connections:
/// the HTTP API and login, the `/api/ws` WebSocket (all through `GLKVMClient`),
/// Janus signaling (`WebRTCManager`) and the discovery probe.
///
/// With an endpoint, the device's self-signed certificate is accepted only if its
/// fingerprint matches the pin for `host:port`. Without a pin yet, the first certificate
/// this session sees is accepted and kept in `observedFingerprint`, so the caller can pin
/// it once the connection succeeds; later connections in the same session must match it.
/// A mismatch cancels the handshake and is kept in `mismatch`.
///
/// Without an endpoint (discovery probes, which send no credentials), any certificate is
/// accepted and nothing is pinned.
final class DeviceTLSDelegate: NSObject, URLSessionDelegate {
    private let endpoint: (host: String, port: Int)?
    private let lock = NSLock()
    private var _observedFingerprint: String?
    private var _mismatch: DeviceCertificateMismatch?

    convenience init(host: String, port: Int) {
        self.init(endpoint: (host, port))
    }

    /// Accepts any certificate without pinning. Only for requests that carry no credentials.
    static func unpinned() -> DeviceTLSDelegate {
        DeviceTLSDelegate(endpoint: nil)
    }

    private init(endpoint: (host: String, port: Int)?) {
        self.endpoint = endpoint
    }

    var observedFingerprint: String? {
        lock.lock()
        defer { lock.unlock() }
        return _observedFingerprint
    }

    var mismatch: DeviceCertificateMismatch? {
        lock.lock()
        defer { lock.unlock() }
        return _mismatch
    }

    func urlSession(
        _ session: URLSession,
        didReceive challenge: URLAuthenticationChallenge,
        completionHandler: @escaping (URLSession.AuthChallengeDisposition, URLCredential?) -> Void
    ) {
        guard challenge.protectionSpace.authenticationMethod == NSURLAuthenticationMethodServerTrust,
              let trust = challenge.protectionSpace.serverTrust else {
            completionHandler(.performDefaultHandling, nil)
            return
        }

        guard let endpoint else {
            completionHandler(.useCredential, URLCredential(trust: trust))
            return
        }

        guard let fingerprint = DeviceCertificatePins.leafFingerprint(of: trust),
              accept(fingerprint, host: endpoint.host, port: endpoint.port) else {
            completionHandler(.cancelAuthenticationChallenge, nil)
            return
        }

        completionHandler(.useCredential, URLCredential(trust: trust))
    }

    private func accept(_ fingerprint: String, host: String, port: Int) -> Bool {
        lock.lock()
        defer { lock.unlock() }

        if let expected = DeviceCertificatePins.pin(host: host, port: port) ?? _observedFingerprint,
           expected != fingerprint {
            _mismatch = DeviceCertificateMismatch(host: host, port: port, pinnedFingerprint: expected, presentedFingerprint: fingerprint)
            NSLog("[Overlook tls] certificate of %@:%d changed: pinned %@, presented %@; connection stopped", host, port, expected, fingerprint)
            return false
        }

        if _observedFingerprint == nil {
            _observedFingerprint = fingerprint
        }
        return true
    }
}
