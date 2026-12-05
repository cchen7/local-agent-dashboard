import Darwin
import Foundation

/// PID plus the kernel's process creation time. Neither comes from hook
/// input or from an environment variable that names a terminal.
public struct BridgeProcessIdentity: Codable, Equatable, Sendable {
    public let pid: Int32
    public let startedAtMicros: UInt64

    var valid: Bool { pid > 1 && startedAtMicros > 0 }

    private static func process(_ pid: Int32) -> (identity: Self, parent: Int32)? {
        guard pid > 1 else { return nil }
        var info = proc_bsdinfo()
        let size = Int32(MemoryLayout<proc_bsdinfo>.size)
        guard proc_pidinfo(pid,PROC_PIDTBSDINFO,0,&info,size) == size,
              info.pbi_pid == UInt32(pid), info.pbi_uid == getuid(), info.pbi_ruid == getuid(),
              info.pbi_start_tvsec > 0, info.pbi_start_tvusec < 1_000_000,
              info.pbi_ppid <= UInt32(Int32.max) else { return nil }
        let (seconds,overflow) = info.pbi_start_tvsec.multipliedReportingOverflow(by:1_000_000)
        let (stamp,overflowStamp) = seconds.addingReportingOverflow(info.pbi_start_tvusec)
        guard !overflow && !overflowStamp else { return nil }
        return (.init(pid:pid,startedAtMicros:stamp),Int32(info.pbi_ppid))
    }

    public static func running(_ pid: Int32) -> Self? { process(pid)?.identity }

    /// Walk only this invocation's same-user ancestry. A matching name in
    /// the running-app list is not proof of ownership of the session.
    static func ancestor(from start: Int32, bundleID: String) -> Self? {
        var pid = start, seen: Set<Int32> = []
        // Darwin's PROC_PIDPATHINFO_MAXSIZE macro is not imported into Swift.
        var buffer = [CChar](repeating:0,count:4 * Int(MAXPATHLEN))
        for _ in 0..<24 {
            guard seen.insert(pid).inserted, let before = process(pid) else { return nil }
            let size = UInt32(buffer.count)
            let length = buffer.withUnsafeMutableBufferPointer { proc_pidpath(pid,$0.baseAddress,size) }
            if length > 0 && length < buffer.count,
               let path = buffer.withUnsafeBufferPointer({ $0.baseAddress.flatMap { String(validatingCString:$0) } }),
               path.hasPrefix("/") {
                let executable = URL(fileURLWithPath:path)
                let macOS = executable.deletingLastPathComponent()
                let contents = macOS.deletingLastPathComponent()
                let root = contents.deletingLastPathComponent()
                if macOS.lastPathComponent == "MacOS", contents.lastPathComponent == "Contents",
                   root.pathExtension == "app", let bundle = Bundle(url:root), bundle.bundleIdentifier == bundleID,
                   bundle.executableURL?.resolvingSymlinksInPath().path == executable.resolvingSymlinksInPath().path,
                   running(pid) == before.identity {
                    return before.identity
                }
            }
            pid = before.parent
        }
        return nil
    }
}
