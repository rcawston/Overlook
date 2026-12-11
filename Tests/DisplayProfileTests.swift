import Foundation

@main
struct DisplayProfileTests {
    @MainActor static func main() async throws {
        let all = DisplayProfile.presets
        precondition(all.count == 13 && Set(all.map(\.id)).count == all.count)
        for option in all {
            let payload = try EDID(option.edid)
            precondition(DisplayProfile.matching(payload.formatted.uppercased())?.id == option.id)
        }
        let samsung = all.first { $0.manufacturer == "Samsung" }!
        let ultrawide = all.first { $0.width == 3440 }!
        let repaired = all.first { $0.id == "E2560x1664AOC" }!
        let repairedPayload = try EDID(repaired.edid)
        precondition(repairedPayload.bytes.count == 256 && repairedPayload.bytes[120] == 0x30)
        precondition(samsung.summary == "1920 × 1200 · 60 Hz · Samsung")
        precondition(all.filter { $0.matches("2560 × 1440 60 Hz") }.count == 2)
        precondition(all.filter { $0.matches("sAmSuNg 1920x1200") }.map(\.id) == [samsung.id])
        precondition(all.filter { $0.matches("4K") }.count == 1)

        var active = samsung.edid
        var writes = [String]()
        var reads = 0
        var notifications = 0
        var current = true
        var readFails = false
        var accepted = true
        var replyLost = false
        var delayedWrite: CheckedContinuation<Void, Never>?
        var delay = false
        let editor = DisplayProfileEditor(current: active, read: {
            reads += 1
            if readFails { throw URLError(.timedOut) }
            return active
        }, write: { value in
            writes.append(value)
            if delay { await withCheckedContinuation { delayedWrite = $0 } }
            if accepted { active = value }
            if replyLost { throw URLError(.networkConnectionLost) }
        }, isCurrent: { current }, didRead: { _ in notifications += 1 })

        precondition(editor.visibleProfiles.first?.id == samsung.id && !editor.canApply)
        editor.query = "AOC"
        editor.selection = ultrawide.id
        precondition(editor.canApply)
        editor.query = "samsung"
        precondition(!editor.canApply)
        editor.query = "no such display"
        precondition(editor.visibleProfiles.isEmpty && !editor.canApply)
        editor.query = ""
        editor.mode = .custom
        precondition(!editor.canApply)
        editor.draft = "00 ff bad"
        precondition(!editor.canApply)
        let short = String(EDID.hex(samsung.edid).dropLast(2))
        precondition((try? EDID(short)) == nil)
        let corrupt = "10" + EDID.hex(samsung.edid).dropFirst(2)
        precondition((try? EDID(corrupt)) == nil)
        var bytes = try EDID(samsung.edid).bytes
        bytes[127] ^= 1
        precondition((try? EDID(bytes.map { String(format: "%02x", $0) }.joined())) == nil)
        editor.draft = try EDID(ultrawide.edid).formatted.uppercased()
        precondition(editor.canApply && writes.isEmpty && reads == 0)

        delay = true
        let first = Task { await editor.apply() }
        while delayedWrite == nil { await Task.yield() }
        let duplicate = await editor.apply()
        precondition(!duplicate && writes.count == 1 && editor.working)
        delayedWrite?.resume()
        let applied = await first.value
        precondition(applied && editor.activeID == ultrawide.id && reads == 1 && notifications == 1)
        precondition(!editor.canApply)
        editor.mode = .presets
        editor.selection = samsung.id
        delay = false
        accepted = false
        let mismatch = await editor.apply()
        precondition(!mismatch && editor.activeID == ultrawide.id && editor.message != nil)
        accepted = true
        replyLost = true
        let verifiedAfterLostReply = await editor.apply()
        precondition(verifiedAfterLostReply && editor.activeID == samsung.id)
        replyLost = false
        readFails = true
        editor.selection = ultrawide.id
        let uncertain = await editor.apply()
        precondition(!uncertain && editor.needsRefresh && !editor.canApply)
        let beforeRefresh = writes.count
        readFails = false
        await editor.refresh()
        precondition(editor.activeID == ultrawide.id && !editor.needsRefresh && writes.count == beforeRefresh)

        current = false
        editor.selection = samsung.id
        let stale = await editor.apply()
        precondition(!stale && writes.count == beforeRefresh)
        let custom = DisplayProfileEditor(current: "unrecognized display", read: { "" }, write: { _ in },
                                          isCurrent: { true }, didRead: { _ in })
        precondition(custom.activeID == nil && custom.selection == nil && !custom.canApply)
        print("All 13 presets validated. Filtering, drafts, one explicit write, duplicate suppression, stale sessions and read-back verification passed.")
    }
}
