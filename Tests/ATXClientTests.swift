import Foundation

// Only this in-memory protocol handles requests for the fictional KVM.
private final class SimulatedBoard: URLProtocol {
    static var requests: [String] = []
    static var status = 200
    static var accept = true
    static var loseClickReply = false
    static var reportedPower = "on"

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}

    override func startLoading() {
        let url = request.url!
        precondition(url.host == "board.invalid")
        Self.requests.append("\(request.httpMethod!) \(url.path)" + (url.query.map { "?" + $0 } ?? ""))
        let response = HTTPURLResponse(url: url, statusCode: Self.status, httpVersion: nil, headerFields: nil)!
        let json: String
        if request.httpMethod == "GET" {
            precondition(request.cachePolicy == .reloadIgnoringLocalCacheData)
            json = #"{"ok":true,"result":{"power":"\#(Self.reportedPower)","enabled":true,"busy":false}}"#
        } else {
            // The console uses one click route, one parameter, no wait flag and no body.
            precondition(url.path == "/api/atx/click" && request.httpMethod == "POST")
            if Self.loseClickReply {
                client!.urlProtocol(self, didFailWithError: URLError(.timedOut))
                return
            }
            precondition(request.httpBody == nil && request.httpBodyStream == nil)
            json = Self.accept ? #"{"ok":true,"result":{}}"# : #"{"ok":false,"result":{}}"#
        }
        client!.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client!.urlProtocol(self, didLoad: Data(json.utf8))
        client!.urlProtocolDidFinishLoading(self)
    }
}

@main
struct ATXClientTests {
    @MainActor static func main() async throws {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [SimulatedBoard.self]
        let client = try GLKVMClient(host: "board.invalid", allowInsecureTLS: false, configuration: config)
        let model = ATXPower(target: "Simulated PC", read: { try await client.getAtxState() },
                             press: { try await client.performATXAction($0) }, isCurrent: { true }, pause: { _ in })
        let read = "GET /api/atx"
        await model.refresh()
        precondition(SimulatedBoard.requests == [read])
        let reset = "POST /api/atx/click?button=reset"
        let actions: [(ATXButton, String)] = [
            (.power, "POST /api/atx/click?button=power"),
            (.reset, reset),
            (.powerLong, "POST /api/atx/click?button=power_long"),
        ]
        for report in ["on", "off"] {
            SimulatedBoard.reportedPower = report
            SimulatedBoard.requests = []
            await model.refresh()
            precondition(SimulatedBoard.requests == [read] && model.buttonsEnabled)
            for (button, expected) in actions {
                SimulatedBoard.requests = []
                await model.pressConfirmed(button)
                precondition(SimulatedBoard.requests == [read, expected, read])
                precondition(model.state?.poweredOn == (report == "on"))
            }
        }

        // A lost reply can mean the board already pressed the reset switch.
        SimulatedBoard.loseClickReply = true
        SimulatedBoard.requests = []
        await model.pressConfirmed(.reset)
        await model.pressConfirmed(.reset)
        precondition(SimulatedBoard.requests == [read, reset] && model.state == nil)
        SimulatedBoard.loseClickReply = false

        // A failed reset must never trigger another reset, a power click, or a power cycle.
        SimulatedBoard.requests = []
        SimulatedBoard.status = 500
        do {
            try await client.performATXAction(.reset)
            fatalError("Server error treated as success")
        } catch ATXError.httpStatus(500) {}
        precondition(SimulatedBoard.requests == [reset])
        SimulatedBoard.status = 200
        SimulatedBoard.accept = false
        for (button, expected) in actions {
            SimulatedBoard.requests = []
            do {
                try await client.performATXAction(button)
                fatalError("Rejected command treated as success")
            } catch ATXError.rejected {}
            precondition(SimulatedBoard.requests == [expected])
        }
        print("Standard reset click, short and long power, status checks, HTTP errors and lost replies passed without retries or fallback.")
    }
}
