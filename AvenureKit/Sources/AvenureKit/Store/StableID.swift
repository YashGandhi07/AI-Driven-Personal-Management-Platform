import CryptoKit
import Foundation

public extension UUID {
    /// The same text gives the same id on every device (a name-based UUID using SHA-256).
    init(stable text: String) {
        var b = Array(SHA256.hash(data: Data(text.utf8)).prefix(16))
        b[6] = b[6] & 0x0F | 0x80; b[8] = b[8] & 0x3F | 0x80
        self = UUID(uuid: (b[0], b[1], b[2], b[3], b[4], b[5], b[6], b[7], b[8], b[9], b[10], b[11], b[12], b[13], b[14], b[15]))
    }
}
