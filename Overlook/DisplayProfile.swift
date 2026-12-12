import Combine
import Foundation

struct DisplayProfile: Identifiable {
    let id: String
    let width: Int
    let height: Int
    let manufacturer: String
    let refreshRate: Int
    let edid: String

    var resolution: String { "\(width) × \(height)" }
    var refresh: String { "\(refreshRate) Hz" }
    var summary: String { "\(resolution) · \(refresh) · \(manufacturer)" }

    static let presets: [Self] = [
        DisplayProfile(id: "E2560x1440", width: 2560, height: 1440, manufacturer: "GLKVM", refreshRate: 60,
                       edid: "00 ff ff ff ff ff ff 00 1d 89 1c c2 8a 0e 00 00\n        08 1f 01 03 80 3c 22 78 2a 2d 71 af 4f 44 a9 27\n        0d 50 54 21 08 00 d1 c0 95 c0 95 00 81 80 81 40\n        81 c0 01 01 01 01 56 5e 00 a0 a0 a0 29 50 30 20\n        35 00 55 50 21 00 00 1e 00 00 00 ff 00 38 39 31\n        32 34 37 0a 20 20 20 20 20 20 00 00 00 fc 00 47\n        4c 4b 56 4d 0a 20 20 20 20 20 20 20 00 00 00 fd\n        00 30 4b 1e 72 1e 00 0a 20 20 20 20 20 20 01 5d\n\n        02 03 27 f0 4b 10 1f 05 14 04 13 03 12 02 11 01\n        23 09 07 07 83 01 00 00 65 03 0c 00 10 00 68 1a\n        00 00 01 01 30 4b 00 02 3a 80 18 71 38 2d 40 58\n        2c 45 00 55 50 21 00 00 1e 8c 0a d0 8a 20 e0 2d\n        10 10 3e 96 00 55 50 21 00 00 18 8c 0a d0 90 20\n        40 31 20 0c 40 55 00 55 50 21 00 00 18 f0 3c 00\n        d0 51 a0 35 50 60 88 3a 00 55 50 21 00 00 1c 00\n        00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 ae"),
        DisplayProfile(id: "E3840x2160", width: 3840, height: 2160, manufacturer: "GLKVM", refreshRate: 30,
                       edid: "00 ff ff ff ff ff ff 00 32 8d 32 31 00 88 88 88\n        20 1e 01 03 80 0c 07 78 0a 0d c9 a0 57 47 98 27\n        12 48 4c 00 00 00 01 01 01 01 01 01 01 01 01 01\n        01 01 01 01 01 01 04 74 00 30 f2 70 5a 80 b0 58\n        8a 00 00 70 f8 00 00 1e 02 3a 80 18 71 38 2d 40\n        58 2c 45 00 c4 8e 21 00 00 1e 00 00 00 fd 00 18\n        64 14 96 1e 00 0a 20 20 20 20 20 20 00 00 00 fc\n        00 4c 6f 6e 74 69 75 6d 20 73 65 6d 69 0a 01 64\n\n        02 03 1d f0 4a 01 04 10 1f 20 21 22 5d 5e 5f 23\n        09 04 01 83 01 00 00 65 03 0c 00 10 00 00 00 00\n        00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00\n        00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00\n        00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00\n        00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00\n        00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00\n        00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 ba"),
        DisplayProfile(id: "E1920x1080", width: 1920, height: 1080, manufacturer: "ASUS", refreshRate: 60,
                       edid: "00 ff ff ff ff ff ff 00 06 b3 b2 24 01 01 01 01\n        21 1e 01 03 80 35 1e 78 0e ee 91 a3 54 4c 99 26\n        0f 50 54 21 08 00 01 01 01 01 01 01 01 01 01 01\n        01 01 01 01 01 01 02 3a 80 18 71 38 2d 40 58 2c\n        45 00 13 2b 21 00 00 1e 00 00 00 ff 00 4c 38 4c\n        4d 51 53 30 37 35 33 39 32 20 00 00 00 fd 00 18\n        3c 1e 5a 1e 01 0a 20 20 20 20 20 20 00 00 00 fc\n        00 52 4f 47 20 50 47 32 34 38 51 0a 20 20 01 99\n\n        02 03 1a c1 47 90 1f 04 13 03 12 01 23 09 07 01\n        83 01 00 00 65 03 0c 00 10 00 00 00 00 00 00 00\n        00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00\n        00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00\n        00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00\n        00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00\n        00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00\n        00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 c1"),
        DisplayProfile(id: "E1920x1200", width: 1920, height: 1200, manufacturer: "Samsung", refreshRate: 60,
                       edid: "00 ff ff ff ff ff ff 00 4c a3 0b a7 01 01 01 01\n        08 1a 01 03 80 00 00 78 0a de 50 a3 54 4c 99 26\n        0f 50 54 a1 08 00 81 40 81 c0 95 00 81 80 90 40\n        b3 00 a9 40 01 01 28 3c 80 a0 70 b0 23 40 30 20\n        36 00 40 84 63 00 00 1a 9e 20 00 90 51 20 1f 30\n        48 80 36 00 40 84 63 00 00 1c 00 00 00 fd 00 17\n        55 0f 5c 11 00 0a 20 20 20 20 20 20 00 00 00 fc\n        00 45 50 53 4f 4e 20 50 4a 0a 20 20 20 20 01 15\n\n        02 03 28 f1 51 90 1f 20 22 05 14 04 13 03 02 12\n        11 07 06 16 15 01 23 09 07 07 83 01 00 00 66 03\n        0c 00 20 00 80 e2 00 fb 02 3a 80 18 71 38 2d 40\n        58 2c 45 00 40 84 63 00 00 1e 01 1d 80 18 71 38\n        2d 40 58 2c 45 00 40 84 63 00 00 1e 66 21 56 aa\n        51 00 1e 30 46 8f 33 00 40 84 63 00 00 1e 30 2a\n        40 c8 60 84 64 30 18 50 13 00 40 84 63 00 00 1e\n        00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 80"),
        DisplayProfile(id: "E1920x1280", width: 1920, height: 1280, manufacturer: "AUO", refreshRate: 60,
                       edid: "00 ff ff ff ff ff ff 00 06 af 8d 93 00 00 00 00\n        0f 20 01 04 a5 1a 11 78 03 24 45 9b 53 4c 8e 27\n        16 50 54 00 00 00 01 01 01 01 01 01 01 01 01 01\n        01 01 01 01 01 01 62 3e 80 64 70 00 26 50 28 10\n        66 00 05 ae 10 00 00 18 00 00 00 fd 00 30 3c 50\n        50 10 00 00 00 00 00 00 00 20 00 00 00 fe 00 47\n        31 32 34 55 41 4e 30 31 2e 30 00 00 00 00 00 fe\n        00 52 51 39 33 48 32 46 57 37 44 33 34 00 00 ef"),
        DisplayProfile(id: "E2560x1440VS", width: 2560, height: 1440, manufacturer: "ViewSonic", refreshRate: 60,
                       edid: "00 ff ff ff ff ff ff 00 5a 63 34 2f ea 50 00 00\n        24 1e 01 03 80 35 1e 78 2e ff d5 a9 53 45 a0 25\n        0d 50 54 bf ef 80 d1 c0 b3 00 a9 40 a9 c0 95 00\n        90 40 81 80 81 c0 56 5e 00 a0 a0 a0 29 50 30 20\n        35 00 0f 28 21 00 00 1a 00 00 00 fd 00 32 4c 1e\n        53 1e 00 0a 20 20 20 20 20 20 00 00 00 fc 00 56\n        58 32 34 37 38 2d 32 0a 20 20 20 20 00 00 00 ff\n        00 55 59 4c 32 30 33 36 32 30 37 31 34 0a 01 ea\n\n        02 03 24 f1 4f 90 05 04 03 02 07 12 13 14 16 1f\n        20 21 22 01 23 09 7f 07 83 01 00 00 67 03 0c 00\n        10 00 20 40 02 3a 80 18 71 38 2d 40 58 2c 45 00\n        0f 28 21 00 00 1e 01 1d 80 18 71 1c 16 20 58 2c\n        25 00 0f 28 21 00 00 9e 01 1d 00 72 51 d0 1e 20\n        6e 28 55 00 0f 28 21 00 00 1e 02 3a 80 d0 72 38\n        2d 40 10 2c 45 80 0f 28 21 00 00 1e 01 1d 80 d0\n        72 1c 16 20 10 2c 25 80 0f 28 21 00 00 9e 00 50"),
        DisplayProfile(id: "E1600x1200", width: 1600, height: 1200, manufacturer: "Wacom", refreshRate: 60,
                       edid: "00 ff ff ff ff ff ff 00 5c 23 14 10 76 01 00 00\n        21 12 01 03 81 2c 21 78 aa a5 d5 a6 54 4a 9c 23\n        14 50 54 bf ef 00 31 59 45 59 61 59 81 80 81 99\n        a9 40 01 01 01 01 48 3f 40 30 62 b0 32 40 40 c0\n        13 00 b0 44 11 00 00 1e 00 00 00 fd 00 38 55 1f\n        5c 11 00 0a 20 20 20 20 20 20 00 00 00 ff 00 38\n        48 43 30 30 30 33 37 34 20 20 20 20 00 00 00 fc\n        00 43 69 6e 74 69 71 32 31 55 58 0a 20 20 00 39"),
        DisplayProfile(id: "E2560x1664AOC", width: 2560, height: 1664, manufacturer: "AOC", refreshRate: 50,
                       edid: "00 ff ff ff ff ff ff 00 05 e3 77 25 24 00 00 00\n        01 1e 01 04 a5 37 1f 78 3a 44 55 a9 55 4d 9d 26\n        0f 50 54 21 08 00 d1 c0 b3 00 95 00 81 80 81 40\n        81 c0 01 01 01 01 6e 5a 00 a0 a0 80 28 60 30 20\n        3a 00 29 37 21 00 00 1e 00 00 00 fd 00 1e 3c 1e\n        63 1e 00 0a 20 20 20 20 20 20 00 00 00 fc 00 47\n        4c 4b 56 4d 0a 20 20 20 20 20 20 20 00 00 00 ff\n        00 41 48 4c 4c 31 39 41 30 30 30 30 33 36 01 d5\n        02 03 1e f1 4b 01 03 05 14 04 13 1f 12 02 11 90\n        23 09 07 07 83 01 00 00 65 03 0c 00 10 00 02 3a\n        80 18 71 38 2d 40 58 2c 45 00 29 37 21 00 00 1e\n        01 1d 00 72 51 d0 1e 20 6e 28 55 00 29 37 21 00\n        00 1e 8c 0a d0 8a 20 e0 2d 10 10 3e 96 00 29 37\n        21 00 00 18 8c 0a d0 90 20 40 31 20 0c 40 55 00\n        29 37 21 00 00 18 f0 3c 00 d0 51 a0 35 50 60 88\n        3a 00 29 37 21 00 00 1c 00 00 00 00 00 00 00 d0\n        "),
        DisplayProfile(id: "E2560x1600LTM", width: 2560, height: 1600, manufacturer: "LTM", refreshRate: 50,
                       edid: "00 ff ff ff ff ff ff 00 32 8d 32 31 00 88 88 88\n        20 1e 01 03 80 0c 07 78 0a 0d c9 a0 57 47 98 27\n        12 48 4c 00 00 00 01 01 01 01 01 01 01 01 01 01\n        01 01 01 01 01 01 03 57 00 a0 a0 40 26 60 30 20\n        36 00 00 40 a6 00 00 1e 02 3a 80 18 71 38 2d 40\n        58 2c 45 00 c4 8e 21 00 00 1e 00 00 00 fd 00 18\n        64 14 96 1e 00 0a 20 20 20 20 20 20 00 00 00 fc\n        00 41 53 55 53 0a 20 20 20 20 20 20 20 20 01 f0\n        02 03 1d f0 4a 01 04 10 1f 20 21 22 5d 5e 5f 23\n        09 04 01 83 01 00 00 65 03 0c 00 10 00 00 00 00\n        00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00\n        00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00\n        00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00\n        00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00\n        00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00\n        00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 ba\n        "),
        DisplayProfile(id: "E3440x1440AOC", width: 3440, height: 1440, manufacturer: "AOC", refreshRate: 50,
                       edid: "00 ff ff ff ff ff ff 00 05 e3 25 35 01 01 01 01\n        00 1a 01 03 80 52 23 78 0e ee 91 a3 54 4c 99 26\n        0f 50 54 21 08 00 01 01 01 01 01 01 01 01 01 01\n        01 01 01 01 01 01 9d 67 70 a0 d0 a0 22 50 30 20\n        3a 00 33 5a 31 00 00 1a 00 00 00 ff 00 0a 20 20\n        20 20 20 20 20 20 20 20 20 20 00 00 00 fd 00 18\n        3c 1e 8c 1e 01 0a 20 20 20 20 20 20 00 00 00 fc\n        00 41 47 33 35 32 55 43 47 0a 20 20 20 20 01 6d\n\n        02 03 1a c1 47 90 1f 04 13 03 12 01 23 09 07 01\n        83 01 00 00 65 03 0c 00 10 00 00 00 00 00 00 00\n        00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00\n        00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00\n        00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00\n        00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00\n        00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00\n        00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 c1\n        "),
        DisplayProfile(id: "E2560x1080AOC", width: 2560, height: 1080, manufacturer: "AOC", refreshRate: 60,
                       edid: "00 ff ff ff ff ff ff 00 05 e3 63 29 4b 01 00 00\n        0a 17 01 03 80 43 1c 78 2a ca 95 a6 55 4e a1 26\n        0f 50 54 bf ef 00 d1 c0 b3 00 95 00 81 80 81 40\n        81 c0 01 01 01 01 cd 46 00 a0 a0 38 1f 40 30 20\n        3a 00 a1 1c 21 00 00 1a 02 3a 80 18 71 38 2d 40\n        58 2c 45 00 a1 1c 21 00 00 1e 00 00 00 fd 00 32\n        4c 1e 63 1e 00 0a 20 20 20 20 20 20 00 00 00 fc\n        00 32 39 36 33 0a 20 20 20 20 20 20 20 20 01 16\n\n        02 03 1f f1 4c 05 14 10 1f 04 13 03 12 02 11 01\n        22 23 09 07 01 83 01 00 00 65 03 0c 00 10 00 02\n        3a 80 18 71 38 2d 40 58 2c 45 00 a1 1c 21 00 00\n        1e 01 1d 00 72 51 d0 1e 20 6e 28 55 00 a1 1c 21\n        00 00 1e 8c 0a d0 8a 20 e0 2d 10 10 3e 96 00 a1\n        1c 21 00 00 18 8c 0a d0 90 20 40 31 20 0c 40 55\n        00 a1 1c 21 00 00 18 00 00 00 00 00 00 00 00 00\n        00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 ef\n        "),
        DisplayProfile(id: "E1024x768AOC", width: 1024, height: 768, manufacturer: "AOC", refreshRate: 60,
                       edid: "00 ff ff ff ff ff ff 00 05 e3 22 a5 f3 2f 0e 00\n        23 12 01 03 80 1e 17 82 2a 8f 3d a4 58 4d 90 24\n        15 4f 51 bf ee 00 01 01 01 01 01 01 01 01 01 01\n        01 01 01 01 01 01 64 19 00 40 41 00 26 30 18 88\n        36 00 30 e4 10 00 00 18 00 00 00 ff 00 54 35 43\n        53 38 38 41 39 32 39 37 37 39 00 00 00 fd 00 37\n        4b 1e 3f 08 00 0a 20 20 20 20 20 20 00 00 00 fc\n        00 4c 4d 35 32 32 0a 20 20 20 20 20 20 20 01 0b\n\n        02 03 1b 61 23 09 07 07 83 01 00 00 67 03 0c 00\n        20 00 80 2d 43 90 84 02 e2 00 0f 8c 0a d0 8a 20\n        e0 2d 10 10 3e 96 00 a0 5a 00 00 00 00 00 00 00\n        00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00\n        00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00\n        00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00\n        00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00\n        00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 29\n        "),
        DisplayProfile(id: "E800x600CHR", width: 800, height: 600, manufacturer: "CHR", refreshRate: 60,
                       edid: "00 ff ff ff ff ff ff 00 0d 12 11 75 70 03 00 00\n        05 17 01 04 95 2b 1d 78 e2 80 42 ac 51 30 b4 25\n        10 50 53 00 00 00 01 01 01 01 01 01 01 01 01 01\n        01 01 01 01 01 01 f1 0e 20 e0 30 58 18 20 20 50\n        34 00 07 44 21 00 00 1c 00 00 00 00 00 00 00 00\n        00 00 00 00 00 00 00 00 00 00 00 00 00 fd 00 38\n        4c 1e 53 11 00 0a 20 20 20 20 20 20 00 00 00 fc\n        00 43 48 37 35 31 31 42 0a 20 20 20 20 20 00 12\n        ")
    ].sorted {
        if $0.width != $1.width { return $0.width > $1.width }
        if $0.height != $1.height { return $0.height > $1.height }
        return $0.manufacturer < $1.manufacturer
    }

    private static let byEDID = Dictionary(uniqueKeysWithValues: presets.map { (EDID.hex($0.edid), $0) })

    static func matching(_ raw: String) -> Self? { byEDID[EDID.hex(raw)] }

    static func summary(for raw: String) -> String {
        if let match = matching(raw) { return match.summary }
        return raw.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "No profile reported" : "Custom EDID"
    }

    func matches(_ query: String) -> Bool {
        let aliases: String
        switch (width, height) {
        case (3840, 2160): aliases = "4k uhd"
        case (2560, 1440): aliases = "qhd"
        case (1920, 1080): aliases = "full hd fhd"
        default: aliases = ""
        }
        let index = "\(width)x\(height) \(height)p \(manufacturer) \(refreshRate)hz \(aliases)".lowercased()
        let words = query.lowercased().replacingOccurrences(of: "×", with: "x").split(whereSeparator: \.isWhitespace)
        return words.allSatisfy { index.contains($0) }
    }
}

struct EDID {
    let bytes: [UInt8]

    enum Issue: LocalizedError {
        case empty, hex, length, header, extensions(Int), checksum(Int)
        var errorDescription: String? {
            switch self {
            case .empty: "Paste the hexadecimal EDID from your display."
            case .hex: "Use pairs of hexadecimal digits (00 to FF)."
            case .length: "Each EDID block must contain 128 bytes."
            case .header: "The first eight bytes must be 00 FF FF FF FF FF FF 00."
            case .extensions(let expected): "The header declares \(expected) bytes in total."
            case .checksum(let block): "Check the data in block \(block). Its checksum is invalid."
            }
        }
    }

    static func hex(_ raw: String) -> String {
        raw.lowercased().split { $0.isWhitespace || $0 == "," }
            .map { $0.hasPrefix("0x") ? $0.dropFirst(2) : $0[...] }.joined()
    }

    init(_ raw: String) throws {
        let hex = Self.hex(raw)
        guard !hex.isEmpty else { throw Issue.empty }
        guard hex.utf8.count.isMultiple(of: 2), hex.utf8.allSatisfy({ (48...57).contains($0) || (97...102).contains($0) }) else {
            throw Issue.hex
        }
        guard hex.utf8.count <= 256 * 128 * 2, hex.utf8.count.isMultiple(of: 256) else { throw Issue.length }
        var values: [UInt8] = []
        values.reserveCapacity(hex.utf8.count / 2)
        var start = hex.startIndex
        while start < hex.endIndex {
            let end = hex.index(start, offsetBy: 2)
            guard let byte = UInt8(hex[start..<end], radix: 16) else { throw Issue.hex }
            values.append(byte)
            start = end
        }
        guard values.starts(with: [0, 255, 255, 255, 255, 255, 255, 0]) else { throw Issue.header }
        let expected = 128 * (1 + Int(values[126]))
        guard values.count == expected else { throw Issue.extensions(expected) }
        for offset in stride(from: 0, to: expected, by: 128) {
            guard values[offset..<(offset + 128)].reduce(UInt8(0), &+) == 0 else {
                throw Issue.checksum(offset / 128 + 1)
            }
        }
        bytes = values
    }

    var formatted: String {
        stride(from: 0, to: bytes.count, by: 16).map { offset in
            bytes[offset..<(offset + 16)].map { String(format: "%02x", $0) }.joined(separator: " ")
        }.joined(separator: "\n")
    }
}

@MainActor
final class DisplayProfileEditor: ObservableObject, Identifiable {
    enum Mode: Hashable { case presets, custom }
    let id = UUID()
    @Published var mode: Mode = .presets
    @Published var query = ""
    @Published var selection: String?
    @Published var draft: String
    @Published private(set) var current: String
    @Published private(set) var working = false
    @Published private(set) var needsRefresh = false
    @Published private(set) var message: String?

    private let read: () async throws -> String
    private let write: (String) async throws -> Void
    private let isCurrent: () -> Bool
    private let didRead: (String) -> Void

    init(current: String, read: @escaping () async throws -> String, write: @escaping (String) async throws -> Void,
         isCurrent: @escaping () -> Bool, didRead: @escaping (String) -> Void) {
        self.current = current
        selection = DisplayProfile.matching(current)?.id
        draft = (try? EDID(current).formatted) ?? current
        self.read = read
        self.write = write
        self.isCurrent = isCurrent
        self.didRead = didRead
    }

    var activeID: String? { DisplayProfile.matching(current)?.id }
    var visibleProfiles: [DisplayProfile] {
        let matches = DisplayProfile.presets.filter { $0.matches(query) }
        guard let activeID, let active = matches.first(where: { $0.id == activeID }) else { return matches }
        return [active] + matches.filter { $0.id != activeID }
    }

    var custom: Result<EDID, Error> { Result { try EDID(draft) } }
    private var candidate: String? {
        switch mode {
        case .presets: visibleProfiles.first { $0.id == selection }?.edid
        case .custom: try? custom.get().formatted
        }
    }

    var canApply: Bool {
        guard !working, !needsRefresh, isCurrent(), let candidate else { return false }
        return EDID.hex(candidate) != EDID.hex(current)
    }

    func refresh() async {
        guard isCurrent(), !working else { return }
        working = true
        defer { working = false }
        do {
            try await readCurrent()
            if isCurrent() { message = nil }
        } catch {
            if isCurrent() { message = "Couldn’t read the active profile. \(error.localizedDescription)" }
        }
    }

    private func readCurrent() async throws {
        let reported = try await read()
        guard isCurrent() else { throw CancellationError() }
        current = reported
        didRead(reported)
        needsRefresh = false
    }

    // Only the Apply button calls this. Browsing and editing work entirely on the Mac.
    func apply() async -> Bool {
        guard canApply, let candidate else { return false }
        working = true
        message = nil
        defer { working = false }
        var writeError: Error?
        do { try await write(candidate) } catch { writeError = error }
        guard isCurrent() else { return false }
        do {
            try await readCurrent()
        } catch {
            guard isCurrent() else { return false }
            needsRefresh = true
            message = "Couldn’t verify which profile is active. Refresh to check the KVM."
            return false
        }
        if EDID.hex(current) == EDID.hex(candidate) { return true }
        message = writeError.map { "Couldn’t apply this profile. \($0.localizedDescription)" }
            ?? "The KVM still reports a different profile."
        return false
    }
}
