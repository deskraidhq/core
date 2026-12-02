import Darwin
import DeskRaidHelperCore
import Foundation

/// The rendezvous between the app and the helper: a unix socket in the application-group
/// container, one JSON object per line (see `HelperRequest`/`HelperReply`/`HelperEvent`).
///
/// The group is the address and the sandbox is the boundary. S0.2 measured that a sandboxed
/// process cannot obtain a peer's code object (`SecCodeCopyGuestWithAttributes` fails with status
/// 100001 from either side, `proc_pidpath` is refused), so nothing here attempts a peer signature
/// check: whoever reaches the socket receives reduced strokes and counted batches, which is the
/// same class of data a local process could obtain by asking the user for its own Input Monitoring
/// grant.
nonisolated final class HelperChannel: @unchecked Sendable {

    struct Failure: Error, CustomStringConvertible {
        let description: String
    }

    /// The group the app and the helper share. It is the S0.2 spike's group on purpose: the
    /// entitlement already exists on this team, so a development build needs no new provisioning.
    /// #68 owns the final set (and the CI gate that polices it).
    static let applicationGroup = "9FMWXUVHRW.app.deskraid"

    let socketPath: String

    private let session: HelperSession
    /// One lock for the client set, for every write, and therefore for the order a client sees:
    /// a reply and a broadcast can never interleave inside one line.
    private let lock = NSLock()
    private var clients: Set<Int32> = []
    private var server: Int32 = -1

    init(session: HelperSession) throws {
        guard let container = FileManager.default
            .containerURL(forSecurityApplicationGroupIdentifier: Self.applicationGroup) else {
            throw Failure(description: "no app-group container for \(Self.applicationGroup): "
                          + "the bundle is missing its application-groups entitlement")
        }
        self.session = session
        self.socketPath = container.appendingPathComponent("helper.sock").path
    }

    /// Binds the socket and starts accepting. A helper that finds a live listener already on the
    /// path refuses to start rather than taking the address over; a socket file left by a helper
    /// that died is removed, because a dead peer cannot be a peer.
    func start() throws {
        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else { throw Failure(description: "socket(): errno \(errno)") }
        guard socketPath.utf8.count < 104 else {
            close(fd)
            throw Failure(description: "socket path too long for sun_path: \(socketPath)")
        }

        if bindSocket(fd, to: socketPath) != 0 {
            let reason = errno
            if reason == EADDRINUSE {
                if isListening(on: socketPath) {
                    close(fd)
                    throw Failure(description: "another helper is already listening on \(socketPath)")
                }
                unlink(socketPath)   // stale: no one is listening behind that file
            }
            guard bindSocket(fd, to: socketPath) == 0 else {
                let reason = errno
                close(fd)
                throw Failure(description: "bind(\(socketPath)): errno \(reason)")
            }
        }
        guard listen(fd, 8) == 0 else {
            let reason = errno
            close(fd)
            throw Failure(description: "listen(\(socketPath)): errno \(reason)")
        }
        server = fd
        Thread.detachNewThread { [self] in acceptLoop() }
    }

    /// Pushes the current status to every connected client, unasked: the tap starting after a late
    /// grant is news the app is waiting for.
    func broadcastStatus() {
        let line = session.handle(.status).line
        lock.lock()
        defer { lock.unlock() }
        for client in clients { sendLine(line, to: client) }
    }

    /// Pushes events to every connected client. Called from the tap's thread, and from nowhere that
    /// may assume the main queue is free.
    func broadcast(_ events: [HelperEvent]) {
        guard !events.isEmpty else { return }
        lock.lock()
        defer { lock.unlock() }
        for event in events {
            let line = event.line
            for client in clients { sendLine(line, to: client) }
        }
    }

    private func acceptLoop() {
        while true {
            let client = accept(server, nil, nil)
            guard client >= 0 else {
                // A refused accept is not worth spinning on: the usual cause is a descriptor
                // shortage, which clears when the storm does.
                Thread.sleep(forTimeInterval: 0.05)
                continue
            }
            // A client that goes away mid-reply must not raise SIGPIPE and take the helper with it,
            // and a client that stops reading must not block the tap thread indefinitely on a
            // full send buffer: the taps re-enable themselves after a timeout, so one stalled peer
            // is a lost connection rather than a stalled keyboard.
            var on: Int32 = 1
            setsockopt(client, SOL_SOCKET, SO_NOSIGPIPE, &on, socklen_t(MemoryLayout<Int32>.size))
            var sendTimeout = timeval(tv_sec: 2, tv_usec: 0)
            setsockopt(client, SOL_SOCKET, SO_SNDTIMEO, &sendTimeout,
                       socklen_t(MemoryLayout<timeval>.size))
            lock.lock()
            clients.insert(client)
            lock.unlock()
            Thread.detachNewThread { [self] in serve(client) }
        }
    }

    /// One client, from the greeting to the last line. Blocking, on its own thread: the protocol is
    /// a handful of requests, and nothing else in the helper waits on this thread.
    private func serve(_ client: Int32) {
        session.connect()
        // On connect the helper reports `status` unasked, so the client's first line is the state it
        // just joined — which is never `paused`: a client asking is a client connected.
        write(session.handle(.status).line, to: client)

        var buffer = [UInt8](repeating: 0, count: 4096)
        var pending: [UInt8] = []
        while true {
            let count = recv(client, &buffer, buffer.count, 0)
            if count <= 0 { break }
            pending.append(contentsOf: buffer[0..<count])
            // A line this protocol could send is a few dozen bytes; anything near the cap is not a
            // request, and growing the buffer for it is not the helper's job.
            if pending.count > 64 * 1024 { break }
            while let newline = pending.firstIndex(of: 0x0A) {
                let line = String(decoding: pending[pending.startIndex..<newline], as: UTF8.self)
                pending.removeSubrange(pending.startIndex...newline)
                let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
                if trimmed.isEmpty { continue }
                let reply = HelperRequest(line: trimmed).map { session.handle($0) }
                    ?? .failure("not one of the four requests")
                write(reply.line, to: client)
            }
        }
        lock.lock()
        clients.remove(client)
        lock.unlock()
        close(client)
        session.disconnect()
    }

    private func write(_ line: String, to client: Int32) {
        lock.lock()
        defer { lock.unlock() }
        sendLine(line, to: client)
    }

    /// The write itself, with the lock held by the caller so a broadcast writes to many clients
    /// under one acquisition.
    private func sendLine(_ line: String, to client: Int32) {
        let bytes = Array((line + "\n").utf8)
        var offset = 0
        while offset < bytes.count {
            let written = bytes[offset...].withUnsafeBytes { raw in
                Darwin.send(client, raw.baseAddress, raw.count, 0)
            }
            // A closed socket answers EPIPE (no SIGPIPE: SO_NOSIGPIPE); its read loop sees the same
            // close and drops the client.
            if written <= 0 { return }
            offset += written
        }
    }

    private func isListening(on path: String) -> Bool {
        let probe = socket(AF_UNIX, SOCK_STREAM, 0)
        guard probe >= 0 else { return false }
        defer { close(probe) }
        var address = socketAddress(for: path)
        return withUnsafePointer(to: &address) { pointer in
            pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) { sockaddrPointer in
                Darwin.connect(probe, sockaddrPointer, socklen_t(MemoryLayout<sockaddr_un>.size))
            }
        } == 0
    }

    private func bindSocket(_ fd: Int32, to path: String) -> Int32 {
        var address = socketAddress(for: path)
        return withUnsafePointer(to: &address) { pointer in
            pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) { sockaddrPointer in
                Darwin.bind(fd, sockaddrPointer, socklen_t(MemoryLayout<sockaddr_un>.size))
            }
        }
    }

    private func socketAddress(for path: String) -> sockaddr_un {
        var address = sockaddr_un()
        address.sun_family = sa_family_t(AF_UNIX)
        _ = withUnsafeMutableBytes(of: &address.sun_path) { raw in
            strlcpy(raw.baseAddress!.assumingMemoryBound(to: CChar.self), path, raw.count)
        }
        return address
    }
}
