import SwiftUI
import AppKit
import Combine

@MainActor
class MenuBarAgent: NSObject, ObservableObject {
    private var statusItem: NSStatusItem?
    private var menu: NSMenu?
    private var popover: NSPopover?
    private var monitoringWindow: NSWindow?
    private var shortcutMonitor: Any?

    private let kvmDeviceManager: KVMDeviceManager
    private let webRTCManager: WebRTCManager
    private let inputManager: InputManager
    private let showMainWindow: () -> Void
    
    @Published var isConnected = false
    @Published var currentDevice: KVMDevice?
    @Published var availableDevices: [KVMDevice] = []
    
    private var cancellables = Set<AnyCancellable>()

    init(
        kvmDeviceManager: KVMDeviceManager,
        webRTCManager: WebRTCManager,
        inputManager: InputManager,
        showMainWindow: @escaping () -> Void
    ) {
        self.kvmDeviceManager = kvmDeviceManager
        self.webRTCManager = webRTCManager
        self.inputManager = inputManager
        self.showMainWindow = showMainWindow
        super.init()
    }
    
    func setup() {
        createStatusItem()
        createMenu()
        // Exclusive mode only observes shortcuts during a deliberate, focused grab.
        inputManager.$usesExclusiveKeyboard
            .removeDuplicates()
            .sink { [weak self] exclusive in
                self?.setGlobalShortcutsEnabled(!exclusive)
            }
            .store(in: &cancellables)

        inputManager.setup(with: webRTCManager)
        bindManagers()
    }

    private func bindManagers() {
        availableDevices = kvmDeviceManager.availableDevices
        currentDevice = kvmDeviceManager.connectedDevice
        isConnected = (kvmDeviceManager.connectedDevice != nil)
        updateStatusLabel()
        updateDeviceMenu()

        kvmDeviceManager.$availableDevices
            .sink { [weak self] devices in
                guard let self else { return }
                self.availableDevices = devices
                self.updateDeviceMenu()
            }
            .store(in: &cancellables)

        kvmDeviceManager.$savedPasswordDeviceKeys
            .dropFirst()
            .sink { [weak self] _ in
                // Published before the value changes; rebuild once it has.
                DispatchQueue.main.async { self?.updateDeviceMenu() }
            }
            .store(in: &cancellables)

        kvmDeviceManager.$automaticConnectionAddress
            .dropFirst()
            .sink { [weak self] _ in
                DispatchQueue.main.async { self?.updateDeviceMenu() }
            }
            .store(in: &cancellables)

        kvmDeviceManager.$connectedDevice
            .sink { [weak self] device in
                guard let self else { return }
                self.currentDevice = device
                self.isConnected = (device != nil)
                self.inputManager.setKeyboardDevice(device)
                self.updateStatusLabel()
                self.updateStatusMenuItem()
                self.updateDeviceMenu()
            }
            .store(in: &cancellables)
    }
    
    private func createStatusItem() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        
        if let button = statusItem?.button {
            // Let the menu bar choose the foreground for its own background and highlight.
            let icon = NSImage(systemSymbolName: "display.2", accessibilityDescription: "Overlook")
            icon?.isTemplate = true
            button.image = icon
            button.action = #selector(statusItemClicked)
            button.target = self
            button.sendAction(on: [.leftMouseUp, .rightMouseUp])
        }
        
        updateStatusLabel()
    }
    
    private func createMenu() {
        menu = NSMenu()

        let showItem = NSMenuItem(title: "Show Overlook", action: #selector(showMainWindowAction), keyEquivalent: "")
        showItem.target = self
        menu?.addItem(showItem)
        menu?.addItem(NSMenuItem.separator())
        
        // Device section
        let deviceItem = NSMenuItem(title: "Connections", action: nil, keyEquivalent: "")
        deviceItem.submenu = createDeviceMenu()
        menu?.addItem(deviceItem)
        
        menu?.addItem(NSMenuItem.separator())
        
        // Connection status
        let statusItem = NSMenuItem(title: "Status: Disconnected", action: nil, keyEquivalent: "")
        statusItem.tag = 100
        menu?.addItem(statusItem)

        let disconnectItem = NSMenuItem(title: "Disconnect", action: #selector(disconnectAction), keyEquivalent: "")
        disconnectItem.target = self
        disconnectItem.tag = 101
        disconnectItem.isEnabled = false
        menu?.addItem(disconnectItem)
        
        menu?.addItem(NSMenuItem.separator())
        
        // Quick actions
        let connectItem = NSMenuItem(title: "Manual Connect…", action: #selector(showQuickConnect), keyEquivalent: "k")
        connectItem.target = self
        menu?.addItem(connectItem)
        
        let scanItem = NSMenuItem(title: "Scan for Devices", action: #selector(scanForDevices), keyEquivalent: "r")
        scanItem.target = self
        menu?.addItem(scanItem)
        
        menu?.addItem(NSMenuItem.separator())
        
        // Screen text selection belongs to the viewer brought to the front.
        let ocrItem = NSMenuItem(title: RemoteKeyboardAction.copyScreenText.title, action: #selector(copyScreenText), keyEquivalent: "")
        ocrItem.target = self
        menu?.addItem(ocrItem)
        
        menu?.addItem(NSMenuItem.separator())
        
        // Preferences
        let prefsItem = NSMenuItem(title: "Settings…", action: #selector(showSettings), keyEquivalent: ",")
        prefsItem.target = self
        menu?.addItem(prefsItem)
        
        menu?.addItem(NSMenuItem.separator())
        
        // Quit
        let quitItem = NSMenuItem(title: "Quit Overlook", action: #selector(quitApp), keyEquivalent: "q")
        quitItem.target = self
        menu?.addItem(quitItem)

        updateStatusMenuItem()
    }
    
    private func createDeviceMenu() -> NSMenu {
        let deviceMenu = NSMenu()
        
        let noDevicesItem = NSMenuItem(title: "No devices found", action: nil, keyEquivalent: "")
        noDevicesItem.tag = 300
        deviceMenu.addItem(noDevicesItem)
        
        return deviceMenu
    }
    
    private func updateDeviceMenu() {
        guard let deviceMenuItem = menu?.items.first(where: { $0.title == "Connections" }),
              let deviceMenu = deviceMenuItem.submenu else { return }
        
        deviceMenu.removeAllItems()
        
        if availableDevices.isEmpty {
            let noDevicesItem = NSMenuItem(title: "No devices found", action: nil, keyEquivalent: "")
            noDevicesItem.tag = 300
            deviceMenu.addItem(noDevicesItem)
        } else {
            for device in availableDevices {
                let deviceItem = NSMenuItem(title: device.displayName, action: #selector(connectToDevice(_:)), keyEquivalent: "")
                deviceItem.target = self
                deviceItem.representedObject = device
                deviceItem.toolTip = device.connectionString
                
                if currentDevice?.host == device.host, currentDevice?.port == device.port {
                    deviceItem.state = .on
                }
                
                deviceMenu.addItem(deviceItem)
            }
        }
        
        deviceMenu.addItem(NSMenuItem.separator())

        let savedDevices = availableDevices.filter { $0.id.hasPrefix("saved-") }
        let startupItem = NSMenuItem(title: "Connect on Launch", action: nil, keyEquivalent: "")
        let startupMenu = NSMenu()
        let startupDevice = savedDevices.first { kvmDeviceManager.automaticallyConnects(to: $0) }
        let choices: [KVMDevice?] = [nil] + savedDevices.map(Optional.some)
        for device in choices {
            let item = NSMenuItem(title: device?.displayName ?? "None", action: #selector(chooseStartupDevice(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = device
            item.toolTip = device?.connectionString
            item.state = device?.id == startupDevice?.id ? .on : .off
            startupMenu.addItem(item)
        }
        startupItem.submenu = startupMenu
        deviceMenu.addItem(startupItem)

        // Forget saved devices
        let forgetItem = NSMenuItem(title: "Forget Saved Device", action: nil, keyEquivalent: "")
        let forgetMenu = NSMenu()
        if savedDevices.isEmpty {
            forgetMenu.addItem(NSMenuItem(title: "No saved devices", action: nil, keyEquivalent: ""))
        } else {
            for device in savedDevices {
                let item = NSMenuItem(title: device.displayName, action: #selector(forgetDevice(_:)), keyEquivalent: "")
                item.target = self
                item.representedObject = device
                forgetMenu.addItem(item)
            }
        }
        forgetItem.submenu = forgetMenu
        deviceMenu.addItem(forgetItem)

        // Forget passwords saved in the Keychain
        let passwordDevices = savedDevices.filter { kvmDeviceManager.hasSavedPassword(for: $0) }
        let forgetPasswordItem = NSMenuItem(title: "Forget Saved Password", action: nil, keyEquivalent: "")
        let forgetPasswordMenu = NSMenu()
        if passwordDevices.isEmpty {
            forgetPasswordMenu.addItem(NSMenuItem(title: "No saved passwords", action: nil, keyEquivalent: ""))
        } else {
            for device in passwordDevices {
                let item = NSMenuItem(title: device.displayName, action: #selector(forgetSavedPassword(_:)), keyEquivalent: "")
                item.target = self
                item.representedObject = device
                forgetPasswordMenu.addItem(item)
            }
        }
        forgetPasswordItem.submenu = forgetPasswordMenu
        deviceMenu.addItem(forgetPasswordItem)

        // Remove manual devices
        let manualDevices = availableDevices.filter { $0.id.hasPrefix("manual-") }
        let removeItem = NSMenuItem(title: "Remove Manual Device", action: nil, keyEquivalent: "")
        let removeMenu = NSMenu()
        if manualDevices.isEmpty {
            removeMenu.addItem(NSMenuItem(title: "No manual devices", action: nil, keyEquivalent: ""))
        } else {
            for device in manualDevices {
                let item = NSMenuItem(title: device.displayName, action: #selector(removeManualDevice(_:)), keyEquivalent: "")
                item.target = self
                item.representedObject = device
                removeMenu.addItem(item)
            }
        }
        removeItem.submenu = removeMenu
        deviceMenu.addItem(removeItem)
        
        deviceMenu.addItem(NSMenuItem.separator())
        
        let addDeviceItem = NSMenuItem(title: "Add Device…", action: #selector(showAddDevice), keyEquivalent: "")
        addDeviceItem.target = self
        deviceMenu.addItem(addDeviceItem)
    }
    
    @objc private func statusItemClicked() {
        guard let event = NSApp.currentEvent else { return }
        
        if event.type == .rightMouseUp {
            // Show context menu
            statusItem?.menu = menu
            statusItem?.button?.performClick(nil)
            statusItem?.menu = nil
        } else {
            // Show popover
            togglePopover(nil)
        }
    }

    private func updateStatusMenuItem() {
        if let statusItem = menu?.items.first(where: { $0.tag == 100 }) {
            if let device = currentDevice {
                statusItem.title = "Connected to \(device.displayName)"
            } else {
                statusItem.title = "Status: Disconnected"
            }
        }
        if let disconnectItem = menu?.items.first(where: { $0.tag == 101 }) {
            disconnectItem.isEnabled = (currentDevice != nil)
        }
    }

    private func promptForPassword(message: String, prefill: String?, needsTwoFactorCode: Bool, rememberByDefault: Bool) -> (password: String, twoFactorCode: String, remember: Bool)? {
        let alert = NSAlert()
        alert.messageText = "Password Required"
        alert.informativeText = message
        alert.alertStyle = .warning
        alert.addButton(withTitle: "Connect")
        alert.addButton(withTitle: "Cancel")

        let codeRowHeight: CGFloat = needsTwoFactorCode ? 28 : 0
        let view = NSView(frame: NSRect(x: 0, y: 0, width: 260, height: 50 + codeRowHeight))

        let passwordField = NSSecureTextField(frame: NSRect(x: 0, y: 28 + codeRowHeight, width: 260, height: 22))
        passwordField.placeholderString = "Password"
        passwordField.contentType = .password
        passwordField.stringValue = prefill ?? ""

        let codeField = NSTextField(frame: NSRect(x: 0, y: 28, width: 260, height: 22))
        codeField.placeholderString = "2FA code"
        codeField.contentType = .oneTimeCode

        let rememberCheckbox = NSButton(checkboxWithTitle: "Remember password in Keychain", target: nil, action: nil)
        rememberCheckbox.frame = NSRect(x: 0, y: 0, width: 260, height: 20)
        rememberCheckbox.state = rememberByDefault ? .on : .off

        view.addSubview(passwordField)
        if needsTwoFactorCode {
            view.addSubview(codeField)
        }
        view.addSubview(rememberCheckbox)
        alert.accessoryView = view
        alert.window.initialFirstResponder = needsTwoFactorCode && prefill != nil ? codeField : passwordField

        let response = alert.runModal()
        guard response == .alertFirstButtonReturn else { return nil }

        let pw = passwordField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        return pw.isEmpty ? nil : (pw, codeField.stringValue, rememberCheckbox.state == .on)
    }

    private func showError(title: String, message: String) {
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = message
        alert.alertStyle = .warning
        alert.addButton(withTitle: "OK")
        alert.runModal()
    }
    
    @objc private func togglePopover(_ sender: Any?) {
        if let popover = popover, popover.isShown {
            closePopover()
        } else {
            showPopover()
        }
    }
    
    private func showPopover() {
        guard let statusItem = statusItem else { return }
        
        if popover == nil {
            popover = NSPopover()
            popover?.contentSize = NSSize(width: 362, height: 326)
            popover?.behavior = .transient
            popover?.contentViewController = NSHostingController(
                rootView: MenuBarView(
                    kvmDeviceManager: kvmDeviceManager,
                    onShowWindow: { [weak self] in self?.closePopover(); self?.showMainWindow() },
                    onSettings: { [weak self] in self?.showSettings() },
                    onAddDevice: { [weak self] in self?.showAddDevice() },
                    onScan: { [weak self] in self?.kvmDeviceManager.scanForDevices() },
                    onConnect: { [weak self] device in
                        guard let self else { return }
                        Task { await self.connectSession(to: device) }
                    },
                    onDisconnect: { [weak self] in
                        guard let self else { return }
                        self.disconnectSession()
                    },
                    onForget: { [weak self] device in
                        guard let self else { return }
                        self.confirmForget(device)
                    }
                )
            )
        }
        
        popover?.show(relativeTo: statusItem.button!.bounds, of: statusItem.button!, preferredEdge: .minY)
    }
    
    private func closePopover() {
        popover?.performClose(nil)
    }
    
    @objc private func connectToDevice(_ sender: NSMenuItem) {
        guard let device = sender.representedObject as? KVMDevice else { return }

        Task { await connectSession(to: device) }
    }

    @objc private func chooseStartupDevice(_ sender: NSMenuItem) {
        kvmDeviceManager.setAutomaticConnection(to: sender.representedObject as? KVMDevice)
    }

    private func connectSession(to device: KVMDevice, password: String? = nil) async {
        guard var attempt = kvmDeviceManager.beginConnectionAttempt() else { return }
        defer { kvmDeviceManager.endConnectionAttempt(attempt) }
        showMainWindow()

        var password = password
        var twoFactorCode: String?
        var rememberPassword: Bool?
        while true {
            do {
                let connected = try await kvmDeviceManager.connectToDevice(
                    device, attempt: attempt, password: password, twoFactorCode: twoFactorCode,
                    rememberPassword: rememberPassword)
                await finishSessionConnect(connected, attempt: attempt)
            } catch let mismatch as DeviceCertificateMismatch {
                guard kvmDeviceManager.isCurrentAttempt(attempt) else { return }
                // The certificate at this address can no longer be trusted: end a session that is
                // still open to it, as Disconnect does. A session to another device stays.
                if let connected = kvmDeviceManager.connectedDevice, mismatch.concerns(connected) {
                    disconnectSession()
                    // Teardown invalidated the old attempt. Reserve the retry while asking for trust.
                    guard let retry = kvmDeviceManager.beginConnectionAttempt() else { return }
                    attempt = retry
                }
                // Retries with the same password once the user trusts the new certificate.
                guard confirmTrustingNewCertificate(mismatch) else { return }
                continue
            } catch let kvmError as KVMError where kvmError.promptsForPassword {
                guard kvmDeviceManager.isCurrentAttempt(attempt) else { return }
                // Prefill only; the password is sent when the user clicks Connect.
                let savedPassword = kvmError == .passwordRejected ? nil : await kvmDeviceManager.savedPassword(for: device)
                guard kvmDeviceManager.isCurrentAttempt(attempt), let entry = promptForPassword(
                    message: kvmError.passwordPromptMessage(for: device, prefilled: password == nil && savedPassword != nil),
                    // With 2FA, keep what was typed: the code may be what was missing or wrong.
                    prefill: (kvmError.needsTwoFactorCode ? password : nil) ?? savedPassword,
                    needsTwoFactorCode: kvmError.needsTwoFactorCode,
                    rememberByDefault: rememberPassword ?? kvmDeviceManager.hasSavedPassword(for: device)
                ) else { return }
                password = entry.password
                twoFactorCode = entry.twoFactorCode
                rememberPassword = entry.remember
                continue
            } catch {
                guard kvmDeviceManager.isCurrentAttempt(attempt), !(error is CancellationError) else { return }
                showError(title: "Failed to connect", message: String(describing: error))
            }
            return
        }
    }

    /// Shows the certificate warning. Returns true, with the new certificate pinned, if the
    /// user chose to trust it.
    private func confirmTrustingNewCertificate(_ mismatch: DeviceCertificateMismatch) -> Bool {
        let alert = NSAlert()
        alert.messageText = "Device Certificate Changed"
        alert.informativeText = mismatch.warningMessage
        alert.alertStyle = .critical
        alert.addButton(withTitle: "Cancel")
        alert.addButton(withTitle: "Trust New Certificate")

        guard alert.runModal() == .alertSecondButtonReturn else { return false }
        kvmDeviceManager.trustNewCertificate(mismatch)
        return true
    }

    private func finishSessionConnect(_ connectedDevice: KVMDevice, attempt: UUID) async {
        do {
            try await kvmDeviceManager.finishConnection(to: connectedDevice, attempt: attempt, prepareInput: { client in
                inputManager.setGLKVMClient(client)
                inputManager.startFullInputCapture()
            }) {
                closePopover()
#if canImport(WebRTC)
                try await webRTCManager.connect(to: connectedDevice)
#endif
            }
        } catch {
            guard kvmDeviceManager.isCurrentAttempt(attempt), !(error is CancellationError) else { return }
#if canImport(WebRTC)
            showError(title: "WebRTC connect failed", message: WebRTCError.connectFailureMessage(for: error))
#endif
        }
    }

    @objc private func disconnectAction() {
        disconnectSession()
    }

    private func disconnectSession() {
        webRTCManager.disconnect(endingSession: true)

        let client = kvmDeviceManager.glkvmClient
        Task {
            try? await client?.setHidConnected(false)
        }

        kvmDeviceManager.disconnectFromDevice()
        inputManager.setGLKVMClient(nil)
        inputManager.stopFullInputCapture()

        closePopover()
    }
    
    @objc private func showQuickConnect() {
        closePopover()
        showMainWindow()
        if NSApp.keyWindow?.contentView != nil {
            NotificationCenter.default.post(name: .overlookManualConnect, object: nil)
            return
        }
        // Keep Quick Connect available from the menu bar if the viewer was closed.
        let alert = NSAlert()
        alert.messageText = "Quick Connect"
        alert.informativeText = "Enter the IP/host and port of your KVM device"
        alert.alertStyle = .informational
        alert.addButton(withTitle: "Connect")
        alert.addButton(withTitle: "Cancel")

        let view = NSView()
        view.frame = NSRect(x: 0, y: 0, width: 260, height: 112)

        let hostField = NSTextField(frame: NSRect(x: 0, y: 84, width: 260, height: 22))
        hostField.placeholderString = "Host or IP (optionally host:port)"

        let portField = NSTextField(frame: NSRect(x: 0, y: 56, width: 260, height: 22))
        portField.placeholderString = "Port"
        portField.stringValue = "443"
        portField.integerValue = 443

        let nameField = NSTextField(frame: NSRect(x: 0, y: 28, width: 260, height: 22))
        nameField.placeholderString = "Connection name (optional)"
        nameField.setAccessibilityLabel("Connection name")

        let passwordField = NSSecureTextField(frame: NSRect(x: 0, y: 0, width: 260, height: 22))
        passwordField.placeholderString = "Password (optional)"
        passwordField.contentType = .password

        view.addSubview(hostField)
        view.addSubview(portField)
        view.addSubview(nameField)
        view.addSubview(passwordField)
        alert.accessoryView = view

        let response = alert.runModal()
        guard response == .alertFirstButtonReturn else { return }

        guard let address = KVMAddress(hostField.stringValue, port: portField.stringValue) else {
            showError(title: "Invalid address", message: "Enter a host and a port between 1 and 65535.")
            return
        }
        let device = kvmDeviceManager.addManualDevice(host: address.host, port: address.port, type: .glinetComet, customName: nameField.stringValue)
        let password = passwordField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)

        Task {
            await connectSession(to: device, password: password.isEmpty ? nil : password)
        }
    }
    
    @objc private func scanForDevices() {
        kvmDeviceManager.scanForDevices()
    }
    
    @objc private func copyScreenText() {
        guard isConnected else { return }
        showMainWindow()
        DispatchQueue.main.async {
            guard let window = NSApp.keyWindow else { return }
            NotificationCenter.default.post(name: .overlookSelectTextToCopy, object: window)
        }
    }
    
    @objc private func showSettings() {
        closePopover()
        showMainWindow()
        DispatchQueue.main.async {
            NotificationCenter.default.post(name: .overlookOpenSettings, object: nil)
        }
    }
    
    @objc private func showAddDevice() {
        closePopover()
        showMainWindow()
        if NSApp.keyWindow?.contentView != nil {
            NotificationCenter.default.post(name: .overlookManualConnect, object: true)
            return
        }
        let alert = NSAlert()
        alert.messageText = "Add Device"
        alert.informativeText = "Enter the IP address and port of your KVM device"
        alert.alertStyle = .informational
        alert.addButton(withTitle: "Add")
        alert.addButton(withTitle: "Cancel")
        
        let view = NSView()
        view.frame = NSRect(x: 0, y: 0, width: 260, height: 84)
        
        let ipField = NSTextField(frame: NSRect(x: 0, y: 56, width: 260, height: 22))
        ipField.placeholderString = "IP Address"
        ipField.stringValue = ""
        
        let portField = NSTextField(frame: NSRect(x: 0, y: 28, width: 260, height: 22))
        portField.placeholderString = "Port"
        portField.stringValue = "443"
        
        view.addSubview(ipField)
        view.addSubview(portField)
        let nameField = NSTextField(frame: NSRect(x: 0, y: 0, width: 260, height: 22))
        nameField.placeholderString = "Connection name (optional)"
        nameField.setAccessibilityLabel("Connection name")
        view.addSubview(nameField)
        
        alert.accessoryView = view
        
        let response = alert.runModal()
        if response == .alertFirstButtonReturn {
            guard let address = KVMAddress(ipField.stringValue, port: portField.stringValue) else {
                showError(title: "Invalid address", message: "Enter a host and a port between 1 and 65535.")
                return
            }
            kvmDeviceManager.saveManualDevice(host: address.host, port: address.port, customName: nameField.stringValue)
        }
    }

    @objc private func forgetDevice(_ sender: NSMenuItem) {
        guard let device = sender.representedObject as? KVMDevice else { return }
        if kvmDeviceManager.connectedDevice?.host == device.host, kvmDeviceManager.connectedDevice?.port == device.port {
            showError(title: "Cannot forget", message: "Disconnect before forgetting this device.")
            return
        }
        confirmForget(device)
    }

    private func confirmForget(_ device: KVMDevice, passwordOnly: Bool = false) {
        closePopover()
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = passwordOnly ? "Forget saved password?" : "Forget this device?"
        alert.informativeText = passwordOnly
            ? "Remove the password for \(device.displayName) from Keychain?"
            : "Remove \(device.displayName), its saved sign-in information and certificate from this Mac?"
        alert.addButton(withTitle: "Cancel")
        alert.addButton(withTitle: passwordOnly ? "Forget Password" : "Forget Device").hasDestructiveAction = true
        guard alert.runModal() == .alertSecondButtonReturn else { return }
        if passwordOnly {
            kvmDeviceManager.forgetSavedPassword(for: device)
        } else if kvmDeviceManager.connectedDevice?.connectionString != device.connectionString {
            kvmDeviceManager.forgetDevice(device)
        }
    }

    @objc private func forgetSavedPassword(_ sender: NSMenuItem) {
        guard let device = sender.representedObject as? KVMDevice else { return }
        confirmForget(device, passwordOnly: true)
    }

    @objc private func removeManualDevice(_ sender: NSMenuItem) {
        guard let device = sender.representedObject as? KVMDevice else { return }
        if kvmDeviceManager.connectedDevice?.host == device.host, kvmDeviceManager.connectedDevice?.port == device.port {
            showError(title: "Cannot remove", message: "Disconnect before removing this device.")
            return
        }
        kvmDeviceManager.removeDevice(device)
    }

    @objc private func showMainWindowAction() {
        showMainWindow()
    }
    
    @objc private func quitApp() {
        NSApplication.shared.terminate(nil)
    }
    
    private func updateStatusLabel() {
        guard let button = statusItem?.button else { return }
        
        let label = isConnected ? "Overlook — Connected" : "Overlook — Disconnected"
        button.toolTip = label
        button.setAccessibilityLabel(label)
    }
    
    private func setGlobalShortcutsEnabled(_ enabled: Bool) {
        if let shortcutMonitor {
            NSEvent.removeMonitor(shortcutMonitor)
            self.shortcutMonitor = nil
        }
        guard enabled else { return }
        shortcutMonitor = NSEvent.addGlobalMonitorForEvents(matching: .keyDown) { [weak self] event in
            self?.handleGlobalKeyEvent(event)
        }
    }
    
    private func handleGlobalKeyEvent(_ event: NSEvent) {
        guard !event.isARepeat, event.keyCode == 15,
              event.modifierFlags.intersection([.command, .shift, .control, .option, .function]) == [.command, .shift]
        else { return }
        scanForDevices()
    }
    
    func updateConnectionStatus(_ connected: Bool, device: KVMDevice?) {
        isConnected = connected
        currentDevice = device
        
        Task { @MainActor in
            updateStatusLabel()
            
            if let statusItem = menu?.items.first(where: { $0.tag == 100 }) {
                if connected, let device = device {
                    statusItem.title = "Connected to \(device.displayName)"
                } else {
                    statusItem.title = "Status: Disconnected"
                }
            }
            
            updateDeviceMenu()
        }
    }
    
    func updateAvailableDevices(_ devices: [KVMDevice]) {
        availableDevices = devices
        
        Task { @MainActor in
            updateDeviceMenu()
        }
    }
    
    func cleanup() {
        setGlobalShortcutsEnabled(false)
        inputManager.releaseExclusiveControl()
        statusItem = nil
        menu = nil
        popover = nil
        monitoringWindow = nil
        cancellables.removeAll()
    }
}

// MARK: - Menu Bar View
struct MenuBarView: View {
    @ObservedObject var kvmDeviceManager: KVMDeviceManager

    let onShowWindow: () -> Void
    let onSettings: () -> Void
    let onAddDevice: () -> Void
    let onScan: () -> Void
    let onConnect: (KVMDevice) -> Void
    let onDisconnect: () -> Void
    let onForget: (KVMDevice) -> Void
    
    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                Image(systemName: "display.2").font(.title2).foregroundStyle(Color.accentColor)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Overlook").font(.headline)
                    Text(kvmDeviceManager.connectedDevice == nil ? "Disconnected" : "Connected")
                        .foregroundStyle(.secondary).font(.callout)
                }
                Spacer()
                Button("Open Overlook", action: onShowWindow).controlSize(.small)
                Button(action: onSettings) { Image(systemName: "gearshape") }
                    .buttonStyle(.borderless).accessibilityLabel("Settings").help("Settings")
            }
            .padding(14)
            Divider()
            ScrollView {
                LazyVStack(spacing: 8) {
                    if kvmDeviceManager.availableDevices.isEmpty {
                        VStack(spacing: 8) {
                            Image(systemName: "display.2").font(.largeTitle).foregroundStyle(.secondary)
                            Text(kvmDeviceManager.isScanning ? "Scanning…" : "No devices available").font(.headline)
                            Text("Scan the network or enter an address below.")
                                .foregroundStyle(.secondary)
                        }
                        .frame(maxWidth: .infinity, minHeight: 140)
                    } else {
                        ForEach(kvmDeviceManager.availableDevices) { device in
                            MenuBarDeviceRow(
                                device: device,
                                isConnected: kvmDeviceManager.connectedDevice?.host == device.host && kvmDeviceManager.connectedDevice?.port == device.port,
                                onConnect: {
                                    onConnect(device)
                                },
                                onDisconnect: {
                                    onDisconnect()
                                },
                                onForget: {
                                    onForget(device)
                                },
                                onRemoveManual: {
                                    kvmDeviceManager.removeDevice(device)
                                }
                            )
                        }
                    }
                }
                .padding()
            }
            
            Divider()
            
            HStack(spacing: 10) {
                Button(kvmDeviceManager.isScanning ? "Scanning…" : "Scan", action: onScan)
                    .disabled(kvmDeviceManager.isScanning)
                Button(action: onAddDevice) { Label("Add Device…", systemImage: "plus") }
                Spacer()
                Button("Quit") { NSApplication.shared.terminate(nil) }.buttonStyle(.borderless)
            }
            .padding(14)
        }
        .frame(width: 362, height: 326)
        .environmentObject(kvmDeviceManager)
    }
}

struct MenuBarDeviceRow: View {
    let device: KVMDevice

    let isConnected: Bool
    let onConnect: () -> Void
    let onDisconnect: () -> Void
    let onForget: () -> Void
    let onRemoveManual: () -> Void
    
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            connectionRow
            AutomaticConnectionToggle(device: device)
        }
        .padding(10)
        .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 10))
    }

    private var connectionRow: some View {
        HStack {
            VStack(alignment: .leading) {
                Text(device.displayName)
                    .lineLimit(1).truncationMode(.middle).help(device.displayName)
                    .font(.body)
                    .fontWeight(.medium)
                
                Text(device.connectionString)
                    .lineLimit(1).truncationMode(.middle).help(device.connectionString)
                    .font(.caption)
                    .foregroundColor(.secondary)
            }
            
            Spacer()

            if device.id.hasPrefix("saved-") {
                Button {
                    onForget()
                } label: {
                    Image(systemName: "trash")
                }
                .buttonStyle(.borderless)
                .accessibilityLabel("Forget saved device")
                .help("Forget saved device")
                .disabled(isConnected)
            } else if device.id.hasPrefix("manual-") {
                Button {
                    onRemoveManual()
                } label: {
                    Image(systemName: "xmark.circle")
                }
                .buttonStyle(.borderless)
                .help("Remove manual device")
                .disabled(isConnected)
            }
            
            Button(isConnected ? "Disconnect" : "Connect") {
                if isConnected {
                    onDisconnect()
                } else {
                    onConnect()
                }
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
        }
    }
}
