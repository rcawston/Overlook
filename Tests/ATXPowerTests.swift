import Foundation

/// A fake board records local values only. No session, network or live power commands.
@main
struct ATXPowerTests {
    static func decode(_ json: String) throws -> ATXState {
        try JSONDecoder().decode(ATXState.self, from: Data(json.utf8))
    }

    @MainActor static func main() async throws {
        let on = try decode(#"{"enabled":true,"busy":false,"power":"on","leds":{"power":false}}"#)
        let off = try decode(#"{"enabled":true,"busy":false,"power":"off","leds":{"power":true}}"#)
        let disabled = try decode(#"{"enabled":false,"busy":false,"power":"off"}"#)
        let busy = try decode(#"{"enabled":true,"busy":true,"power":"on"}"#)
        let unknown = try decode(#"{"enabled":true,"busy":false,"power":"unknown","leds":{"power":false}}"#)
        let led = try decode(#"{"enabled":true,"busy":false,"leds":{"power":true}}"#)
        precondition(on.poweredOn == true && off.poweredOn == false && led.poweredOn == true)
        precondition(unknown.poweredOn == nil && disabled.poweredOn == nil)
        precondition((try? decode(#"{"enabled":true}"#)) == nil)
        precondition(ATXButton.allCases.map(\.rawValue) == ["power", "reset", "power_long"])
        // A live login screen can coexist with either form of "off" in the API.
        let ledOff = try decode(#"{"enabled":true,"busy":false,"leds":{"power":false}}"#)
        let boolOff = try decode(#"{"enabled":true,"busy":false,"power":false}"#)
        for value in [on, off, ledOff, boolOff, unknown] {
            var commands: [ATXButton] = []
            let idle = ATXPower(target: "Simulated PC", read: { value },
                                press: { commands.append($0) }, isCurrent: { true }, pause: { _ in })
            precondition(!idle.buttonsEnabled)
            await idle.refresh()
            precondition(idle.buttonsEnabled && commands.isEmpty)
            for button in ATXButton.allCases { await idle.pressConfirmed(button) }
            precondition(commands == ATXButton.allCases && idle.buttonsEnabled)
        }

        var current = true
        var reading = on
        var reads = 0
        var sent: [ATXButton] = []
        var failRead = false
        var failPress = false
        var disconnectDuringRead = false
        var onPress: (() async -> Void)?
        var pauses: [Duration] = []
        var afterPause: (() -> Void)?
        let model = ATXPower(target: "Test PC", read: {
            reads += 1
            if failRead { throw ATXError.rejected }
            if disconnectDuringRead { current = false }
            return reading
        }, press: { button in
            sent.append(button)
            await onPress?()
            if failPress { throw ATXError.rejected }
        }, isCurrent: { current }, pause: { duration in
            pauses.append(duration)
            afterPause?()
        })

        await model.pressConfirmed(.reset)
        precondition(reads == 0 && sent.isEmpty)
        for value in [disabled, busy] {
            reading = value
            await model.refresh()
            for button in ATXButton.allCases {
                precondition(!model.buttonsEnabled)
                await model.pressConfirmed(button)
            }
        }
        precondition(sent.isEmpty)

        reading = on
        await model.refresh()
        precondition(model.buttonsEnabled && sent.isEmpty)
        reading = off
        await model.pressConfirmed(.power)
        precondition(sent.isEmpty && model.state == off)
        precondition(model.buttonsEnabled)

        reading = on
        await model.refresh()
        disconnectDuringRead = true
        await model.pressConfirmed(.power)
        precondition(sent.isEmpty && !model.active)
        disconnectDuringRead = false
        current = true
        failRead = true
        await model.pressConfirmed(.power)
        precondition(sent.isEmpty && model.state == nil)
        failRead = false
        await model.refresh()
        onPress = {
            precondition(!model.buttonsEnabled && model.working)
            await model.pressConfirmed(.power)
        }
        for button in ATXButton.allCases {
            await model.pressConfirmed(button)
        }
        precondition(sent == [.power, .reset, .powerLong])
        precondition(pauses == [.milliseconds(900), .milliseconds(900), .milliseconds(6700)])
        precondition(model.message?.contains("accepted") == true)
        onPress = nil
        pauses = []
        afterPause = { reading = pauses.count == 1 ? busy : off }
        await model.pressConfirmed(.power)
        precondition(pauses == [.milliseconds(900), .seconds(1)])
        precondition(sent.count == 4 && model.state == off && model.buttonsEnabled)
        afterPause = nil
        reading = on
        await model.refresh()
        failPress = true
        await model.pressConfirmed(.reset)
        await model.pressConfirmed(.reset)
        precondition(sent.count == 5 && model.state == nil && model.message?.contains("rejected") == true)
        await model.refresh()
        model.close()
        await model.pressConfirmed(.power)
        precondition(sent.count == 5 && !model.active)
        var lateReads = 0
        var live = true
        let disconnected = ATXPower(target: "Test", read: {
            lateReads += 1
            return on
        }, press: { _ in }, isCurrent: { live }, pause: { _ in live = false })
        await disconnected.refresh()
        await disconnected.pressConfirmed(.reset)
        precondition(!disconnected.active && lateReads == 2)

        var attempts = 0
        let lost = ATXPower(target: "Test", read: { on }, press: { _ in
            attempts += 1
            throw URLError(.timedOut)
        }, isCurrent: { true })
        await lost.refresh()
        await lost.pressConfirmed(.reset)
        await lost.pressConfirmed(.reset)
        precondition(attempts == 1 && lost.state == nil && lost.message?.contains("No confirmation") == true)

        print("ATX controls passed for on, off, LED-only and unknown readings. Busy, unavailable, stale and duplicate requests stayed blocked.")
    }
}
