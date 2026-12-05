import Darwin
import Foundation

/// PID plus the kernel's process creation time. Neither comes from hook
/// input or from an environment variable that names a terminal.
public struct BridgeProcessIdentity: Codable, Equatable, Sendable {
    public let pid: Int32
    public let startedAtMicros: UInt64

    var valid: Bool { pid > 1 && startedAtMicros > 0 }

    private static func stamp(seconds: UInt64, microseconds: UInt64) -> UInt64? {
        guard seconds > 0, microseconds < 1_000_000 else { return nil }
        let (whole,overflow) = seconds.multipliedReportingOverflow(by:1_000_000)
        let (value,overflowStamp) = whole.addingReportingOverflow(microseconds)
        return overflow || overflowStamp ? nil : value
    }

    private static func process(_ pid: Int32) -> (identity: Self, parent: Int32)? {
        guard pid > 1 else { return nil }
        var info = proc_bsdinfo()
        let size = Int32(MemoryLayout<proc_bsdinfo>.size)
        guard proc_pidinfo(pid,PROC_PIDTBSDINFO,0,&info,size) == size,
              info.pbi_pid == UInt32(pid), info.pbi_uid == getuid(), info.pbi_ruid == getuid(),
              let stamp = stamp(seconds:info.pbi_start_tvsec,microseconds:info.pbi_start_tvusec),
              info.pbi_ppid <= UInt32(Int32.max) else { return nil }
        return (.init(pid:pid,startedAtMicros:stamp),Int32(info.pbi_ppid))
    }

    public static func running(_ pid: Int32) -> Self? { process(pid)?.identity }

    /// macOS terminals can insert a setuid login process in the ancestry.
    /// libproc rejects that process's detailed record. Read only the kernel
    /// parent link of login acting on behalf of this real user; it can never
    /// become a Jump target.
    private static func loginParent(_ pid: Int32) -> (parent: Int32, started: UInt64)? {
        guard pid > 1, getuid() != 0 else { return nil }
        var item = kinfo_proc(), count = MemoryLayout<kinfo_proc>.size
        var mib = [CTL_KERN,KERN_PROC,KERN_PROC_PID,pid]
        let size = UInt32(mib.count)
        let result = sysctl(&mib,size,&item,&count,nil,0)
        guard result == 0, count == MemoryLayout<kinfo_proc>.size,
              item.kp_proc.p_pid == pid, item.kp_eproc.e_pcred.p_ruid == getuid(),
              item.kp_eproc.e_ucred.cr_uid == 0 else { return nil }
        let name = withUnsafeBytes(of:&item.kp_proc.p_comm) { bytes in
            bytes.prefix { $0 != 0 }.elementsEqual("login".utf8)
        }
        let start = item.kp_proc.p_un.__p_starttime
        guard name, start.tv_sec > 0, start.tv_usec >= 0,
              let created = stamp(seconds:UInt64(start.tv_sec),microseconds:UInt64(start.tv_usec)) else { return nil }
        return (item.kp_eproc.e_ppid,created)
    }

    /// Walk only this invocation's same-user ancestry. A matching name in
    /// the running-app list is not proof of ownership of the session.
    static func ancestor(from start: Int32, bundleID: String) -> Self? {
        guard let selfStart = running(getpid())?.startedAtMicros else { return nil }
        var pid = start, seen: Set<Int32> = [], latestStart = selfStart
        // Darwin's PROC_PIDPATHINFO_MAXSIZE macro is not imported into Swift.
        var buffer = [CChar](repeating:0,count:4 * Int(MAXPATHLEN))
        for _ in 0..<24 {
            guard seen.insert(pid).inserted else { return nil }
            guard let before = process(pid) else {
                guard let login = loginParent(pid), login.started <= latestStart else { return nil }
                pid = login.parent; latestStart = login.started
                continue
            }
            guard before.identity.startedAtMicros <= latestStart else { return nil }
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
            pid = before.parent; latestStart = before.identity.startedAtMicros
        }
        return nil
    }
}
