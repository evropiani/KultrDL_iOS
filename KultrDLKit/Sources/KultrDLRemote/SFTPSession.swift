import Citadel
import Crypto
import Foundation
import KultrDLCore
import NIOCore
import NIOSSH

/**
 * Trusts the pinned key, or — when nothing is pinned yet — the first key
 * the server shows, which the caller then saves (as OpenSSH's "accept-new"
 * does). A different key stops the connection before any password is sent.
 */
final class PinnedHostKey: NIOSSHClientServerAuthenticationDelegate, @unchecked Sendable {
    let pin: String?
    private let lock = NSLock()
    private var _seen: String?

    init(pin: String?) {
        self.pin = pin
    }

    var seen: String? {
        lock.lock()
        defer { lock.unlock() }
        return _seen
    }

    static func fingerprint(_ key: NIOSSHPublicKey) -> String {
        let text = String(openSSHPublicKey: key)
        let base64 = text.split(separator: " ").dropFirst().first.map(String.init) ?? ""
        return sshFingerprint(Data(base64Encoded: base64) ?? Data(text.utf8))
    }

    func validateHostKey(hostKey: NIOSSHPublicKey, validationCompletePromise: EventLoopPromise<Void>) {
        let fp = Self.fingerprint(hostKey)
        lock.lock()
        _seen = fp
        lock.unlock()
        if pin == nil || pin == fp {
            validationCompletePromise.succeed(())
        } else {
            validationCompletePromise.fail(UntrustedServerError(.keyChanged, fingerprint: fp))
        }
    }
}

/** Offers the key first (when there is one), then the password. */
final class Credentials: NIOSSHClientUserAuthenticationDelegate, @unchecked Sendable {
    private let username: String
    private var offers: [NIOSSHUserAuthenticationOffer.Offer]
    private let lock = NSLock()

    init(username: String, keys: [NIOSSHPrivateKey], password: String) {
        self.username = username
        var list: [NIOSSHUserAuthenticationOffer.Offer] = keys.map { .privateKey(.init(privateKey: $0)) }
        if !password.isEmpty { list.append(.password(.init(password: password))) }
        offers = list
    }

    func nextAuthenticationType(
        availableMethods: NIOSSHAvailableUserAuthenticationMethods,
        nextChallengePromise: EventLoopPromise<NIOSSHUserAuthenticationOffer?>
    ) {
        lock.lock()
        defer { lock.unlock() }
        while !offers.isEmpty {
            let offer = offers.removeFirst()
            switch offer {
            case .privateKey where availableMethods.contains(.publicKey),
                 .password where availableMethods.contains(.password):
                nextChallengePromise.succeed(NIOSSHUserAuthenticationOffer(username: username, serviceName: "", offer: offer))
                return
            default:
                continue
            }
        }
        nextChallengePromise.fail(RemoteError("The server didn't accept the username, password or key."))
    }
}

/** SFTP through Citadel (SwiftNIO SSH). */
final class SFTPSession: RemoteSession, @unchecked Sendable {
    let home: String
    let newPin: String?
    private let client: SSHClient
    private let sftp: SFTPClient
    /** Whether this server renames files for us (see canRename); nil until the first upload. */
    private var renames: Bool?

    private init(client: SSHClient, sftp: SFTPClient, home: String, newPin: String?) {
        self.client = client
        self.sftp = sftp
        self.home = home
        self.newPin = newPin
    }

    static func open(_ c: Connection) async throws -> SFTPSession {
        let keys: [NIOSSHPrivateKey]
        if c.privateKey.trimmed().isEmpty {
            keys = []
        } else {
            do {
                keys = try SSHKeys.parse(c.privateKey, passphrase: c.passphrase)
            } catch let error as RemoteError {
                throw error
            } catch {
                throw RemoteError("The private key couldn't be read\(c.passphrase.isEmpty ? " (does it need a passphrase?)" : " — check the passphrase") (\(error)).")
            }
        }
        let hostKeys = PinnedHostKey(pin: c.pin)
        let auth = SSHAuthenticationMethod.custom(Credentials(username: c.username, keys: keys, password: c.password))
        let client: SSHClient
        do {
            client = try await SSHClient.connect(
                host: c.host.trimmed(),
                port: c.port,
                authenticationMethod: auth,
                hostKeyValidator: .custom(hostKeys),
                reconnect: .never,
                algorithms: .all,
                connectTimeout: .seconds(Int64(max(5, c.timeout)))
            )
        } catch {
            throw explain(error, c, hostKeys)
        }
        let sftp: SFTPClient
        do {
            sftp = try await client.openSFTP()
        } catch {
            try? await client.close()
            throw RemoteError("Signed in, but the server has no SFTP. Is it an SSH server with file transfer switched on?")
        }
        let home = RemotePath.normalise((try? await sftp.getRealPath(atPath: ".")) ?? "/")
        return SFTPSession(client: client, sftp: sftp, home: home.isEmpty ? "/" : home, newPin: c.pin == nil ? hostKeys.seen : nil)
    }

    private static func explain(_ error: Error, _ c: Connection, _ keys: PinnedHostKey) -> Error {
        if let untrusted = error as? UntrustedServerError { return untrusted }
        if let pin = c.pin, let seen = keys.seen, seen != pin { return UntrustedServerError(.keyChanged, fingerprint: seen) }
        if error is RemoteError { return error }
        let text = String(describing: error)
        if let ssh = error as? SSHClientError {
            switch ssh {
            case .allAuthenticationOptionsFailed, .unsupportedPasswordAuthentication, .unsupportedPrivateKeyAuthentication:
                return RemoteError("The server didn't accept the username, password or key.")
            default:
                break
            }
        }
        if text.contains("NIOConnectionError") || text.contains("connectTimeout") || text.contains("connectionRefused") || text.contains("Connection refused") {
            return RemoteError("Nothing answered on \(c.host):\(c.port). Check the port, and that SSH is switched on.")
        }
        if text.contains("unknownHost") || text.contains("nodename nor servname") || text.contains("NXDOMAIN") {
            return RemoteError("Can't find “\(c.host)”. Check the address and that the phone is online.")
        }
        if text.contains("keyExchangeNegotiationFailure") || text.contains("NoCommonAlgorithm") || text.contains("negotiation") {
            return RemoteError("KultrDL and the server share no encryption method (\(text.prefix(120))).")
        }
        return RemoteError("SFTP: \(text.prefix(200))")
    }

    /** What the server answered when it said no. Citadel mostly throws the answer as it is, seldom wrapped. */
    private static func answer(_ error: Error) -> SFTPMessage.Status? {
        if let status = error as? SFTPMessage.Status { return status }
        if case SFTPError.errorStatus(let status) = error { return status }
        return nil
    }

    private static func isMissing(_ error: Error) -> Bool { answer(error)?.errorCode == .noSuchFile }

    private func guarded<T>(_ action: String, _ path: String, _ body: () async throws -> T) async throws -> T {
        do {
            return try await body()
        } catch {
            guard let status = Self.answer(error) else { throw error }
            switch status.errorCode {
            case .noSuchFile: throw RemoteError("“\(path)” doesn't exist on the server.")
            case .permissionDenied: throw RemoteError("The server doesn't allow KultrDL to \(action) “\(path)”.")
            default: throw RemoteError("Couldn't \(action) “\(path)”: \(status.message.isEmpty ? "error \(status.errorCode.rawValue)" : status.message)")
            }
        }
    }

    private static func isDirectory(_ attributes: SFTPFileAttributes) -> Bool {
        guard let permissions = attributes.permissions else { return false }
        return (permissions & 0o170000) == 0o040000
    }

    func list(_ path: String) async throws -> [RemoteEntry] {
        let dir = RemotePath.resolve(home, path)
        let names = try await guarded("list", dir) { try await sftp.listDirectory(atPath: dir) }
        var out: [RemoteEntry] = []
        for name in names {
            for component in name.components {
                let entryName = component.filename
                if entryName == "." || entryName == ".." { continue }
                var directory = Self.isDirectory(component.attributes)
                if !directory, let permissions = component.attributes.permissions, (permissions & 0o170000) == 0o120000 {
                    // A link to a folder is a folder here.
                    directory = (try? await isDirectory(RemotePath.join(dir, entryName))) ?? false
                }
                out.append(RemoteEntry(name: entryName, isDirectory: directory, size: Int64(component.attributes.size ?? 0)))
            }
        }
        return out.sorted { a, b in a.isDirectory != b.isDirectory ? a.isDirectory : a.name.lowercased() < b.name.lowercased() }
    }

    func isDirectory(_ path: String) async throws -> Bool {
        do {
            return Self.isDirectory(try await sftp.getAttributes(at: RemotePath.resolve(home, path)))
        } catch where Self.isMissing(error) {
            return false
        }
    }

    func makeDirectories(_ path: String) async throws {
        for dir in RemotePath.ancestors(RemotePath.resolve(home, path)) {
            if (try? await isDirectory(dir)) == true { continue }
            try await guarded("create", dir) { try await sftp.createDirectory(atPath: dir) }
        }
    }

    func upload(_ file: URL, to path: String, progress: @escaping @Sendable (Int64) -> Void) async throws {
        let target = RemotePath.resolve(home, path)
        try await guarded("write", target) { try await store(file, at: target, progress) }
    }

    private func store(_ file: URL, at target: String, _ progress: @escaping @Sendable (Int64) -> Void) async throws {
        let partial = target + ".part"
        if await canRename(in: RemotePath.parent(target)) {
            do {
                try await send(file, to: partial, progress)
                try await swapIn(
                    partial, target,
                    rename: { from, to in try await self.guarded("rename", target) { try await self.sftp.rename(at: from, to: to) } },
                    exists: { try await self.exists($0) },
                    delete: { try await self.sftp.remove(at: $0) }
                )
            } catch {
                try? await sftp.remove(at: partial)
                throw error
            }
            return
        }
        guard try await exists(target) else {
            do {
                try await send(file, to: target, progress)
            } catch {
                // Don't leave half a file behind.
                try? await sftp.remove(at: target)
                throw error
            }
            return
        }
        // This server can't rename, so the old file has to be written over. A
        // whole copy of the new one waits beside it until that has worked.
        do {
            try await send(file, to: partial, progress)
        } catch {
            try? await sftp.remove(at: partial)
            throw error
        }
        do {
            try await send(file, to: target) { _ in }
        } catch {
            throw RemoteError("The upload broke off while “\(RemotePath.name(target))” was being replaced. The new file is complete on the server as “\(RemotePath.name(partial))”.")
        }
        try? await sftp.remove(at: partial)
    }

    /** Writes the whole file at [target] and checks that all of it arrived. */
    private func send(_ file: URL, to target: String, _ progress: @escaping @Sendable (Int64) -> Void) async throws {
        let input = try FileHandle(forReadingFrom: file)
        defer { try? input.close() }
        let remote = try await guarded("write", target) {
            try await sftp.openFile(filePath: target, flags: [.write, .create, .truncate])
        }
        var offset: UInt64 = 0
        do {
            while true {
                try Task.checkCancellation()
                guard let chunk = try input.read(upToCount: 256 * 1024), !chunk.isEmpty else { break }
                try await remote.write(ByteBuffer(bytes: chunk), at: offset)
                offset += UInt64(chunk.count)
                progress(Int64(offset))
            }
            try await remote.close()
        } catch {
            try? await remote.close()
            throw error
        }
        try checkComplete(sent: Int64(offset), there: (try? await sftp.getAttributes(at: target))?.size.map { Int64($0) })
    }

    private func exists(_ path: String) async throws -> Bool {
        do {
            _ = try await sftp.getAttributes(at: path)
            return true
        } catch where Self.isMissing(error) {
            return false
        }
    }

    /**
     * Citadel's RENAME ends with a field only SFTP v5 has. OpenSSH skips it,
     * other v3 servers turn the request down, so an empty file finds out once
     * per connection, before any music is sent.
     */
    private func canRename(in folder: String) async -> Bool {
        if let renames { return renames }
        let first = RemotePath.join(folder, ".kultrdl-\(UUID().uuidString.prefix(8))")
        let second = first + "-renamed"
        guard let file = try? await sftp.openFile(filePath: first, flags: [.write, .create, .truncate]) else { return false }
        try? await file.close()
        let worked = (try? await sftp.rename(at: first, to: second)) != nil
        try? await sftp.remove(at: worked ? second : first)
        renames = worked
        return worked
    }

    func delete(_ path: String) async throws {
        let target = RemotePath.resolve(home, path)
        try await guarded("delete", target) { try await sftp.remove(at: target) }
    }

    func close() async {
        try? await sftp.close()
        try? await client.close()
    }
}

/** Opens FTP, FTPS and SFTP connections. */
public enum Remote {
    /**
     * Reads a private key as sign-in would, and names its kind ("Ed25519",
     * "ECDSA", "RSA"). Throws with a message when it can't be read or the
     * passphrase is wrong.
     */
    public static func checkKey(_ text: String, passphrase: String) throws -> String {
        let keys: [NIOSSHPrivateKey]
        do {
            keys = try SSHKeys.parse(text, passphrase: passphrase)
        } catch let error as RemoteError {
            throw error
        } catch {
            throw RemoteError("The private key couldn't be read\(passphrase.isEmpty ? " (does it need a passphrase?)" : " — check the passphrase") (\(error)).")
        }
        let type = keys.first.map { String(openSSHPublicKey: $0.publicKey).before(" ") } ?? ""
        switch type {
        case "ssh-ed25519": return "Ed25519"
        case "ssh-rsa", ModernRSA.algorithm: return "RSA"
        default: return type.hasPrefix("ecdsa") ? "ECDSA " + type.afterLast("-").uppercased() : type
        }
    }

    public static func open(_ connection: Connection) async throws -> RemoteSession {
        guard !connection.host.trimmed().isEmpty else { throw RemoteError("Enter the server's address.") }
        switch connection.serverProtocol {
        case .sftp: return try await SFTPSession.open(connection)
        default: return try await FTPSession.open(connection)
        }
    }

    /** Opens, runs [body], closes. */
    public static func use<T>(_ connection: Connection, _ body: (RemoteSession) async throws -> T) async throws -> T {
        let session = try await open(connection)
        do {
            let result = try await body(session)
            await session.close()
            return result
        } catch {
            await session.close()
            throw error
        }
    }
}
