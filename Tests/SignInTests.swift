import Foundation
import Network

/// Answers the session check, 2FA status check and login in memory.
private final class SimulatedLogin: URLProtocol {
    enum Reply {
        case http(Int, String)
        case failure(URLError.Code)
    }
    static var status = Reply.http(200, "")
    static var acceptsLogin = false
    static var sentPasswords: [String] = []

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}

    override func startLoading() {
        let url = request.url!
        precondition(url.host == "127.0.0.1")
        let refused = Reply.http(403, #"{"ok":false,"result":{}}"#)
        let reply: Reply
        switch url.path {
        case "/api/auth/check":
            reply = refused
        case "/api/2fa/is_enabled":
            reply = Self.status
        case "/api/auth/login":
            Self.sentPasswords.append(Self.password(in: request))
            reply = Self.acceptsLogin ? .http(200, #"{"ok":true,"result":{"token":"session"}}"#) : refused
        default:
            preconditionFailure("Unexpected request to \(url.path)")
        }
        switch reply {
        case .failure(let code):
            client!.urlProtocol(self, didFailWithError: URLError(code))
        case .http(let code, let body):
            let response = HTTPURLResponse(url: url, statusCode: code, httpVersion: nil, headerFields: nil)!
            client!.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client!.urlProtocol(self, didLoad: Data(body.utf8))
            client!.urlProtocolDidFinishLoading(self)
        }
    }

    /// URLSession hands the form over as a stream.
    private static func password(in request: URLRequest) -> String {
        let stream = request.httpBodyStream!
        stream.open()
        defer { stream.close() }
        var data = Data()
        var buffer = [UInt8](repeating: 0, count: 1024)
        while case let count = stream.read(&buffer, maxLength: buffer.count), count > 0 { data.append(contentsOf: buffer[..<count]) }
        let form = String(decoding: data, as: UTF8.self)
        return form.components(separatedBy: "name=\"passwd\"\r\n\r\n")[1].components(separatedBy: "\r\n")[0]
    }
}

/// Holds credentials in memory. No standalone test may touch the login Keychain.
private actor MemoryCredentials: DeviceCredentialStoring {
    private var items: [String: String] = [:]
    func read(_ kind: Kind, account: String) -> String? { items["\(kind.rawValue) \(account)"] }
    func save(_ value: String, as kind: Kind, account: String) -> Bool { items["\(kind.rawValue) \(account)"] = value; return true }
    func delete(_ kind: Kind, account: String) { items["\(kind.rawValue) \(account)"] = nil }
    func accounts(of kind: Kind) -> Set<String> { [] }
}

@main
struct SignInTests {
    @MainActor static func main() async throws {
        let timeout = Task {
            try await Task.sleep(for: .seconds(30))
            fatalError("Timed out waiting for a simulated sign-in")
        }
        defer { timeout.cancel() }
        let suite = "Overlook.SignIn.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }

        // Connecting first checks that the port accepts TCP connections.
        let parameters = NWParameters.tcp
        parameters.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: .any)
        let listener = try NWListener(using: parameters)
        listener.newConnectionHandler = { $0.cancel() }
        let port = await withCheckedContinuation { continuation in
            listener.stateUpdateHandler = { state in
                switch state {
                case .ready: continuation.resume(returning: Int(listener.port!.rawValue))
                case .failed(let error): fatalError("No local port: \(error)")
                default: break
                }
            }
            listener.start(queue: .main)
        }
        defer { listener.cancel() }

        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [SimulatedLogin.self]
        let manager = KVMDeviceManager(deviceDefaults: defaults, credentials: MemoryCredentials(), clientConfiguration: config)
        let device = manager.saveManualDevice(host: "127.0.0.1", port: port)

        let on = SimulatedLogin.Reply.http(200, #"{"ok":true,"result":{"enabled":true}}"#)
        let off = SimulatedLogin.Reply.http(200, #"{"ok":true,"result":{"enabled":false}}"#)
        let unsupported = SimulatedLogin.Reply.http(404, "")

        func connect(_ status: SimulatedLogin.Reply, accepts: Bool, password: String? = "secret",
                     code: String? = nil, remember: Bool? = nil) async throws {
            SimulatedLogin.status = status
            SimulatedLogin.acceptsLogin = accepts
            SimulatedLogin.sentPasswords = []
            let attempt = manager.beginConnectionAttempt()!
            defer { manager.endConnectionAttempt(attempt) }
            _ = try await manager.connectToDevice(device, attempt: attempt, password: password,
                                                  twoFactorCode: code, rememberPassword: remember)
            manager.disconnectFromDevice()
        }
        func rememberPassword() async throws {
            // The code follows the password, and only the password is saved.
            try await connect(on, accepts: true, code: "123 456", remember: true)
            precondition(SimulatedLogin.sentPasswords == ["secret123456"])
            let saved = await manager.savedPassword(for: device)
            precondition(saved == "secret")
        }
        func expect(_ expected: KVMError, _ status: SimulatedLogin.Reply, password: String? = "secret",
                    code: String? = nil, sent: [String], keepsPassword: Bool = true) async throws {
            do {
                try await connect(status, accepts: false, password: password, code: code, remember: true)
                preconditionFailure("Connected without a login")
            } catch let error as KVMError {
                precondition(error == expected, "\(error) instead of \(expected) after \(status)")
            }
            precondition(SimulatedLogin.sentPasswords == sent, "Sent \(SimulatedLogin.sentPasswords) after \(status)")
            let saved = await manager.savedPassword(for: device)
            precondition(saved == (keepsPassword ? "secret" : nil), "Saved password after \(status)")
        }

        // Without a password or a required code there is nothing to send yet.
        try await rememberPassword()
        try await expect(.twoFactorCodeRequired, on, password: nil, sent: [])
        try await expect(.twoFactorCodeRequired, on, sent: [])
        try await expect(.authenticationFailed, off, password: nil, sent: [])

        // An expired code is refused like a wrong password, but the saved password may be right.
        try await expect(.twoFactorLoginRejected, on, code: "123456", sent: ["secret123456"])

        // 2FA is reported on, then the check fails once the code is entered. The code must
        // still be sent, and the refused login must not cost the saved password.
        let failed: [SimulatedLogin.Reply] = [
            .http(400, ""), .http(401, ""), .http(403, ""), .http(429, ""), .http(500, ""), .http(502, "<html>"),
            .http(200, #"{"ok":tr"#), .http(200, #"{"ok":true,"result":{}}"#),
            .http(200, #"{"ok":false,"result":{"enabled":false}}"#),
        ]
        for status in failed {
            try await expect(.twoFactorCodeRequired, on, sent: [])
            try await expect(.twoFactorLoginRejected, status, code: "123456", sent: ["secret123456"])
            try await expect(.twoFactorLoginRejected, status, sent: ["secret"])
            try await connect(status, accepts: true)
        }

        // With no answer at all the password is not sent.
        do {
            try await connect(.failure(.timedOut), accepts: false, code: "123456")
            preconditionFailure("Connected without an answer")
        } catch let error as URLError {
            precondition(error.code == .timedOut && SimulatedLogin.sentPasswords.isEmpty)
        }
        let kept = await manager.savedPassword(for: device)
        precondition(kept == "secret")

        // Only a password refused with 2FA known to be off is wrong.
        for status in [off, unsupported] {
            try await rememberPassword()
            try await expect(.passwordRejected, status, code: "123456", sent: ["secret"], keepsPassword: false)
        }
        print("2FA codes, expired codes, failed status checks and saved passwords passed.")
    }
}
