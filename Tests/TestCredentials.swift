/// No standalone test may read or mutate the login Keychain.
actor TestCredentials: DeviceCredentialStoring {
    private(set) var deleted: [String] = []

    func delete(_ kind: Kind, account: String) {
        deleted.append("\(kind.rawValue) \(account)")
    }

    func read(_ kind: Kind, account: String) -> String? { preconditionFailure("Unexpected read") }
    func save(_ value: String, as kind: Kind, account: String) -> Bool { preconditionFailure("Unexpected save") }
    func accounts(of kind: Kind) -> Set<String> { preconditionFailure("Unexpected enumeration") }
}
