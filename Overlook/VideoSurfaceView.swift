import SwiftUI
import AppKit
#if canImport(CoreVideo)
import CoreVideo
#endif
#if canImport(WebRTC)
import WebRTC
#endif

struct VideoSurfaceView: View {
    @EnvironmentObject var webRTCManager: WebRTCManager
    @EnvironmentObject var inputManager: InputManager
    @EnvironmentObject var ocrManager: OCRManager

    @Binding var isOCRModeEnabled: Bool
    @Binding var selectedText: String
    @Binding var isShowingOCRResult: Bool

    /// A Reconnect is in progress that the WebRTC manager does not know about yet.
    let isReconnecting: Bool
    let recoveryMessage: String?

    /// When true, no input reaches the remote and dragging the video moves the window.
    let isViewOnly: Bool

    let onReconnect: () -> Void

    @State private var ocrDragStart: CGPoint?
    @State private var ocrDragCurrent: CGPoint?
    @State private var ocrRegionsTask: Task<Void, Never>?
    @State private var selectionTask: Task<Void, Never>?
    @State private var selectionMessage: String?

    private var ocrSelectionRect: CGRect? {
        guard let start = ocrDragStart, let current = ocrDragCurrent else { return nil }
        let x = min(start.x, current.x)
        let y = min(start.y, current.y)
        let width = abs(start.x - current.x)
        let height = abs(start.y - current.y)
        return CGRect(x: x, y: y, width: width, height: height)
    }

    var body: some View {
        GeometryReader { geometry in
            ZStack {
                Color.black

#if canImport(WebRTC)
                if let videoView = webRTCManager.videoView {
                    VideoViewRepresentable(
                        videoView: videoView,
                        // OCR selection takes precedence over moving the window.
                        isWindowDragEnabled: isViewOnly && !isOCRModeEnabled,
                        onMouseMove: { pointInView, deltaInView in
                            guard !isOCRModeEnabled, !isViewOnly else { return }
                            inputManager.handleVideoMouseMove(
                                pointInView: pointInView,
                                deltaInView: deltaInView,
                                viewSize: geometry.size,
                                videoSize: currentVideoSize()
                            )
                        },
                        onMouseButton: { button, isDown, pointInView in
                            guard !isOCRModeEnabled, !isViewOnly else { return }
                            if inputManager.usesExclusiveKeyboard && !inputManager.hasExclusiveControl {
                                if button == .left, isDown, !isReconnecting,
                                   let window = NSApp.currentEvent?.window {
                                    inputManager.grabVideoInput(in: window)
                                }
                                return
                            }
                            inputManager.handleVideoMouseButton(
                                button: button,
                                isDown: isDown,
                                pointInView: pointInView,
                                viewSize: geometry.size,
                                videoSize: currentVideoSize()
                            )
                        },
                        onScrollWheel: { deltaX, deltaY in
                            guard !isOCRModeEnabled, !isViewOnly else { return }
                            inputManager.handleVideoMouseScroll(deltaX: deltaX, deltaY: deltaY)
                        }
                    )
                        .frame(width: geometry.size.width, height: geometry.size.height)
                } else if let failure = webRTCManager.connectFailureMessage, recoveryMessage == nil {
                    VStack(spacing: 10) {
                        Text("Video Connection Failed")
                            .font(.headline)

                        Text(failure)
                            .font(.subheadline)
                            .foregroundColor(.secondary)
                            .multilineTextAlignment(.center)
                            .frame(maxWidth: 420)

                        Button("Reconnect") {
                            onReconnect()
                        }
                        .buttonStyle(.borderedProminent)
                    }
                    .padding(14)
                    .background(.ultraThinMaterial)
                    .clipShape(RoundedRectangle(cornerRadius: 12))
                    .padding()
                } else {
                    Text("No Video Stream")
                        .foregroundColor(.white)
                }
#else
                Text("WebRTC not installed")
                    .foregroundColor(.white)
#endif

                if showsNoSignal {
                    noSignalMessage
                }

                if isOCRModeEnabled {
                    OCRSelectionOverlay(
                        regions: ocrManager.recognizedRegions,
                        selectionRectInView: ocrSelectionRect,
                        viewSize: geometry.size,
                        videoSize: currentVideoSize()
                    )
                }

                if isOCRModeEnabled {
                    Color.clear
                        .contentShape(Rectangle())
                        .gesture(
                            DragGesture(minimumDistance: 0)
                                .onChanged { value in
                                    if ocrDragStart == nil {
                                        ocrDragStart = value.startLocation
                                    }
                                    ocrDragCurrent = value.location
                                }
                                .onEnded { value in
                                    let location = value.location
                                    let start = ocrDragStart ?? value.startLocation
                                    let dx = location.x - start.x
                                    let dy = location.y - start.y
                                    let distance = hypot(dx, dy)

                                    if distance < 8 {
                                        performOCR(at: location, in: geometry)
                                    } else if let rect = ocrSelectionRect, rect.width > 4, rect.height > 4 {
                                        performOCR(inViewRect: rect, in: geometry)
                                    }

                                    ocrDragStart = nil
                                    ocrDragCurrent = nil
                                }
                        )
                    HStack(spacing: 10) {
                        Label(selectionMessage ?? "Drag over text to copy", systemImage: "text.viewfinder")
                        Button("Cancel") { isOCRModeEnabled = false }
                            .keyboardShortcut(.cancelAction)
                    }
                    .font(.callout).padding(8)
                    .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 8))
                    .padding(10)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
                }

                if inputManager.usesExclusiveKeyboard, !isViewOnly, !isOCRModeEnabled,
                   webRTCManager.isConnected, !webRTCManager.isStreamStalled,
                   !inputManager.isGLKVMWebSocketLost, !isReconnecting {
                    keyboardCaptureIndicator
                }

                let isConnecting = webRTCManager.isConnecting || isReconnecting
                if recoveryMessage != nil || isConnecting || webRTCManager.isStreamStalled || (webRTCManager.hasEverConnectedToStream && !webRTCManager.isConnected) || inputManager.isGLKVMWebSocketLost {
                    VStack(spacing: 10) {
                        Text(recoveryMessage ?? (isConnecting ? "Connecting…" : "Connection Lost"))
                            .font(.headline)

                        if let reason = webRTCManager.lastDisconnectReason, !reason.isEmpty {
                            Text(reason)
                                .font(.subheadline)
                                .foregroundColor(.secondary)
                        }

                        if inputManager.isGLKVMWebSocketLost {
                            Text("Keyboard and mouse connection lost")
                                .font(.subheadline)
                                .foregroundColor(.secondary)
                        }

                        if let age = webRTCManager.lastVideoFrameAgeSeconds, isConnecting == false {
                            Text("Last video frame: \(age)s ago")
                                .font(.caption)
                                .foregroundColor(.secondary)
                        }

                        Button("Reconnect") {
                            onReconnect()
                        }
                        .buttonStyle(.borderedProminent)
                        .disabled(isReconnecting || (webRTCManager.isConnecting && recoveryMessage == nil))
                    }
                    .padding(14)
                    .background(.ultraThinMaterial)
                    .clipShape(RoundedRectangle(cornerRadius: 12))
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .padding()
                }
            }
        }
        .onChange(of: isOCRModeEnabled) { _, enabled in
            setOCRMode(enabled)
        }
        .onAppear {
            setOCRMode(isOCRModeEnabled)
        }
        .onChange(of: isReconnecting) { _, reconnecting in
            if reconnecting { inputManager.releaseExclusiveControl(preservingPaste: true) }
        }
        .onDisappear {
            inputManager.releaseExclusiveControl()
            ocrRegionsTask?.cancel()
            selectionTask?.cancel()
            ocrRegionsTask = nil
        }
    }

    private var showsNoSignal: Bool {
        webRTCManager.hasNoVideoSignal && webRTCManager.isConnected && !isReconnecting &&
            recoveryMessage == nil && !inputManager.isGLKVMWebSocketLost
    }

    /// Covers the last frame, which the video view keeps showing. Clicks and pointer movement
    /// pass through to the video, because they are what wakes the remote display.
    private var noSignalMessage: some View {
        ZStack {
            Color.black
            VStack(spacing: 10) {
                Image(systemName: "display")
                    .font(.largeTitle)
                Text("No Video Signal")
                    .font(.headline)
                Text(noSignalHint)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: 420)
            }
            .padding()
            .environment(\.colorScheme, .dark)
        }
        .allowsHitTesting(false)
        .accessibilityElement(children: .combine)
    }

    private var noSignalHint: String {
        let state = "The KVM is connected, but the remote display is off or asleep."
        if isViewOnly { return "\(state) Turn off View Only to wake it." }
        if inputManager.usesExclusiveKeyboard, !inputManager.hasExclusiveControl {
            return "\(state) Click here, then move the mouse or press a key to wake it."
        }
        return "\(state) Move the mouse or press a key to wake it."
    }

    @ViewBuilder
    private var keyboardCaptureIndicator: some View {
        if inputManager.hasExclusiveControl {
            CaptureFrame()
            Button {
                inputManager.releaseExclusiveControl()
            } label: {
                Label("Release  \(inputManager.releaseKey.label)", systemImage: "keyboard.chevron.compact.down")
                    .font(.caption.weight(.medium))
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background(.regularMaterial, in: Capsule())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Release control with \(inputManager.releaseKey.keyNames)")
            .help("Return the keyboard and mouse to this Mac (\(inputManager.releaseKey.keyNames))")
            .padding(10)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
        } else {
            Label("Click video to control · \(inputManager.releaseKey.label) to release", systemImage: "keyboard")
                .accessibilityLabel("Click the video to take control. Press \(inputManager.releaseKey.keyNames) to return to this Mac.")
                .font(.caption.weight(.medium))
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(.regularMaterial, in: Capsule())
                .padding(10)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
                .allowsHitTesting(false)
        }
    }

    private func setOCRMode(_ enabled: Bool) {
        selectionTask?.cancel()
        selectionMessage = nil
        webRTCManager.setFrameCaptureEnabled(enabled)
        if enabled {
            // OCR mode stops forwarding mouse events, so a button held now would never be released.
            inputManager.releaseHeldInput()
            ocrRegionsTask?.cancel()
            ocrRegionsTask = Task { @MainActor in
                while !Task.isCancelled && isOCRModeEnabled {
                    _ = try? await ocrManager.detectTextRegions(in: webRTCManager.currentFrame)
                    try? await Task.sleep(nanoseconds: 650_000_000)
                }
            }
        } else {
            ocrRegionsTask?.cancel()
            ocrRegionsTask = nil
            ocrDragStart = nil
            ocrDragCurrent = nil
            ocrManager.recognizedRegions = []
        }
    }

    private func currentVideoSize() -> CGSize? {
        if let size = webRTCManager.videoSize, size.width > 0, size.height > 0 {
            return size
        }

        guard let pixelBuffer = webRTCManager.currentFrame else {
            return nil
        }
        let width = CVPixelBufferGetWidth(pixelBuffer)
        let height = CVPixelBufferGetHeight(pixelBuffer)
        if width <= 0 || height <= 0 {
            return nil
        }
        return CGSize(width: width, height: height)
    }

    private func performOCR(at location: CGPoint, in geometry: GeometryProxy) {
        let normalized = inputManager.normalizePointInViewToVideo(
            pointInView: location,
            viewSize: geometry.size,
            videoSize: currentVideoSize()
        )
        let videoPoint = CGPoint(x: normalized.x, y: 1.0 - normalized.y)

        recognizeSelection {
            try await ocrManager.recognizeText(at: videoPoint, in: webRTCManager.currentFrame)
        }
    }

    private func performOCR(inViewRect rect: CGRect, in geometry: GeometryProxy) {
        let topLeft = CGPoint(x: rect.minX, y: rect.minY)
        let bottomRight = CGPoint(x: rect.maxX, y: rect.maxY)

        let n1 = inputManager.normalizePointInViewToVideo(
            pointInView: topLeft,
            viewSize: geometry.size,
            videoSize: currentVideoSize()
        )

        let n2 = inputManager.normalizePointInViewToVideo(
            pointInView: bottomRight,
            viewSize: geometry.size,
            videoSize: currentVideoSize()
        )

        let v1 = CGPoint(x: n1.x, y: 1.0 - n1.y)
        let v2 = CGPoint(x: n2.x, y: 1.0 - n2.y)

        let minX = max(0, min(v1.x, v2.x))
        let minY = max(0, min(v1.y, v2.y))
        let maxX = min(1, max(v1.x, v2.x))
        let maxY = min(1, max(v1.y, v2.y))

        let region = CGRect(x: minX, y: minY, width: max(0, maxX - minX), height: max(0, maxY - minY))
        guard region.width > 0.001, region.height > 0.001 else { return }

        recognizeSelection {
            try await ocrManager.recognizeTextInRegion(region, in: webRTCManager.currentFrame)
        }
    }

    private func recognizeSelection(_ recognize: @escaping @MainActor () async throws -> String) {
        selectionTask?.cancel()
        selectionMessage = "Reading selection…"
        selectionTask = Task { @MainActor in
            do {
                let text = try await recognize()
                guard !Task.isCancelled, isOCRModeEnabled else { return }
                guard !text.isEmpty else { throw OCRError.noTextFound }
                selectionMessage = nil
                selectedText = text
                isShowingOCRResult = true
            } catch {
                guard !Task.isCancelled, isOCRModeEnabled else { return }
                selectionMessage = (error as? OCRError) == .noVideoFrame
                    ? "Waiting for video. Select the text again."
                    : "Couldn’t read this selection. Try a larger area."
            }
        }
    }
}

#if canImport(WebRTC)
struct VideoViewRepresentable: NSViewRepresentable {
    let videoView: RTCMTLNSVideoView
    let isWindowDragEnabled: Bool
    let onMouseMove: (CGPoint, CGSize) -> Void
    let onMouseButton: (MouseButton, Bool, CGPoint) -> Void
    let onScrollWheel: (CGFloat, CGFloat) -> Void

    func makeNSView(context: Context) -> TrackingContainerView {
        let container = TrackingContainerView()
        container.isWindowDragEnabled = isWindowDragEnabled
        container.onMouseMove = onMouseMove
        container.onMouseButton = onMouseButton
        container.onScrollWheel = onScrollWheel
        container.embedVideoViewIfNeeded(videoView)
        return container
    }

    func updateNSView(_ nsView: TrackingContainerView, context: Context) {
        nsView.isWindowDragEnabled = isWindowDragEnabled
        nsView.onMouseMove = onMouseMove
        nsView.onMouseButton = onMouseButton
        nsView.onScrollWheel = onScrollWheel
        nsView.embedVideoViewIfNeeded(videoView)
    }
}

final class TrackingContainerView: NSView {
    var isWindowDragEnabled = false
    var onMouseMove: ((CGPoint, CGSize) -> Void)?
    var onMouseButton: ((MouseButton, Bool, CGPoint) -> Void)?
    var onScrollWheel: ((CGFloat, CGFloat) -> Void)?

    private var trackingAreaRef: NSTrackingArea?

    private weak var embeddedVideoView: RTCMTLNSVideoView?
    private var embeddedConstraints: [NSLayoutConstraint] = []

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
    }

    required init?(coder: NSCoder) {
        super.init(coder: coder)
        wantsLayer = true
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        self
    }

    /// Clicks on the video always go to the remote, also where the video lies under the
    /// hidden title bar in clean view, instead of moving the window.
    override var mouseDownCanMoveWindow: Bool {
        false
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        window?.acceptsMouseMovedEvents = true
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()

        if let trackingAreaRef {
            removeTrackingArea(trackingAreaRef)
        }

        let options: NSTrackingArea.Options = [
            .activeInKeyWindow,
            .inVisibleRect,
            .mouseMoved,
        ]
        let area = NSTrackingArea(rect: .zero, options: options, owner: self, userInfo: nil)
        addTrackingArea(area)
        trackingAreaRef = area
    }

    func embedVideoViewIfNeeded(_ videoView: RTCMTLNSVideoView) {
        guard embeddedVideoView !== videoView else { return }

        if !embeddedConstraints.isEmpty {
            NSLayoutConstraint.deactivate(embeddedConstraints)
            embeddedConstraints.removeAll()
        }

        embeddedVideoView?.removeFromSuperview()
        embeddedVideoView = videoView

        videoView.removeFromSuperview()
        addSubview(videoView)

        videoView.translatesAutoresizingMaskIntoConstraints = false
        embeddedConstraints = [
            videoView.leadingAnchor.constraint(equalTo: leadingAnchor),
            videoView.trailingAnchor.constraint(equalTo: trailingAnchor),
            videoView.topAnchor.constraint(equalTo: topAnchor),
            videoView.bottomAnchor.constraint(equalTo: bottomAnchor),
        ]
        NSLayoutConstraint.activate(embeddedConstraints)
    }

    override func mouseMoved(with event: NSEvent) {
        super.mouseMoved(with: event)
        emitMouseMove(with: event)
    }

    override func mouseDown(with event: NSEvent) {
        if isWindowDragEnabled, let window, !window.styleMask.contains(.fullScreen) {
            // View-only mode: a drag moves the window, a plain click does nothing.
            if window.isMovable {
                window.performDrag(with: event)
            } else {
                moveWindowByHand(window)
            }
            return
        }
        super.mouseDown(with: event)
        let p = convert(event.locationInWindow, from: nil)
        let flipped = CGPoint(x: p.x, y: bounds.height - p.y)
        onMouseButton?(.left, true, flipped)
    }

    override func mouseUp(with event: NSEvent) {
        super.mouseUp(with: event)
        let p = convert(event.locationInWindow, from: nil)
        let flipped = CGPoint(x: p.x, y: bounds.height - p.y)
        onMouseButton?(.left, false, flipped)
    }

    override func rightMouseDown(with event: NSEvent) {
        super.rightMouseDown(with: event)
        let p = convert(event.locationInWindow, from: nil)
        let flipped = CGPoint(x: p.x, y: bounds.height - p.y)
        onMouseButton?(.right, true, flipped)
    }

    override func rightMouseUp(with event: NSEvent) {
        super.rightMouseUp(with: event)
        let p = convert(event.locationInWindow, from: nil)
        let flipped = CGPoint(x: p.x, y: bounds.height - p.y)
        onMouseButton?(.right, false, flipped)
    }

    override func otherMouseDown(with event: NSEvent) {
        super.otherMouseDown(with: event)
        guard event.buttonNumber == 2 else { return }
        let p = convert(event.locationInWindow, from: nil)
        let flipped = CGPoint(x: p.x, y: bounds.height - p.y)
        onMouseButton?(.middle, true, flipped)
    }

    override func otherMouseUp(with event: NSEvent) {
        super.otherMouseUp(with: event)
        guard event.buttonNumber == 2 else { return }
        let p = convert(event.locationInWindow, from: nil)
        let flipped = CGPoint(x: p.x, y: bounds.height - p.y)
        onMouseButton?(.middle, false, flipped)
    }

    override func mouseDragged(with event: NSEvent) {
        super.mouseDragged(with: event)
        emitMouseMove(with: event)
    }

    override func rightMouseDragged(with event: NSEvent) {
        super.rightMouseDragged(with: event)
        emitMouseMove(with: event)
    }

    override func scrollWheel(with event: NSEvent) {
        super.scrollWheel(with: event)
        onScrollWheel?(event.scrollingDeltaX, event.scrollingDeltaY)
    }

    /// Clean view makes the window non-movable, so that drags go to the remote. In view-only
    /// mode nothing goes to the remote, so the window follows the drag here instead.
    private func moveWindowByHand(_ window: NSWindow) {
        let startMouse = NSEvent.mouseLocation
        let startOrigin = window.frame.origin
        window.trackEvents(matching: [.leftMouseDragged, .leftMouseUp], timeout: NSEvent.foreverDuration, mode: .eventTracking) { event, stop in
            guard let event, event.type == .leftMouseDragged else {
                stop.pointee = true
                return
            }
            let mouse = NSEvent.mouseLocation
            window.setFrameOrigin(NSPoint(x: startOrigin.x + mouse.x - startMouse.x, y: startOrigin.y + mouse.y - startMouse.y))
        }
    }

    private func emitMouseMove(with event: NSEvent) {
        let p = convert(event.locationInWindow, from: nil)
        let flipped = CGPoint(x: p.x, y: bounds.height - p.y)
        let delta = CGSize(width: event.deltaX, height: -event.deltaY)
        onMouseMove?(flipped, delta)
    }
}
#endif
