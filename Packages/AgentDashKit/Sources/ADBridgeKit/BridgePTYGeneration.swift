import Darwin

/// A devfs name and device number can both outlive a tab: compare the
/// kernel node as well. This value never contains a pathname or PTY data.
public struct BridgePTYGeneration: Codable, Equatable, Sendable {
    public let fileSystemDevice, terminalDevice: UInt32
    public let inode: UInt64

    enum CodingKeys: String, CodingKey {
        case fileSystemDevice = "file_system_device", terminalDevice = "terminal_device", inode
    }

    var valid: Bool { fileSystemDevice != 0 && terminalDevice != UInt32.max && inode != 0 }

    private init(_ info: stat) {
        fileSystemDevice = UInt32(bitPattern:info.st_dev)
        terminalDevice = UInt32(bitPattern:info.st_rdev)
        inode = info.st_ino
    }

    /// Stat only the named, same-user PTY. Never open an endpoint or
    /// follow a link, and never search Terminal windows or /dev.
    public static func readOwnedNode(_ path: String) -> Self? {
        guard path.hasPrefix("/dev/ttys"), (10...32).contains(path.utf8.count),
              path.utf8.dropFirst(9).allSatisfy({ (48...57).contains($0) || (97...122).contains($0) })
        else { return nil }
        var info = stat()
        guard lstat(path,&info) == 0, info.st_uid == getuid(), (info.st_mode & S_IFMT) == S_IFCHR
        else { return nil }
        let generation = Self(info)
        return generation.valid ? generation : nil
    }

    private struct ControllingTTY: Equatable {
        let device, foregroundGroup: UInt32
    }

    private static func controllingTTY(of pid: Int32) -> ControllingTTY? {
        var info = proc_bsdinfo()
        let size = Int32(MemoryLayout<proc_bsdinfo>.size)
        guard pid > 1, proc_pidinfo(pid,PROC_PIDTBSDINFO,0,&info,size) == size,
              info.pbi_pid == UInt32(pid), info.pbi_uid == getuid(), info.pbi_ruid == getuid(),
              info.e_tdev != UInt32.max, (1...UInt32(Int32.max)).contains(info.e_tpgid)
        else { return nil }
        return .init(device:info.e_tdev,foregroundGroup:info.e_tpgid)
    }

    /// A real CLI child can keep its controlling PTY while redirecting
    /// all standard descriptors. In that case resolve only this process's
    /// kernel device, not a TTY written in the hook input or environment.
    static func captureCurrent(claimedTTY: String?) -> (path: String, generation: Self)? {
        capture(for:getpid(),claimedTTY:claimedTTY)
    }

    /// The pinned CLI spawns detached hooks with redirected stdio. Its
    /// verified immediate caller may still have the controlling PTY. Never
    /// inherit a shell's TTY or search farther up for an alternative.
    package static func captureDetachedClaude() -> (path: String, generation: Self)? {
        guard let caller = RespondClientIdentity.directCaller(),
              let evidence = capture(for:caller.pid,claimedTTY:nil),
              BridgeProcessIdentity.running(caller.pid) == caller, getppid() == caller.pid
        else { return nil }
        return evidence
    }

    private static func capture(for pid: Int32, claimedTTY: String?) -> (path: String, generation: Self)? {
        guard let before = controllingTTY(of:pid) else { return nil }
        let path: String
        if let claimedTTY {
            path = claimedTTY
        } else {
            var name = [CChar](repeating:0,count:64)
            guard devname_r(Int32(bitPattern:before.device),S_IFCHR,&name,Int32(name.count)) != nil,
                  let leaf = name.withUnsafeBufferPointer({ $0.baseAddress.flatMap { String(validatingCString:$0) } })
            else { return nil }
            path = "/dev/" + leaf
        }
        guard let generation = readOwnedNode(path), generation.terminalDevice == before.device else { return nil }
        if claimedTTY != nil {
            var info = stat()
            guard fstat(STDERR_FILENO,&info) == 0, info.st_uid == getuid(), (info.st_mode & S_IFMT) == S_IFCHR,
                  Self(info) == generation else { return nil }
        }
        guard controllingTTY(of:pid) == before, readOwnedNode(path) == generation else { return nil }
        return (path,generation)
    }
}
