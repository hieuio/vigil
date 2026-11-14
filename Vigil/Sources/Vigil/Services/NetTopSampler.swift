import Foundation

/// Per-process network bytes from /usr/bin/nettop (there is no public API).
/// Runs once per call, so the monitor only calls it about once a minute.
final class NetTopSampler {
    private var previous: [pid_t: (UInt64, UInt64)] = [:]

    /// Bytes transferred (in + out) per PID since the last call.
    func sample() -> [pid_t: UInt64] {
        let p = Process()
        let pipe = Pipe()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/nettop")
        p.arguments = ["-P", "-L", "1", "-x", "-J", "bytes_in,bytes_out"]
        p.standardOutput = pipe
        p.standardError = FileHandle.nullDevice
        guard (try? p.run()) != nil else { return [:] }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()

        var current: [pid_t: (UInt64, UInt64)] = [:]
        // Lines look like: ",Safari.512,123456,7890,"  (first column is time, may be empty)
        for line in String(decoding: data, as: UTF8.self).split(separator: "\n").dropFirst() {
            let cols = line.split(separator: ",", omittingEmptySubsequences: false)
            guard cols.count >= 4,
                  let dot = cols[1].lastIndex(of: "."),
                  let pid = pid_t(cols[1][cols[1].index(after: dot)...]),
                  let bin = UInt64(cols[2]), let bout = UInt64(cols[3]) else { continue }
            current[pid] = (bin, bout)
        }

        var deltas: [pid_t: UInt64] = [:]
        for (pid, now) in current {
            if let old = previous[pid], now.0 >= old.0, now.1 >= old.1 {
                deltas[pid] = (now.0 - old.0) + (now.1 - old.1)
            }
        }
        previous = current
        return deltas
    }
}
