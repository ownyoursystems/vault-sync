import CryptoKit
import Foundation
import Security

/// Challenge-response proof of the pairing secret. The secret and the auth key never cross the wire.
public enum LinkAuth {
    public static let version = 2
    public static let oldVersionText = "This Mac and this phone use different link versions. Pair again."

    public static func authKey(secret: Data) -> Data {
        Data(HMAC<SHA256>.authenticationCode(for: Data("vault-link auth v2".utf8), using: SymmetricKey(data: secret)))
    }

    public static func keyId(_ authKey: Data) -> String {
        SHA256.hash(data: authKey).prefix(16).map { String(format: "%02x", $0) }.joined()
    }

    public static func random(_ count: Int = 32) throws -> Data {
        var bytes = [UInt8](repeating: 0, count: count)
        guard SecRandomCopyBytes(kSecRandomDefault, count, &bytes) == errSecSuccess else { throw CocoaError(.fileReadUnknown) }
        return Data(bytes)
    }

    private static func message(keyId: String, clientNonce: Data, serverNonce: Data, pin: Data) -> Data {
        Data("vault-link proof v2".utf8) + hex(keyId) + clientNonce + serverNonce + pin
    }

    private static func hex(_ text: String) -> Data {
        var data = Data()
        var index = text.startIndex
        while index < text.endIndex, let next = text.index(index, offsetBy: 2, limitedBy: text.endIndex), let byte = UInt8(text[index..<next], radix: 16) {
            data.append(byte)
            index = next
        }
        return data
    }

    public static func proof(authKey: Data, keyId: String, clientNonce: Data, serverNonce: Data, pin: Data) -> Data {
        Data(HMAC<SHA256>.authenticationCode(for: message(keyId: keyId, clientNonce: clientNonce, serverNonce: serverNonce, pin: pin), using: SymmetricKey(data: authKey)))
    }

    /// Constant-time comparison.
    public static func verify(_ proof: Data, authKey: Data, keyId: String, clientNonce: Data, serverNonce: Data, pin: Data) -> Bool {
        HMAC<SHA256>.isValidAuthenticationCode(proof, authenticating: message(keyId: keyId, clientNonce: clientNonce, serverNonce: serverNonce, pin: pin), using: SymmetricKey(data: authKey))
    }
}
