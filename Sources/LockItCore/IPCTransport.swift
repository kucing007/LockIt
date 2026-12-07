import Foundation
import Darwin
import os

@_silgen_name("flock")
private func bsdFlock(_ fd: Int32, _ operation: Int32) -> Int32

private func ensurePrivateDirectory(at url: URL) throws {
    let fm = FileManager.default
    if !fm.fileExists(atPath: url.path) {
        try fm.createDirectory(at: url, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
    } else {
        try? fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: url.path)
    }
}

private func makeUnixAddress(path: String) throws -> (sockaddr_un, socklen_t) {
    var addr = sockaddr_un()
    addr.sun_family = sa_family_t(AF_UNIX)
    let utf8 = Array(path.utf8)
    let maxLen = MemoryLayout.size(ofValue: addr.sun_path)
    guard utf8.count < maxLen else {
        throw IPCError.socketPathTooLong(path)
    }
    withUnsafeMutableBytes(of: &addr.sun_path) { rawBuf in
        rawBuf.initializeMemory(as: UInt8.self, repeating: 0)
        for (idx, byte) in utf8.enumerated() {
            rawBuf[idx] = byte
        }
    }
    addr.sun_len = UInt8(MemoryLayout<sockaddr_un>.size)
    return (addr, socklen_t(MemoryLayout<sockaddr_un>.size))
}

private func configureNoSigPipe(fd: Int32) {
    var one: Int32 = 1
    _ = setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &one, socklen_t(MemoryLayout<Int32>.size))
}

private func configureTimeout(fd: Int32, seconds: Int) {
    var tv = timeval(tv_sec: seconds, tv_usec: 0)
    _ = setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &tv, socklen_t(MemoryLayout<timeval>.size))
    _ = setsockopt(fd, SOL_SOCKET, SO_SNDTIMEO, &tv, socklen_t(MemoryLayout<timeval>.size))
}

private func readLineData(fd: Int32, maxBytes: Int = 512 * 1024) throws -> Data {
    var buffer = Data()
    var chunk = [UInt8](repeating: 0, count: 4096)

    while buffer.count < maxBytes {
        let bytesRead = Darwin.read(fd, &chunk, chunk.count)
        if bytesRead > 0 {
            buffer.append(chunk, count: bytesRead)
            if let newlineIdx = buffer.firstIndex(of: UInt8(ascii: "\n")) {
                return buffer.prefix(upTo: newlineIdx)
            }
        } else if bytesRead == 0 {
            break
        } else {
            let err = errno
            if err == EINTR { continue }
            throw IPCError.ioError("read failed: \(String(cString: strerror(err)))")
        }
    }
    return buffer
}

private func writeAll(fd: Int32, data: Data) throws {
    try data.withUnsafeBytes { rawBuf in
        guard let base = rawBuf.baseAddress else { return }
        var totalWritten = 0
        while totalWritten < rawBuf.count {
            let written = Darwin.write(fd, base.advanced(by: totalWritten), rawBuf.count - totalWritten)
            if written > 0 {
                totalWritten += written
            } else if written < 0 {
                let err = errno
                if err == EINTR { continue }
                throw IPCError.ioError("write failed: \(String(cString: strerror(err)))")
            } else {
                throw IPCError.ioError("socket closed during write")
            }
        }
    }
}

/// Exclusive process lock backed by `flock(fd, LOCK_EX | LOCK_NB)`.
/// Automatically released by the kernel if the owning process crashes or receives SIGKILL,
/// preventing duplicate LockItApp launches from clobbering `lockit.sock`.
public final class SingleInstanceLock: @unchecked Sendable {
    private let lockPath: String
    private let stateLock = OSAllocatedUnfairLock(initialState: Int32(-1))

    public init(lockPath: String = AppPaths.lockFilePath) {
        self.lockPath = lockPath
    }

    deinit {
        release()
    }

    public var isHeld: Bool {
        stateLock.withLock { $0 >= 0 }
    }

    @discardableResult
    public func tryAcquire() -> Bool {
        if isHeld { return true }

        let parentDir = URL(fileURLWithPath: lockPath).deletingLastPathComponent()
        try? ensurePrivateDirectory(at: parentDir)

        let fd = Darwin.open(lockPath, O_CREAT | O_RDWR | O_CLOEXEC, 0o600)
        guard fd >= 0 else {
            return false
        }

        if bsdFlock(fd, LOCK_EX | LOCK_NB) != 0 {
            _ = Darwin.close(fd)
            return false
        }

        _ = Darwin.fchmod(fd, 0o600)
        _ = Darwin.ftruncate(fd, 0)
        let pidStr = "\(ProcessInfo.processInfo.processIdentifier)\n"
        _ = pidStr.withCString { cstr in
            Darwin.pwrite(fd, cstr, strlen(cstr), 0)
        }

        let previousFD = stateLock.withLock { current -> Int32 in
            let prev = current
            current = fd
            return prev
        }
        if previousFD >= 0 && previousFD != fd {
            _ = bsdFlock(previousFD, LOCK_UN)
            _ = Darwin.close(previousFD)
        }
        return true
    }

    public func release() {
        let fdToClose = stateLock.withLock { current -> Int32 in
            let fd = current
            current = -1
            return fd
        }
        if fdToClose >= 0 {
            _ = bsdFlock(fdToClose, LOCK_UN)
            _ = Darwin.close(fdToClose)
        }
    }
}

public final class IPCServer: @unchecked Sendable {
    public typealias RequestHandler = @Sendable (IPCRequest) async -> IPCResponse

    private static let maxConcurrentClients = 32

    private let socketPath: String
    private let handler: RequestHandler
    private let queue = DispatchQueue(label: "com.fahri.LockIt.ipc.server", qos: .userInitiated)
    private let stateLock = OSAllocatedUnfairLock(initialState: ServerState())

    private struct ServerState: Sendable {
        var listenFD: Int32 = -1
        var isRunning: Bool = false
        var ownedDev: dev_t? = nil
        var ownedIno: ino_t? = nil
        var activeClients: Int = 0
    }

    public init(socketPath: String = AppPaths.socketPath, handler: @escaping RequestHandler) {
        self.socketPath = socketPath
        self.handler = handler
    }

    deinit {
        stop()
    }

    public func start() throws {
        let alreadyRunning = stateLock.withLock { $0.isRunning }
        if alreadyRunning { return }

        let parentDir = URL(fileURLWithPath: socketPath).deletingLastPathComponent()
        try ensurePrivateDirectory(at: parentDir)

        Darwin.unlink(socketPath)

        let fd = Darwin.socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else {
            throw IPCError.ioError("socket() failed: \(String(cString: strerror(errno)))")
        }
        configureNoSigPipe(fd: fd)

        var (addr, addrLen) = try makeUnixAddress(path: socketPath)
        let bindResult = withUnsafePointer(to: &addr) { ptr -> Int32 in
            ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { sockPtr in
                Darwin.bind(fd, sockPtr, addrLen)
            }
        }
        guard bindResult == 0 else {
            let err = errno
            Darwin.close(fd)
            throw IPCError.ioError("bind() failed: \(String(cString: strerror(err)))")
        }

        _ = Darwin.chmod(socketPath, 0o600)

        var st = stat()
        let statOK = Darwin.lstat(socketPath, &st) == 0
        let ownedDev: dev_t? = statOK ? st.st_dev : nil
        let ownedIno: ino_t? = statOK ? st.st_ino : nil

        guard Darwin.listen(fd, 16) == 0 else {
            let err = errno
            Darwin.close(fd)
            Darwin.unlink(socketPath)
            throw IPCError.ioError("listen() failed: \(String(cString: strerror(err)))")
        }

        stateLock.withLock { state in
            state.listenFD = fd
            state.isRunning = true
            state.ownedDev = ownedDev
            state.ownedIno = ownedIno
        }

        queue.async { [weak self] in
            self?.acceptLoop(listenFD: fd)
        }
    }

    public func stop() {
        let snapshot: (fd: Int32, dev: dev_t?, ino: ino_t?) = stateLock.withLock { state in
            guard state.isRunning || state.listenFD >= 0 else { return (-1, nil, nil) }
            let result = (state.listenFD, state.ownedDev, state.ownedIno)
            state.listenFD = -1
            state.isRunning = false
            state.ownedDev = nil
            state.ownedIno = nil
            return result
        }

        if snapshot.fd >= 0 {
            _ = Darwin.shutdown(snapshot.fd, SHUT_RDWR)
            _ = Darwin.close(snapshot.fd)
        }

        // Only unlink the socket path if its inode still matches the socket we created.
        if let ownedDev = snapshot.dev, let ownedIno = snapshot.ino {
            var currentStat = stat()
            if Darwin.lstat(socketPath, &currentStat) == 0,
               currentStat.st_dev == ownedDev,
               currentStat.st_ino == ownedIno {
                Darwin.unlink(socketPath)
            }
        }
    }

    private func acceptLoop(listenFD: Int32) {
        while true {
            let running = stateLock.withLock { $0.isRunning }
            if !running { break }

            let clientFD = Darwin.accept(listenFD, nil, nil)
            if clientFD < 0 {
                let err = errno
                if err == EINTR { continue }
                break
            }

            let admitted = stateLock.withLock { state -> Bool in
                guard state.activeClients < Self.maxConcurrentClients else { return false }
                state.activeClients += 1
                return true
            }
            guard admitted else {
                _ = Darwin.close(clientFD)
                continue
            }

            configureNoSigPipe(fd: clientFD)
            configureTimeout(fd: clientFD, seconds: 5)

            let handlerCopy = self.handler
            Task.detached(priority: .userInitiated) { [weak self] in
                defer {
                    self?.stateLock.withLock { state in
                        state.activeClients = max(0, state.activeClients - 1)
                    }
                }
                await Self.handleClient(clientFD: clientFD, handler: handlerCopy)
            }
        }
    }

    private static func handleClient(clientFD: Int32, handler: RequestHandler) async {
        defer { _ = Darwin.close(clientFD) }

        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601

        let response: IPCResponse
        do {
            let raw = try readLineData(fd: clientFD)
            if raw.isEmpty {
                response = IPCResponse(ok: false, message: "Empty IPC request.")
            } else {
                let request = try decoder.decode(IPCRequest.self, from: raw)
                response = await handler(request)
            }
        } catch {
            response = IPCResponse(ok: false, message: "Invalid IPC request: \(error.localizedDescription)")
        }

        try? sendResponse(response, encoder: encoder, fd: clientFD)
    }

    private static func sendResponse(_ response: IPCResponse, encoder: JSONEncoder, fd: Int32) throws {
        var payload = try encoder.encode(response)
        payload.append(UInt8(ascii: "\n"))
        try writeAll(fd: fd, data: payload)
    }
}

public struct IPCClient: Sendable {
    private let socketPath: String
    private let timeoutSeconds: Int

    public init(socketPath: String = AppPaths.socketPath, timeoutSeconds: Int = 5) {
        self.socketPath = socketPath
        self.timeoutSeconds = timeoutSeconds
    }

    public func send(_ request: IPCRequest) throws -> IPCResponse {
        let fd = Darwin.socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else {
            throw IPCError.ioError("socket() failed: \(String(cString: strerror(errno)))")
        }
        defer { _ = Darwin.close(fd) }

        configureNoSigPipe(fd: fd)
        configureTimeout(fd: fd, seconds: timeoutSeconds)

        var (addr, addrLen) = try makeUnixAddress(path: socketPath)
        let connectResult = withUnsafePointer(to: &addr) { ptr -> Int32 in
            ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { sockPtr in
                Darwin.connect(fd, sockPtr, addrLen)
            }
        }

        guard connectResult == 0 else {
            let err = errno
            if err == ENOENT || err == ECONNREFUSED {
                throw IPCError.notRunning(socketPath)
            }
            throw IPCError.ioError("connect() failed: \(String(cString: strerror(err)))")
        }

        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        var payload = try encoder.encode(request)
        payload.append(UInt8(ascii: "\n"))
        try writeAll(fd: fd, data: payload)

        let rawResponse = try readLineData(fd: fd)
        guard !rawResponse.isEmpty else {
            throw IPCError.protocolError("Server closed connection without response.")
        }

        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        do {
            return try decoder.decode(IPCResponse.self, from: rawResponse)
        } catch {
            throw IPCError.protocolError("Failed to decode response: \(error.localizedDescription)")
        }
    }
}
