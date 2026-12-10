import Foundation

/// This device's id for Recording.originDevice: a random UUID in the Keychain (this device only, after first
/// unlock, never synced). It survives a reinstall and never moves to another device or a restored backup
/// (identifierForVendor and UserDefaults do not give both).
enum DeviceID {
    private static let account = "device-id"

    static let current: String = {
        if let id = Keychain.read(account), !id.isEmpty { return id }
        let new = UUID().uuidString
        if Keychain.write(new, account) { return new }
        // The write never replaces an item it cannot read (e.g. before first unlock); use it if it is there now.
        if let id = Keychain.read(account), !id.isEmpty { return id }
        return new
    }()
}
