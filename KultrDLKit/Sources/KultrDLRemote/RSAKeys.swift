import Foundation
import KultrDLCore
import NIOCore
import NIOSSH
import Security

/**
 * RSA keys that sign with SHA-512 ("rsa-sha2-512", RFC 8332). Citadel's own
 * RSA keys sign with SHA-1, which OpenSSH has refused since 8.8 (2021).
 *
 * NIOSSH writes one name for both the signature's algorithm and the key's
 * type, so the key is sent as "rsa-sha2-512" where the RFC has "ssh-rsa".
 * OpenSSH reads either name as an RSA key; the live check signs in to a
 * real one. A server that is stricter still gets the older form after this
 * one (see SSHKeys.rsa) and then the password.
 */
enum ModernRSA {
    static let algorithm = "rsa-sha2-512"

    struct PublicKey: NIOSSHPublicKeyProtocol {
        static let publicKeyPrefix = ModernRSA.algorithm

        let e: [UInt8]
        let n: [UInt8]

        var rawRepresentation: Data {
            var out = SSHWriter()
            out.mpint(e)
            out.mpint(n)
            return Data(out.bytes)
        }

        /** KultrDL only signs in; it never checks someone else's signature with this key. */
        func isValidSignature<D: DataProtocol>(_ signature: NIOSSHSignatureProtocol, for data: D) -> Bool { false }

        func write(to buffer: inout ByteBuffer) -> Int { buffer.writeBytes(rawRepresentation) }

        static func read(from buffer: inout ByteBuffer) throws -> PublicKey {
            throw RemoteError("The RSA key couldn't be read.")
        }
    }

    struct Signature: NIOSSHSignatureProtocol {
        static let signaturePrefix = ModernRSA.algorithm

        let rawRepresentation: Data

        func write(to buffer: inout ByteBuffer) -> Int {
            buffer.writeInteger(UInt32(rawRepresentation.count)) + buffer.writeBytes(rawRepresentation)
        }

        static func read(from buffer: inout ByteBuffer) throws -> Signature {
            throw RemoteError("The RSA signature couldn't be read.")
        }
    }

    final class PrivateKey: NIOSSHPrivateKeyProtocol, @unchecked Sendable {
        static let keyPrefix = ModernRSA.algorithm

        private let key: SecKey
        private let half: PublicKey

        var publicKey: NIOSSHPublicKeyProtocol { half }

        /** From the numbers every key format holds. */
        init(n: [UInt8], e: [UInt8], d: [UInt8], p: [UInt8], q: [UInt8], iqmp: [UInt8]) throws {
            var der = DERWriter()
            for value in [[0], n, e, d, p, q, BigNumber.remainder(d, below: p), BigNumber.remainder(d, below: q), iqmp] {
                der.integer(value)
            }
            let attributes = [kSecAttrKeyType: kSecAttrKeyTypeRSA, kSecAttrKeyClass: kSecAttrKeyClassPrivate] as CFDictionary
            guard let key = SecKeyCreateWithData(Data(der.sequence()) as CFData, attributes, nil),
                  SecKeyIsAlgorithmSupported(key, .sign, .rsaSignatureMessagePKCS1v15SHA512)
            else { throw RemoteError("The RSA key couldn't be read.") }
            self.key = key
            half = PublicKey(e: e, n: n)
        }

        func signature<D: DataProtocol>(for data: D) throws -> NIOSSHSignatureProtocol {
            guard let signed = SecKeyCreateSignature(key, .rsaSignatureMessagePKCS1v15SHA512, Data(data) as CFData, nil) else {
                throw RemoteError("The RSA key couldn't sign in.")
            }
            return Signature(rawRepresentation: signed as Data)
        }
    }
}

/** The little arithmetic an RSA key needs that OpenSSH and PuTTY files leave out. */
enum BigNumber {
    /** [value] modulo ([prime] − 1), both big-endian: the exponents PKCS#1 keeps beside the primes. */
    static func remainder(_ value: [UInt8], below prime: [UInt8]) -> [UInt8] {
        // Little-endian 32-bit words, with one to spare for the shift.
        var m = words(prime)
        guard let low = m.firstIndex(where: { $0 != 0 }) else { return [0] }
        for i in 0..<low { m[i] = .max }
        m[low] -= 1
        m.append(0)
        guard m.contains(where: { $0 != 0 }) else { return [0] }
        var r = [UInt32](repeating: 0, count: m.count)
        for byte in value {
            for bit in stride(from: 7, through: 0, by: -1) {
                var carry = UInt32(byte >> UInt8(bit)) & 1
                for i in r.indices {
                    let next = r[i] >> 31
                    r[i] = r[i] << 1 | carry
                    carry = next
                }
                if !isLess(r, m) { subtract(m, from: &r) }
            }
        }
        return r.reversed().flatMap { w in [UInt8(truncatingIfNeeded: w >> 24), UInt8(truncatingIfNeeded: w >> 16), UInt8(truncatingIfNeeded: w >> 8), UInt8(truncatingIfNeeded: w)] }
    }

    private static func words(_ bytes: [UInt8]) -> [UInt32] {
        var out: [UInt32] = []
        var end = bytes.count
        while end > 0 {
            let start = max(0, end - 4)
            out.append(bytes[start..<end].reduce(0) { $0 << 8 | UInt32($1) })
            end = start
        }
        return out
    }

    private static func isLess(_ a: [UInt32], _ b: [UInt32]) -> Bool {
        for i in a.indices.reversed() where a[i] != b[i] { return a[i] < b[i] }
        return false
    }

    private static func subtract(_ b: [UInt32], from a: inout [UInt32]) {
        var borrow: UInt64 = 0
        for i in a.indices {
            let take = UInt64(b[i]) + borrow
            let have = UInt64(a[i])
            borrow = have < take ? 1 : 0
            a[i] = UInt32(truncatingIfNeeded: have &- take)
        }
    }
}

/** Just enough DER to write a PKCS#1 key. */
struct DERWriter {
    private var body: [UInt8] = []

    mutating func integer(_ value: [UInt8]) {
        var v = Array(value.drop { $0 == 0 })
        // Positive numbers start with a zero when their top bit is set; zero itself is one zero.
        if v.isEmpty || v[0] & 0x80 != 0 { v.insert(0, at: 0) }
        body += [0x02] + Self.length(v.count) + v
    }

    func sequence() -> [UInt8] { [0x30] + Self.length(body.count) + body }

    private static func length(_ count: Int) -> [UInt8] {
        if count < 0x80 { return [UInt8(count)] }
        var bytes: [UInt8] = []
        var rest = count
        while rest > 0 {
            bytes.insert(UInt8(rest & 0xFF), at: 0)
            rest >>= 8
        }
        return [0x80 | UInt8(bytes.count)] + bytes
    }
}
