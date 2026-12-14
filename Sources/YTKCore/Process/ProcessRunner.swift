// Path: Sources/YTKCore/Process/ProcessRunner.swift
// Brief: Execute external commands in isolated POSIX process groups with single-thread poll() streaming, UTF-8 safety, and clean shutdown.

import Darwin
import Foundation

public enum ProcessStreamKind: Sendable, Equatable {
    case stdout
    case stderr
}

public struct ProcessOutputLine: Sendable, Equatable {
    public let stream: ProcessStreamKind
    public let text: String

    public init(stream: ProcessStreamKind, text: String) {
        self.stream = stream
        self.text = text
    }
}

public struct ProcessRequest: Sendable, Equatable {
    public let executableURL: URL
    public let arguments: [String]
    public let workingDirectory: URL?
    public let environment: [String: String]?
    public let timeoutSeconds: TimeInterval?
    /// Optional cap on retained stdout/stderr bytes (nil keeps complete output, e.g. for metadata JSON).
    public let maxCapturedBytes: Int?

    public init(
        executableURL: URL,
        arguments: [String],
        workingDirectory: URL? = nil,
        environment: [String: String]? = nil,
        timeoutSeconds: TimeInterval? = nil,
        maxCapturedBytes: Int? = nil
    ) {
        self.executableURL = executableURL
        self.arguments = arguments
        self.workingDirectory = workingDirectory
        self.environment = environment
        self.timeoutSeconds = timeoutSeconds
        self.maxCapturedBytes = maxCapturedBytes
    }
}

public struct ProcessExecutionResult: Sendable, Equatable {
    public let exitCode: Int32
    public let stdout: String
    public let stderr: String
    public let wasCancelled: Bool
    public let didTimeOut: Bool

    public init(
        exitCode: Int32,
        stdout: String,
        stderr: String,
        wasCancelled: Bool = false,
        didTimeOut: Bool = false
    ) {
        self.exitCode = exitCode
        self.stdout = stdout
        self.stderr = stderr
        self.wasCancelled = wasCancelled
        self.didTimeOut = didTimeOut
    }
}

public enum ProcessRunnerError: Error, Sendable, Equatable, LocalizedError {
    case executableNotFound(String)
    case launchFailed(String)

    public var errorDescription: String? {
        switch self {
        case .executableNotFound(let path):
            return "Executable not found: \(path)"
        case .launchFailed(let message):
            return "Failed to start process: \(message)"
        }
    }
}

public protocol ProcessRunnerProtocol: Sendable {
    func run(
        _ request: ProcessRequest,
        onLine: (@Sendable (ProcessOutputLine) -> Void)?
    ) async throws -> ProcessExecutionResult

    func terminateAllActiveProcessGroups(gracePeriodSeconds: TimeInterval)
}

public extension ProcessRunnerProtocol {
    func run(_ request: ProcessRequest) async throws -> ProcessExecutionResult {
        try await run(request, onLine: nil)
    }

    func terminateAllActiveProcessGroups(gracePeriodSeconds: TimeInterval) {}
}

/// Registry of active child process group IDs so quit-time shutdown leaves zero orphaned yt-dlp/ffmpeg processes.
private final class ActiveProcessGroupRegistry: @unchecked Sendable {
    private let lock = NSLock()
    private var activePGIDs: Set<pid_t> = []

    func register(_ pgid: pid_t) {
        lock.lock()
        activePGIDs.insert(pgid)
        lock.unlock()
    }

    func unregister(_ pgid: pid_t) {
        lock.lock()
        activePGIDs.remove(pgid)
        lock.unlock()
    }

    func snapshot() -> [pid_t] {
        lock.lock()
        defer { lock.unlock() }
        return Array(activePGIDs)
    }

    func terminateAll(gracePeriodSeconds: TimeInterval) {
        let initial = snapshot()
        guard !initial.isEmpty else { return }

        for pgid in initial {
            _ = Darwin.kill(-pgid, SIGTERM)
        }

        let deadline = Date().addingTimeInterval(max(0.1, gracePeriodSeconds))
        while Date() < deadline {
            if snapshot().isEmpty {
                return
            }
            Thread.sleep(forTimeInterval: 0.05)
        }

        for pgid in snapshot() {
            _ = Darwin.kill(-pgid, SIGKILL)
        }
    }
}

/// Thread-safe termination coordinator ensuring child process groups receive SIGTERM once and SIGKILL escalation on hang.
private final class ChildProcessController: @unchecked Sendable {
    private let lock = NSLock()
    private var pid: pid_t = 0
    private var fullyReaped = false
    private var didSignalTermination = false
    private var cancelledFlag = false
    private var timedOutFlag = false
    private var escalationWorkItem: DispatchWorkItem?

    func attach(pid: pid_t) {
        lock.lock()
        self.pid = pid
        let shouldTerminateNow = cancelledFlag || timedOutFlag
        lock.unlock()
        if shouldTerminateNow {
            terminateProcessGroup()
        }
    }

    /// Call only after both waitpid AND pipe EOF draining have finished so surviving grandchildren still get SIGKILL.
    func markFullyReaped() {
        lock.lock()
        fullyReaped = true
        let workItem = escalationWorkItem
        escalationWorkItem = nil
        lock.unlock()
        workItem?.cancel()
    }

    func cancel() {
        lock.lock()
        cancelledFlag = true
        let active = !fullyReaped && pid > 0
        lock.unlock()
        if active {
            terminateProcessGroup()
        }
    }

    func markTimedOut() {
        lock.lock()
        timedOutFlag = true
        let active = !fullyReaped && pid > 0
        lock.unlock()
        if active {
            terminateProcessGroup()
        }
    }

    var wasCancelled: Bool {
        lock.lock()
        defer { lock.unlock() }
        return cancelledFlag
    }

    var didTimeOut: Bool {
        lock.lock()
        defer { lock.unlock() }
        return timedOutFlag
    }

    func forceKillGroup() {
        lock.lock()
        let targetPid = pid
        let done = fullyReaped
        lock.unlock()
        if targetPid > 0 && !done {
            _ = Darwin.kill(-targetPid, SIGKILL)
        }
    }

    private func terminateProcessGroup() {
        lock.lock()
        guard pid > 0, !fullyReaped, !didSignalTermination else {
            lock.unlock()
            return
        }
        didSignalTermination = true
        let targetPid = pid
        let workItem = DispatchWorkItem { [weak self] in
            guard let self else { return }
            self.lock.lock()
            let stillAlive = !self.fullyReaped
            self.lock.unlock()
            if stillAlive {
                _ = Darwin.kill(-targetPid, SIGKILL)
            }
        }
        escalationWorkItem = workItem
        lock.unlock()

        _ = Darwin.kill(-targetPid, SIGTERM)
        DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + 2.0, execute: workItem)
    }
}

/// Runs external commands via posix_spawn in isolated process groups, draining stdout/stderr on a single poll() loop.
public final class POSIXProcessRunner: ProcessRunnerProtocol, @unchecked Sendable {
    private let registry = ActiveProcessGroupRegistry()

    public init() {}

    public func terminateAllActiveProcessGroups(gracePeriodSeconds: TimeInterval = 1.5) {
        registry.terminateAll(gracePeriodSeconds: gracePeriodSeconds)
    }

    public func run(
        _ request: ProcessRequest,
        onLine: (@Sendable (ProcessOutputLine) -> Void)?
    ) async throws -> ProcessExecutionResult {
        let executablePath = request.executableURL.path
        guard FileManager.default.isExecutableFile(atPath: executablePath) else {
            throw ProcessRunnerError.executableNotFound(executablePath)
        }

        if Task.isCancelled {
            return ProcessExecutionResult(exitCode: 128 + SIGTERM, stdout: "", stderr: "", wasCancelled: true)
        }

        let controller = ChildProcessController()

        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                DispatchQueue.global(qos: .userInitiated).async {
                    do {
                        let result = try self.executeBlocking(
                            request: request,
                            controller: controller,
                            onLine: onLine
                        )
                        continuation.resume(returning: result)
                    } catch {
                        continuation.resume(throwing: error)
                    }
                }
            }
        } onCancel: {
            controller.cancel()
        }
    }

    private func executeBlocking(
        request: ProcessRequest,
        controller: ChildProcessController,
        onLine: (@Sendable (ProcessOutputLine) -> Void)?
    ) throws -> ProcessExecutionResult {
        if controller.wasCancelled {
            return ProcessExecutionResult(exitCode: 128 + SIGTERM, stdout: "", stderr: "", wasCancelled: true)
        }

        var stdoutPipe: [Int32] = [-1, -1]
        var stderrPipe: [Int32] = [-1, -1]

        guard Darwin.pipe(&stdoutPipe) == 0 else {
            throw ProcessRunnerError.launchFailed("Unable to create stdout pipe (errno \(errno))")
        }
        guard Darwin.pipe(&stderrPipe) == 0 else {
            Darwin.close(stdoutPipe[0])
            Darwin.close(stdoutPipe[1])
            throw ProcessRunnerError.launchFailed("Unable to create stderr pipe (errno \(errno))")
        }

        // Prevent concurrent non-CLOEXEC spawns (e.g. WebKit/NSOpenPanel helpers) from inheriting pipe ends.
        _ = fcntl(stdoutPipe[0], F_SETFD, FD_CLOEXEC)
        _ = fcntl(stdoutPipe[1], F_SETFD, FD_CLOEXEC)
        _ = fcntl(stderrPipe[0], F_SETFD, FD_CLOEXEC)
        _ = fcntl(stderrPipe[1], F_SETFD, FD_CLOEXEC)

        // Set read ends non-blocking for single-thread poll() loop.
        _ = fcntl(stdoutPipe[0], F_SETFL, fcntl(stdoutPipe[0], F_GETFL) | O_NONBLOCK)
        _ = fcntl(stderrPipe[0], F_SETFL, fcntl(stderrPipe[0], F_GETFL) | O_NONBLOCK)

        var fileActions: posix_spawn_file_actions_t?
        posix_spawn_file_actions_init(&fileActions)
        defer { posix_spawn_file_actions_destroy(&fileActions) }

        posix_spawn_file_actions_addopen(&fileActions, STDIN_FILENO, "/dev/null", O_RDONLY, 0)
        posix_spawn_file_actions_adddup2(&fileActions, stdoutPipe[1], STDOUT_FILENO)
        posix_spawn_file_actions_adddup2(&fileActions, stderrPipe[1], STDERR_FILENO)

        if let workingDir = request.workingDirectory?.path {
            _ = workingDir.withCString { cPath in
                posix_spawn_file_actions_addchdir_np(&fileActions, cPath)
            }
        }

        var attributes: posix_spawnattr_t?
        posix_spawnattr_init(&attributes)
        defer { posix_spawnattr_destroy(&attributes) }

        let flags = Int16(POSIX_SPAWN_SETPGROUP | POSIX_SPAWN_CLOEXEC_DEFAULT)
        posix_spawnattr_setflags(&attributes, flags)
        posix_spawnattr_setpgroup(&attributes, 0)

        let argvStrings = [request.executableURL.path] + request.arguments
        let envDict = mergedEnvironment(override: request.environment)
        let envStrings = envDict.map { "\($0.key)=\($0.value)" }

        let cArgv = argvStrings.map { strdup($0) } + [nil]
        let cEnvp = envStrings.map { strdup($0) } + [nil]
        defer {
            for ptr in cArgv where ptr != nil { free(ptr) }
            for ptr in cEnvp where ptr != nil { free(ptr) }
        }

        var pid: pid_t = 0
        let spawnStatus = request.executableURL.path.withCString { execCPath in
            posix_spawn(&pid, execCPath, &fileActions, &attributes, cArgv, cEnvp)
        }

        Darwin.close(stdoutPipe[1])
        Darwin.close(stderrPipe[1])

        guard spawnStatus == 0 else {
            Darwin.close(stdoutPipe[0])
            Darwin.close(stderrPipe[0])
            throw ProcessRunnerError.launchFailed("posix_spawn failed with code \(spawnStatus)")
        }

        registry.register(pid)
        defer {
            controller.markFullyReaped()
            registry.unregister(pid)
        }
        controller.attach(pid: pid)

        var timeoutTimer: DispatchSourceTimer?
        if let timeoutSeconds = request.timeoutSeconds, timeoutSeconds > 0 {
            let timer = DispatchSource.makeTimerSource(queue: DispatchQueue.global(qos: .utility))
            timer.schedule(deadline: .now() + timeoutSeconds)
            timer.setEventHandler {
                controller.markTimedOut()
            }
            timer.resume()
            timeoutTimer = timer
        }
        defer { timeoutTimer?.cancel() }

        let (stdoutData, stderrData, waitStatus) = drainAndReap(
            pid: pid,
            stdoutFD: stdoutPipe[0],
            stderrFD: stderrPipe[0],
            maxCapturedBytes: request.maxCapturedBytes,
            controller: controller,
            onLine: onLine
        )

        // Decode raw UTF-8 bytes once after EOF so multi-byte CJK characters never split across read() chunks.
        let stdoutString = String(decoding: stdoutData, as: UTF8.self)
        let stderrString = String(decoding: stderrData, as: UTF8.self)
        let exitCode = decodeExitStatus(waitStatus)

        return ProcessExecutionResult(
            exitCode: exitCode,
            stdout: stdoutString,
            stderr: stderrString,
            wasCancelled: controller.wasCancelled,
            didTimeOut: controller.didTimeOut
        )
    }

    private func drainAndReap(
        pid: pid_t,
        stdoutFD: Int32,
        stderrFD: Int32,
        maxCapturedBytes: Int?,
        controller: ChildProcessController,
        onLine: (@Sendable (ProcessOutputLine) -> Void)?
    ) -> (Data, Data, Int32) {
        var outFD = stdoutFD
        var errFD = stderrFD
        defer {
            if outFD >= 0 { Darwin.close(outFD) }
            if errFD >= 0 { Darwin.close(errFD) }
        }

        var stdoutData = Data()
        var stderrData = Data()
        var pendingOutLine = Data()
        var pendingErrLine = Data()
        var readBuffer = [UInt8](repeating: 0, count: 8192)

        var childExited = false
        var waitStatus: Int32 = 0
        var childExitTimestamp: Date?
        var didEscalateGrandchildren = false

        while outFD >= 0 || errFD >= 0 || !childExited {
            if !childExited {
                let reaped = Darwin.waitpid(pid, &waitStatus, WNOHANG)
                if reaped == pid || (reaped == -1 && errno == ECHILD) {
                    childExited = true
                    childExitTimestamp = Date()
                }
            }

            // If primary child exited but grandchildren still hold stdout/stderr open past 2s, SIGKILL the group.
            if childExited, !didEscalateGrandchildren, let exitedAt = childExitTimestamp,
               (outFD >= 0 || errFD >= 0), Date().timeIntervalSince(exitedAt) >= 2.0
            {
                didEscalateGrandchildren = true
                controller.forceKillGroup()
            }

            var pollFDs: [pollfd] = []
            if outFD >= 0 {
                pollFDs.append(pollfd(fd: outFD, events: Int16(POLLIN), revents: 0))
            }
            if errFD >= 0 {
                pollFDs.append(pollfd(fd: errFD, events: Int16(POLLIN), revents: 0))
            }

            if pollFDs.isEmpty {
                // Pipes are closed; finish reaping the primary child cleanly.
                while !childExited {
                    let reaped = Darwin.waitpid(pid, &waitStatus, 0)
                    if reaped == -1 && errno == EINTR { continue }
                    childExited = true
                }
                break
            }

            let ready = pollFDs.withUnsafeMutableBufferPointer { buf in
                Darwin.poll(buf.baseAddress, nfds_t(buf.count), 50)
            }

            if ready < 0 {
                if errno == EINTR { continue }
                break
            }
            if ready == 0 {
                continue
            }

            for entry in pollFDs where entry.revents != 0 {
                if entry.fd == outFD {
                    let eof = readAvailable(
                        fd: outFD,
                        stream: .stdout,
                        buffer: &readBuffer,
                        storage: &stdoutData,
                        pendingLine: &pendingOutLine,
                        maxCapturedBytes: maxCapturedBytes,
                        onLine: onLine
                    )
                    if eof {
                        Darwin.close(outFD)
                        outFD = -1
                    }
                } else if entry.fd == errFD {
                    let eof = readAvailable(
                        fd: errFD,
                        stream: .stderr,
                        buffer: &readBuffer,
                        storage: &stderrData,
                        pendingLine: &pendingErrLine,
                        maxCapturedBytes: maxCapturedBytes,
                        onLine: onLine
                    )
                    if eof {
                        Darwin.close(errFD)
                        errFD = -1
                    }
                }
            }
        }

        if let onLine {
            flushRemainingLine(&pendingOutLine, stream: .stdout, onLine: onLine)
            flushRemainingLine(&pendingErrLine, stream: .stderr, onLine: onLine)
        }

        return (stdoutData, stderrData, waitStatus)
    }

    private func readAvailable(
        fd: Int32,
        stream: ProcessStreamKind,
        buffer: inout [UInt8],
        storage: inout Data,
        pendingLine: inout Data,
        maxCapturedBytes: Int?,
        onLine: (@Sendable (ProcessOutputLine) -> Void)?
    ) -> Bool {
        while true {
            let bytesRead = Darwin.read(fd, &buffer, buffer.count)
            if bytesRead > 0 {
                let chunk = Data(buffer[0..<bytesRead])
                appendBounded(chunk, to: &storage, cap: maxCapturedBytes)
                if let onLine {
                    pendingLine.append(chunk)
                    emitCompleteLines(from: &pendingLine, stream: stream, onLine: onLine)
                }
            } else if bytesRead == 0 {
                return true
            } else if errno == EAGAIN || errno == EWOULDBLOCK {
                return false
            } else if errno == EINTR {
                continue
            } else {
                return true
            }
        }
    }

    private func appendBounded(_ chunk: Data, to storage: inout Data, cap: Int?) {
        storage.append(chunk)
        guard let cap, cap > 0, storage.count > cap else { return }
        let excess = storage.count - cap
        storage.removeSubrange(0..<excess)
    }

    private func emitCompleteLines(
        from data: inout Data,
        stream: ProcessStreamKind,
        onLine: @Sendable (ProcessOutputLine) -> Void
    ) {
        while let delimiterIndex = data.firstIndex(where: { $0 == 0x0A || $0 == 0x0D }) {
            let lineData = data.subdata(in: data.startIndex..<delimiterIndex)
            let nextIndex = data.index(after: delimiterIndex)
            data.removeSubrange(data.startIndex..<nextIndex)

            guard !lineData.isEmpty else { continue }
            let line = String(decoding: lineData, as: UTF8.self)
            if !line.isEmpty {
                onLine(ProcessOutputLine(stream: stream, text: line))
            }
        }
    }

    private func flushRemainingLine(
        _ data: inout Data,
        stream: ProcessStreamKind,
        onLine: @Sendable (ProcessOutputLine) -> Void
    ) {
        guard !data.isEmpty else { return }
        let line = String(decoding: data, as: UTF8.self)
        data.removeAll(keepingCapacity: false)
        if !line.isEmpty {
            onLine(ProcessOutputLine(stream: stream, text: line))
        }
    }

    private func mergedEnvironment(override: [String: String]?) -> [String: String] {
        var env = ProcessInfo.processInfo.environment
        env["LC_ALL"] = env["LC_ALL"] ?? "en_US.UTF-8"
        if let override {
            for (key, value) in override {
                env[key] = value
            }
        }
        return env
    }

    private func decodeExitStatus(_ status: Int32) -> Int32 {
        if (status & 0x7F) == 0 {
            return (status >> 8) & 0xFF
        }
        let signal = status & 0x7F
        return 128 + signal
    }
}
