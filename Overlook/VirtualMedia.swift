import Foundation
import Combine

private extension JSONValue {
    var map: GLKVMJSONObject? { if case let .object(v) = self { return v }; return nil }
    var flag: Bool? { if case let .bool(v) = self { return v }; return nil }
    var text: String? { if case let .string(v) = self { return v }; return nil }
    var bytes: Int64? { if case let .int(v) = self, v >= 0 { return Int64(v) }; return nil }
    var inProgress: Bool { self != .null && self != .bool(false) && self != .int(0) }
}

struct MediaFile: Identifiable, Equatable {
    let name: String
    let size: Int64
    let complete: Bool
    let removable: Bool
    let modified: JSONValue?
    var id: String { name }
    var isImage: Bool { ["iso", "img", "bin"].contains((name as NSString).pathExtension.lowercased()) }

    static func validName(_ name: String) -> Bool {
        !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty &&
            name != "." && name != ".." && !name.contains("/") && !name.contains("\\") &&
            !name.contains(":") && name.rangeOfCharacter(from: .controlCharacters) == nil
    }
}

struct MediaSnapshot: Equatable {
    let online, busy: Bool
    let usb, disc: Bool?
    let image: String?
    let cdrom, writable: Bool?
    let files: [MediaFile]
    let label: String
    let capacity, free: Int64?
    let volume: String?
    let hasListing: Bool
    var mounted: Bool { usb == true || disc == true }
    var canManage: Bool { online && !busy && !mounted && hasListing && (usb != nil || disc != nil) }
    var canMountUSB: Bool { canManage && usb == false && files.allSatisfy(\.complete) }
    var canEject: Bool { mounted && !busy }

    init(_ raw: GLKVMJSONObject) throws {
        guard let online = raw["online"]?.flag, let busy = raw["busy"]?.flag else { throw MediaIssue.unknown }
        self.online = online && raw["enabled"]?.flag != false
        let storage = raw["storage"]?.map
        self.busy = busy || storage?["uploading"]?.inProgress == true || storage?["downloading"]?.inProgress == true
        usb = raw["drive_partition"]?.map?["connected"]?.flag
        let drive = raw["drive"]?.map
        disc = drive?["connected"]?.flag
        cdrom = drive?["cdrom"]?.flag
        writable = drive?["rw"]?.flag
        image = drive?["image"]?.map?["name"]?.text ?? drive?["image"]?.text
        let device = raw["available_devices"]?.map?.values.compactMap(\.map).first { $0["is_current"]?.flag == true }
        let name = device?["label"]?.text ?? ""
        label = name.isEmpty ? "GLKVM" : name
        volume = device?["uuid"]?.text ?? device?["path"]?.text
        let part = storage?["parts"]?.map?.values.compactMap(\.map).first ?? storage
        capacity = part?["size"]?.bytes
        free = part?["free"]?.bytes
        let entries = storage?["images"]?.map
        hasListing = entries != nil
        files = (entries ?? [:]).map { name, entry in
            let details = entry.map
            return MediaFile(name: name, size: details?["size"]?.bytes ?? 0,
                             complete: details?["complete"]?.flag != false && details?["size"]?.bytes != nil,
                             removable: details?["removable"]?.flag ?? true, modified: details?["mod_ts"])
        }.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }
}

enum MediaIssue: LocalizedError {
    case unknown, changed, unsupportedFile, duplicate(String), space, unconfirmed, localExists, badLink
    var errorDescription: String? {
        switch self {
        case .unknown: "Couldn’t read this KVM’s storage status. Check Virtual Media in the GL.iNet console."
        case .changed: "The drive or session changed. Review the current files and try again."
        case .unsupportedFile: "Choose regular files with simple names. Zip folders before uploading."
        case .duplicate(let name): "“\(name)” is already on the drive. Rename the local file and try again."
        case .space: "There isn’t enough free space on the KVM for this file."
        case .unconfirmed: "The KVM hasn’t confirmed the change. Refresh before trying again."
        case .localExists: "A file with this name already exists. Choose a different folder."
        case .badLink: "Check that the HTTPS link goes directly to a file that fits on the drive. Sign-in pages and redirects aren’t supported."
        }
    }
}

enum MediaAction: Equatable {
    case mountUSB, mountDisc(MediaFile), ejectUSB, ejectDisc, remove(MediaFile)

    func allowed(on snapshot: MediaSnapshot) -> Bool {
        switch self {
        case .mountUSB: snapshot.canMountUSB
        case .mountDisc(let file):
            snapshot.canManage && snapshot.disc == false && file.isImage && file.complete &&
                MediaFile.validName(file.name) && snapshot.files.contains(file)
        case .ejectUSB: snapshot.canEject && snapshot.usb == true
        case .ejectDisc: snapshot.canEject && snapshot.disc == true
        case .remove(let file):
            snapshot.canManage && file.removable && MediaFile.validName(file.name) && snapshot.files.contains(file)
        }
    }

    func confirmed(by snapshot: MediaSnapshot) -> Bool {
        guard !snapshot.busy else { return false }
        switch self {
        case .mountUSB: return snapshot.usb == true
        case .mountDisc(let file): return snapshot.disc == true && snapshot.image == file.name && snapshot.cdrom != false && snapshot.writable != true
        case .ejectUSB: return snapshot.usb == false
        case .ejectDisc: return snapshot.disc == false
        case .remove(let file): return snapshot.hasListing && !snapshot.files.contains { $0.name == file.name }
        }
    }
}

@MainActor
final class MediaLibrary: ObservableObject, Identifiable {
    let id = UUID()
    let target: String
    private let client: GLKVMClient
    private let isCurrent: () -> Bool
    @Published private(set) var snapshot: MediaSnapshot?
    @Published private(set) var activity: String?
    @Published private(set) var fraction: Double?
    @Published private(set) var transferring = false
    @Published private(set) var error: String?
    @Published private(set) var notice: String?
    private var job: Task<Void, Never>?
    private var transferID: UUID?
    private var closed = false
    var active: Bool { !closed && isCurrent() }
    var working: Bool { activity != nil }
    var canManage: Bool { active && !working && snapshot?.canManage == true }

    init(target: String, client: GLKVMClient, isCurrent: @escaping () -> Bool) {
        self.target = target
        self.client = client
        self.isCurrent = isCurrent
    }

    func close() {
        closed = true
        job?.cancel()
    }

    func cancel() { if transferring { job?.cancel() } }

    private func check() throws {
        try Task.checkCancellation()
        guard active else { throw MediaIssue.changed }
    }

    @discardableResult
    private func read() async throws -> MediaSnapshot {
        try check()
        let latest = try MediaSnapshot(try await client.getMsdState())
        try check()
        snapshot = latest
        return latest
    }

    func refresh() {
        run("Checking drive…") { try await self.read() }
    }

    private func run(_ title: String, transfer: Bool = false, operation: @escaping () async throws -> Void) {
        guard active, !working else { return }
        error = nil
        notice = nil
        transferring = transfer
        activity = title
        job = Task {
            defer {
                activity = nil
                transferID = nil
                fraction = nil
                transferring = false
                job = nil
            }
            do {
                try check()
                try await operation()
            } catch {
                if active {
                    // A lost response can mean a completed write. Never replay it automatically.
                    self.snapshot = nil
                    if Task.isCancelled {
                        self.notice = "Transfer canceled. Refresh to see the files on the drive."
                    } else if let problem = error as? LocalizedError, let message = problem.errorDescription {
                        self.error = message
                    } else if let issue = error as? GLKVMClient.ClientError, case .httpError(let code, _) = issue {
                        self.error = "KVM request failed (HTTP \(code)). Check the device and refresh."
                    } else {
                        self.error = "Couldn’t verify the drive. Check the connection and refresh."
                    }
                }
            }
        }
    }

    func perform(_ action: MediaAction) {
        guard let before = snapshot, action.allowed(on: before) else { return }
        run("Updating drive…") {
            let current = try await self.read()
            guard current == before, action.allowed(on: current) else { throw MediaIssue.changed }
            switch action {
            case .mountUSB:
                try await self.client.msdPartitionConnect()
            case .mountDisc(let file):
                try await self.client.setMsdParams(image: file.name, cdrom: true, rw: false)
                let updated = try await self.read()
                guard updated.volume == current.volume, updated.image == file.name,
                      updated.cdrom != false, updated.writable != true, action.allowed(on: updated) else { throw MediaIssue.changed }
                try await self.client.setMsdConnected(true)
            case .ejectUSB:
                try await self.client.msdPartitionDisconnect()
            case .ejectDisc:
                try await self.client.setMsdConnected(false)
            case .remove(let file):
                try await self.client.msdRemove(image: file.name)
            }
            for delay in [0, 300, 650, 1200, 1800] {
                if delay > 0 { try await Task.sleep(for: .milliseconds(delay)) }
                if action.confirmed(by: try await self.read()) { return }
            }
            throw MediaIssue.unconfirmed
        }
    }

    private func progress(_ size: Int64) -> @Sendable (Int64) -> Void {
        let id = UUID()
        transferID = id
        fraction = 0
        return { [weak self] bytes in
            Task { @MainActor in
                guard let self, self.transferID == id, size > 0 else { return }
                let done = min(1, Double(bytes) / Double(size))
                if done == 1 || done - (self.fraction ?? 0) >= 0.005 { self.fraction = done }
            }
        }
    }

    static func directLink(_ input: String) -> URL? {
        guard let link = URLComponents(string: input.trimmingCharacters(in: .whitespacesAndNewlines)),
              link.scheme?.lowercased() == "https", link.host?.isEmpty == false,
              link.user == nil, link.password == nil, link.fragment == nil else { return nil }
        return link.url
    }

    // Public file links use a separate, ephemeral Mac download. Never send the KVM's
    // credentials to the file host or ask the device to fetch an arbitrary URL.
    func importLink(_ url: URL, name: String, configuration: URLSessionConfiguration = .ephemeral) {
        guard canManage, let before = snapshot, Self.directLink(url.absoluteString) != nil,
              MediaFile.validName(name) else { return }
        run("Fetching \(name)…", transfer: true) {
            let state = try await self.read()
            guard state.canManage, state.volume == before.volume else { throw MediaIssue.changed }
            guard !state.files.contains(where: { $0.name.caseInsensitiveCompare(name) == .orderedSame })
                else { throw MediaIssue.duplicate(name) }
            configuration.httpCookieStorage = nil
            configuration.urlCredentialStorage = nil
            configuration.urlCache = nil
            let session = URLSession(configuration: configuration)
            defer { session.invalidateAndCancel() }
            let temp: URL
            do {
                let transfer = MediaTransferDelegate({ _ in }, maximum: state.free)
                let (file, response) = try await transfer.download(URLRequest(url: url), in: session)
                temp = file
                guard (response as? HTTPURLResponse)?.statusCode == 200,
                      response.mimeType != "text/html" else {
                    try? FileManager.default.removeItem(at: file)
                    throw MediaIssue.badLink
                }
            } catch { throw MediaIssue.badLink }
            defer { try? FileManager.default.removeItem(at: temp) }
            try await self.send(temp, name: name, drive: before, title: "Uploading \(name)")
            self.notice = "File imported"
        }
    }

    private func send(_ url: URL, name: String, drive: MediaSnapshot, title: String) async throws {
        try check()
        let values = try url.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey, .isSymbolicLinkKey])
        guard values.isRegularFile == true, values.isSymbolicLink != true,
              let bytes = values.fileSize else { throw MediaIssue.unsupportedFile }
        let current = try await read()
        guard current.volume == drive.volume, current.canManage else { throw MediaIssue.changed }
        guard !current.files.contains(where: { $0.name.caseInsensitiveCompare(name) == .orderedSame })
            else { throw MediaIssue.duplicate(name) }
        if let free = current.free, bytes > free { throw MediaIssue.space }
        activity = title
        try await client.uploadMedia(file: url, name: name, size: Int64(bytes), progress: progress(Int64(bytes)))
        for delay in [0, 250, 600, 1200] {
            if delay > 0 { try await Task.sleep(for: .milliseconds(delay)) }
            let result = try await read()
            guard result.volume == drive.volume else { throw MediaIssue.changed }
            if !result.busy && result.files.contains(where: { $0.name == name && $0.size == bytes && $0.complete }) {
                return
            }
        }
        throw MediaIssue.unconfirmed
    }

    func upload(_ urls: [URL]) {
        guard canManage, !urls.isEmpty, let before = snapshot else { return }
        run("Preparing files…", transfer: true) {
            for (index, url) in urls.enumerated() {
                try self.check()
                guard url.isFileURL, MediaFile.validName(url.lastPathComponent) else { throw MediaIssue.unsupportedFile }
                let scoped = url.startAccessingSecurityScopedResource()
                defer { if scoped { url.stopAccessingSecurityScopedResource() } }
                let name = url.lastPathComponent
                let title = urls.count > 1 ? "Uploading \(index + 1) of \(urls.count) · \(name)" : "Uploading \(name)"
                try await self.send(url, name: name, drive: before, title: title)
            }
            self.notice = urls.count == 1 ? "File uploaded" : "\(urls.count) files uploaded"
        }
    }

    func download(_ file: MediaFile, to folder: URL) {
        guard canManage, let before = snapshot, file.complete, MediaFile.validName(file.name),
              folder.isFileURL, before.files.contains(file) else { return }
        run("Downloading \(file.name)", transfer: true) {
            let scoped = folder.startAccessingSecurityScopedResource()
            defer { if scoped { folder.stopAccessingSecurityScopedResource() } }
            let target = folder.appendingPathComponent(file.name, isDirectory: false)
            guard !FileManager.default.fileExists(atPath: target.path) else { throw MediaIssue.localExists }
            let current = try await self.read()
            guard current.canManage && current.volume == before.volume && current.files.contains(file)
                else { throw MediaIssue.changed }
            try await self.client.downloadMedia(name: file.name, size: file.size, destination: target,
                                                progress: self.progress(file.size))
            try self.check()
            self.notice = "Saved to \(folder.lastPathComponent)"
        }
    }
}
