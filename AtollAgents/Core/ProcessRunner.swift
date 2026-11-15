/*
 * Atoll (DynamicIsland)
 * Copyright (C) 2024-2026 Atoll Contributors
 *
 * This program is free software: you can redistribute it and/or modify
 * it under the terms of the GNU General Public License as published by
 * the Free Software Foundation, either version 3 of the License, or
 * (at your option) any later version.
 *
 * This program is distributed in the hope that it will be useful,
 * but WITHOUT ANY WARRANTY; without even the implied warranty of
 * MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE. See the
 * GNU General Public License for more details.
 */

import Foundation
import Darwin

/// Runs a child process with an argument array (never through a shell), a timeout and bounded output.
protocol ProcessRunning {
    func run(executable: String, arguments: [String], cwd: String?, timeout: TimeInterval, maxOutput: Int) -> ProcessRunResult
}

struct ProcessRunResult: Equatable {
    var status: Int32
    var stdout: String
    var stderr: String
    var timedOut: Bool
    var launchError: String?
    var succeeded: Bool { launchError == nil && !timedOut && status == 0 }
}

enum ExecutableLocator {
    /// PATH entries Atoll adds because a GUI app starts with a minimal PATH.
    static func searchDirs(home: String = NSHomeDirectory(), path: String? = ProcessInfo.processInfo.environment["PATH"],
                           listDir: (String) -> [String] = { (try? FileManager.default.contentsOfDirectory(atPath: $0)) ?? [] }) -> [String] {
        var dirs = (path ?? "").split(separator: ":").map(String.init).filter { !$0.isEmpty }
        func inHome(_ sub: String) -> String { (home as NSString).appendingPathComponent(sub) }
        var extras = [inHome(".local/bin"), "/opt/homebrew/bin", "/usr/local/bin", "/usr/bin", "/bin"]
        // Where `claude` lands when it was installed by its own installer or through a Node version manager. These
        // come last so they never shadow a binary the earlier entries already find.
        extras += [inHome(".claude/local"), inHome(".bun/bin"), inHome(".volta/bin"), inHome(".npm-global/bin")]
        if let node = newestNodeBin(home: home, listDir: listDir) { extras.append(node) }
        for extra in extras where !dirs.contains(extra) { dirs.append(extra) }
        return dirs
    }

    /// nvm keeps one folder per Node version (`v22.3.0`); a GUI app has no shell to say which is active, so use the newest.
    static func newestNodeBin(home: String, listDir: (String) -> [String]) -> String? {
        let root = (home as NSString).appendingPathComponent(".nvm/versions/node")
        let newest = listDir(root).filter { $0.hasPrefix("v") }.max { $0.compare($1, options: .numeric) == .orderedAscending }
        return newest.map { ((root as NSString).appendingPathComponent($0) as NSString).appendingPathComponent("bin") }
    }

    static func find(_ name: String, dirs: [String] = searchDirs(), isExecutable: (String) -> Bool = { FileManager.default.isExecutableFile(atPath: $0) }) -> String? {
        guard !name.isEmpty, !name.contains("/") else { return nil }
        for d in dirs {
            let p = (d as NSString).appendingPathComponent(name)
            var isDir: ObjCBool = false
            if FileManager.default.fileExists(atPath: p, isDirectory: &isDir), !isDir.boolValue, isExecutable(p) { return p }
        }
        return nil
    }
}

final class SystemProcessRunner: ProcessRunning {
    init() {}

    func run(executable: String, arguments: [String], cwd: String?, timeout: TimeInterval, maxOutput: Int) -> ProcessRunResult {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: executable)
        p.arguments = arguments
        if let c = cwd { p.currentDirectoryURL = URL(fileURLWithPath: c, isDirectory: true) }
        var env = ProcessInfo.processInfo.environment
        env["PATH"] = ExecutableLocator.searchDirs().joined(separator: ":")
        p.environment = env
        let out = Pipe(), err = Pipe()
        p.standardOutput = out; p.standardError = err
        p.standardInput = FileHandle.nullDevice

        let lock = NSLock()
        var outData = Data(), errData = Data()
        // The handlers read with read(2) instead of `availableData`: that call raises an exception when the pipe
        // has been switched to non-blocking for the final drain below and nothing is buffered.
        out.fileHandleForReading.readabilityHandler = { h in
            guard let d = SystemProcessRunner.readOnce(h.fileDescriptor) else { h.readabilityHandler = nil; return }
            lock.lock(); if outData.count < maxOutput { outData.append(d.prefix(maxOutput - outData.count)) }; lock.unlock()
        }
        err.fileHandleForReading.readabilityHandler = { h in
            guard let d = SystemProcessRunner.readOnce(h.fileDescriptor) else { h.readabilityHandler = nil; return }
            lock.lock(); if errData.count < maxOutput { errData.append(d.prefix(maxOutput - errData.count)) }; lock.unlock()
        }
        let done = DispatchSemaphore(value: 0)
        p.terminationHandler = { _ in done.signal() }
        do { try p.run() } catch {
            out.fileHandleForReading.readabilityHandler = nil; err.fileHandleForReading.readabilityHandler = nil
            return ProcessRunResult(status: -1, stdout: "", stderr: "", timedOut: false, launchError: error.localizedDescription)
        }
        var timedOut = false
        if done.wait(timeout: .now() + timeout) == .timedOut {
            timedOut = true
            p.terminate()
            if done.wait(timeout: .now() + 1) == .timedOut { kill(p.processIdentifier, SIGKILL); _ = done.wait(timeout: .now() + 1) }
        }
        // Take what is already buffered, without waiting for end-of-file: a background child that inherited the pipe
        // (`claude --bg`) keeps it open long after the command itself has exited, and a blocking read would never return.
        out.fileHandleForReading.readabilityHandler = nil
        err.fileHandleForReading.readabilityHandler = nil
        let restOut = SystemProcessRunner.drainBuffered(out.fileHandleForReading.fileDescriptor, limit: maxOutput)
        let restErr = SystemProcessRunner.drainBuffered(err.fileHandleForReading.fileDescriptor, limit: maxOutput)
        lock.lock()
        if outData.count < maxOutput { outData.append(restOut.prefix(maxOutput - outData.count)) }
        if errData.count < maxOutput { errData.append(restErr.prefix(maxOutput - errData.count)) }
        let so = String(decoding: outData, as: UTF8.self), se = String(decoding: errData, as: UTF8.self)
        lock.unlock()
        return ProcessRunResult(status: timedOut ? -1 : p.terminationStatus, stdout: so, stderr: se, timedOut: timedOut, launchError: nil)
    }

    /// One read that never raises. nil = end of file (or a dead descriptor); empty = nothing buffered right now.
    static func readOnce(_ fd: Int32) -> Data? {
        var buf = [UInt8](repeating: 0, count: 16 * 1024)
        while true {
            let n = buf.withUnsafeMutableBytes { read(fd, $0.baseAddress, $0.count) }
            if n > 0 { return Data(buf[0..<n]) }
            if n == 0 { return nil }
            if errno == EINTR { continue }
            return (errno == EAGAIN || errno == EWOULDBLOCK) ? Data() : nil
        }
    }

    /// Everything the pipe holds now, up to `limit` bytes. Never waits for a writer that is still alive.
    static func drainBuffered(_ fd: Int32, limit: Int) -> Data {
        let flags = fcntl(fd, F_GETFL)
        guard flags >= 0, fcntl(fd, F_SETFL, flags | O_NONBLOCK) == 0 else { return Data() }
        var data = Data()
        while data.count < limit, let d = readOnce(fd), !d.isEmpty { data.append(d) }
        return data
    }
}
