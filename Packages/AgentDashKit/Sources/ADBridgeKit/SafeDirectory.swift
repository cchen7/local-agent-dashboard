import Darwin
import Foundation

public enum BridgeFailure: Error, Equatable {
    case invalidPath, absent, unsafeFile, io, tooLarge, badConfiguration, changed, unsupported, notBundled, unowned
    /// Access was refused: file permissions, or no current sandbox grant.
    case denied
}

/// Anchor all access to an opened directory. Never follow a symlink in a
/// directory traversal or file read, and never write through a user file.
package final class BridgeDirectory: @unchecked Sendable {
    package let fd: Int32
    private init(_ fd: Int32) { self.fd = fd }
    deinit { close(fd) }
    private static let dirFlags = O_DIRECTORY | O_RDONLY | O_NOFOLLOW | O_CLOEXEC

    /// A scoped bookmark grants access to the directory, not its ancestors.
    /// Verify the path of the opened descriptor before reading or deleting anything.
    package static func selected(_ url: URL, expectedPath: String, privateMode: Bool = true) throws -> BridgeDirectory {
        guard url.isFileURL else { throw BridgeFailure.invalidPath }
        let fd = open(url.path, dirFlags)
        guard fd >= 0 else { throw Self.openFailure(errno) }
        let selected = BridgeDirectory(fd)
        try selected.checkPath(expectedPath,privateMode:privateMode)
        return selected
    }
    /// Missing, refused by the sandbox, or unsafe (for example a symlink).
    private static func openFailure(_ code: Int32) -> BridgeFailure {
        switch code { case ENOENT: .absent; case EPERM, EACCES: .denied; default: .unsafeFile }
    }
    package func checkPath(_ expected: String, privateMode: Bool = true) throws {
        var path = [CChar](repeating: 0, count: Int(MAXPATHLEN))
        var held = stat(), current = stat()
        guard fcntl(fd, F_GETPATH, &path) == 0,
              let actual = path.withUnsafeBufferPointer({ $0.baseAddress.flatMap { String(validatingCString:$0) } }),
              actual.utf8.elementsEqual(expected.utf8),
              fstat(fd,&held) == 0, lstat(expected,&current) == 0,
              held.st_dev == current.st_dev, held.st_ino == current.st_ino,
              current.st_mode & S_IFMT == S_IFDIR else { throw BridgeFailure.changed }
        try validate(owner:true,privateMode:privateMode)
    }
    package func identity() throws -> BridgeSpoolIdentity { try Self.identity(of:fd) }

    static func identity(of descriptor: Int32) throws -> BridgeSpoolIdentity {
        var f = stat()
        guard fstat(descriptor, &f) == 0 else { throw BridgeFailure.io }
        return .init(device:Int64(f.st_dev), inode:UInt64(f.st_ino), born:Int64(f.st_birthtimespec.tv_sec),
                     nanos:Int64(f.st_birthtimespec.tv_nsec))
    }

    /// Persistent inode; never unlink a lock file to release it. Retaining
    /// its descriptor fences cooperating processes even if one is suspended.
    package final class Lock: Sendable {
        private let fd: Int32
        private let name: String
        fileprivate init(_ fd: Int32, _ name: String) { self.fd = fd; self.name = name }
        deinit { close(fd) }

        package func check(in directory: BridgeDirectory) throws {
            var held = stat(), named = stat()
            guard fstat(fd,&held) == 0,
                  fstatat(directory.fd,name,&named,AT_SYMLINK_NOFOLLOW) == 0,
                  held.st_dev == named.st_dev, held.st_ino == named.st_ino,
                  held.st_mode & S_IFMT == S_IFREG, held.st_mode & 0o777 == 0o600,
                  held.st_uid == getuid(), held.st_nlink == 1 else { throw BridgeFailure.changed }
        }
    }

    package func lock(_ name: String) throws -> Lock {
        try Self.name(name)
        let file = openat(fd,name,O_RDWR | O_CREAT | O_NOFOLLOW | O_CLOEXEC | O_NONBLOCK,0o600)
        guard file >= 0 else { throw BridgeFailure.unsafeFile }
        let held = Lock(file,name)
        try held.check(in:self)
        guard flock(file,LOCK_EX | LOCK_NB) == 0 else { throw BridgeFailure.changed }
        try held.check(in:self)
        return held
    }

    /// The heartbeat can survive a dead reader. Observe kernel ownership
    /// of the already existing lease without creating or replacing it.
    package func hasActiveLock(_ name: String) throws -> Bool {
        try Self.name(name)
        let file = openat(fd,name,O_RDONLY | O_NOFOLLOW | O_CLOEXEC | O_NONBLOCK,0)
        guard file >= 0 else {
            if errno == ENOENT { return false }
            throw BridgeFailure.unsafeFile
        }
        let observed = Lock(file,name)
        try observed.check(in:self)
        // Two observers must not make one another look like a reader.
        // A shared probe conflicts only with the reader's exclusive lock.
        if flock(file,LOCK_SH | LOCK_NB) == 0 { return false }
        guard errno == EWOULDBLOCK else { throw BridgeFailure.changed }
        try observed.check(in:self)
        return true
    }

    package func touchHeartbeat(_ name: String, expected: File) throws {
        let f = openat(fd, name, O_WRONLY | O_CLOEXEC | O_NOFOLLOW | O_NONBLOCK, 0)
        guard f >= 0 else { throw BridgeFailure.changed }
        defer { close(f) }
        var st = stat()
        guard fstat(f,&st) == 0, st.st_ino == expected.inode, st.st_uid == getuid(),
              st.st_mode & S_IFMT == S_IFREG, st.st_mode & 0o777 == 0o600, st.st_nlink == 1,
              futimens(f,nil) == 0 else { throw BridgeFailure.changed }
    }

    package static func anchor(_ url: URL, privateMode: Bool = false) throws -> BridgeDirectory {
        guard url.isFileURL, url.path.hasPrefix("/") else { throw BridgeFailure.invalidPath }
        var dir = BridgeDirectory(open("/", dirFlags))
        guard dir.fd >= 0 else { throw BridgeFailure.io }
        let parts = url.path.split(separator: "/", omittingEmptySubsequences: true)
        guard !parts.isEmpty else { throw BridgeFailure.invalidPath }
        for part in parts { dir = try dir.child(String(part), ownership: false) }
        try dir.validate(owner: true, privateMode: privateMode)
        return dir
    }
    package static func name(_ value: String) throws {
        guard !value.isEmpty, value != ".", value != "..", value.utf8.count <= 255,
              !value.utf8.contains(0), !value.contains("/") else { throw BridgeFailure.invalidPath }
    }
    package func validate(owner: Bool, privateMode: Bool) throws {
        var info = stat()
        guard fstat(fd, &info) == 0, (info.st_mode & S_IFMT) == S_IFDIR,
              !owner || (info.st_uid == getuid() && info.st_mode & 0o022 == 0),
              !privateMode || info.st_mode & 0o777 == 0o700 else { throw BridgeFailure.unsafeFile }
    }
    package func child(_ name: String, create: Bool = false, ownership: Bool = true,
               privateMode: Bool = false) throws -> BridgeDirectory {
        try Self.name(name)
        if create, mkdirat(fd, name, 0o700) == -1, errno != EEXIST {
            throw errno == EPERM || errno == EACCES ? BridgeFailure.denied : .io
        }
        let next = openat(fd, name, Self.dirFlags, 0)
        guard next >= 0 else { throw Self.openFailure(errno) }
        let result = BridgeDirectory(next)
        try result.validate(owner: ownership, privateMode: privateMode)
        return result
    }

    package func checkPrivateChild(_ name: String, held: BridgeDirectory) throws {
        try Self.name(name)
        let expected = try held.identity()
        var current = stat()
        guard fstatat(fd,name,&current,AT_SYMLINK_NOFOLLOW) == 0,
              current.st_mode & S_IFMT == S_IFDIR, current.st_mode & 0o777 == 0o700,
              current.st_uid == getuid(),
              Int64(current.st_dev) == expected.device, UInt64(current.st_ino) == expected.inode,
              Int64(current.st_birthtimespec.tv_sec) == expected.born,
              Int64(current.st_birthtimespec.tv_nsec) == expected.nanos else { throw BridgeFailure.changed }
    }

    package struct File {
        package let data: Data
        package let mode: mode_t
        package let modified: Date
        package let inode: ino_t
        package let identity: BridgeSpoolIdentity
        let retention: Data?
    }
    package func read(_ name: String, limit: Int = 256 * 1024, privateMode: Bool = true) throws -> File? {
        try read(name,limit:limit,privateMode:privateMode,readRetention:false)
    }
    func read(_ name: String, limit: Int, privateMode: Bool = true, readRetention: Bool) throws -> File? {
        try Self.name(name)
        let file = openat(fd, name, O_RDONLY | O_NOFOLLOW | O_CLOEXEC | O_NONBLOCK, 0)
        guard file >= 0 else { if errno == ENOENT { return nil }; throw BridgeFailure.unsafeFile }
        defer { close(file) }
        var info = stat()
        guard fstat(file, &info) == 0, (info.st_mode & S_IFMT) == S_IFREG,
              info.st_uid == getuid(), info.st_nlink == 1,
              info.st_mode & 0o022 == 0,
              !privateMode || info.st_mode & 0o777 == 0o600 else { throw BridgeFailure.unsafeFile }
        guard info.st_size >= 0 && info.st_size <= limit else { throw BridgeFailure.tooLarge }
        var data = Data(); data.reserveCapacity(Int(info.st_size))
        var buffer = [UInt8](repeating: 0, count: 8192)
        while true {
            let count = Darwin.read(file, &buffer, buffer.count)
            if count == 0 { break }
            if count < 0 && errno == EINTR { continue }
            guard count > 0 else { throw BridgeFailure.io }
            guard data.count + count <= limit else { throw BridgeFailure.tooLarge }
            data.append(contentsOf: buffer.prefix(count))
        }
        var retention: Data?
        if readRetention {
            var bytes = [UInt8](repeating:0,count:RespondRetention.limit)
            let count = bytes.withUnsafeMutableBytes {
                fgetxattr(file,RespondRetention.attribute,$0.baseAddress,$0.count,0,0)
            }
            if count > 0 { retention = Data(bytes.prefix(count)) }
        }
        return File(data: data, mode: info.st_mode & 0o777,
                    modified: Date(timeIntervalSince1970: Double(info.st_mtimespec.tv_sec)
                                   + (readRetention ? Double(info.st_mtimespec.tv_nsec)/1e9 : 0)),
                    inode: info.st_ino,
                    identity: .init(device:Int64(info.st_dev),inode:UInt64(info.st_ino),
                                    born:Int64(info.st_birthtimespec.tv_sec),nanos:Int64(info.st_birthtimespec.tv_nsec)),
                    retention:retention)
    }

    package func put(_ data: Data, name: String, existing: File? = nil, mode: mode_t = 0o600) throws {
        try put(data,name:name,existing:existing,mode:mode,retention:nil)
    }
    @discardableResult
    func put(_ data: Data, name: String, existing: File? = nil, mode: mode_t = 0o600,
             retention: RespondRetention.Publication?) throws -> BridgeSpoolIdentity {
        try Self.name(name)
        let tmp = ".adb-" + UUID().uuidString + ".tmp"
        let file = openat(fd, tmp, O_WRONLY | O_CREAT | O_EXCL | O_CLOEXEC | O_NOFOLLOW, 0o600)
        guard file >= 0 else { throw errno == EPERM || errno == EACCES ? BridgeFailure.denied : .io }
        defer { close(file); unlinkat(fd, tmp, 0) }
        try data.withUnsafeBytes { buffer in
            guard let start = buffer.baseAddress else { return }
            var position = 0
            while position < data.count {
                let n = Darwin.write(file, start.advanced(by: position), data.count - position)
                if n == -1 && errno == EINTR { continue }
                guard n > 0 else { throw BridgeFailure.io }
                position += n
            }
        }
        guard fchmod(file, mode) == 0 else { throw BridgeFailure.io }
        if let retention { try RespondRetention.mark(retention,in:self,name:name,fd:file,data:data) }
        let identity = try Self.identity(of:file)
        if let existing {
            guard let current = try read(name, limit: max(data.count, existing.data.count), privateMode: false),
                  current.inode == existing.inode, current.mode == existing.mode, current.data == existing.data else { throw BridgeFailure.changed }
            guard renameat(fd, tmp, fd, name) == 0 else { throw BridgeFailure.io }
        } else {
            guard renameatx_np(fd, tmp, fd, name, UInt32(RENAME_EXCL)) == 0 else {
                throw errno == EEXIST ? BridgeFailure.changed : .io
            }
        }
        return identity
    }
    package func remove(_ name: String, previous: File) throws {
        guard let current = try read(name,limit:previous.data.count,privateMode:false),
              previous.identity == current.identity, previous.mode == current.mode, previous.data == current.data
        else { throw BridgeFailure.changed }
        guard unlinkat(fd,name,0) == 0 else { throw BridgeFailure.io }
    }

    /// The public name can change between a read and an unlink. Move exactly
    /// what was there to a fresh private name, then verify the moved object.
    func retire(_ name: String, as held: String, previous: File, revalidate: () throws -> Void) throws {
        try Self.name(name); try Self.name(held)
        let flags = UInt32(RENAME_EXCL | RENAME_NOFOLLOW_ANY)
        func matches(_ name: String) throws -> Bool {
            guard let file = try read(name,limit:previous.data.count,readRetention:true) else { return false }
            return previous.identity == file.identity && previous.data == file.data && previous.modified == file.modified
                && previous.retention != nil && previous.retention == file.retention
        }
        try revalidate()
        guard try matches(name) else { throw BridgeFailure.changed }
        try revalidate()
        guard renameatx_np(fd,name,fd,held,flags) == 0 else { throw BridgeFailure.changed }
        var removed = false
        defer {
            // Never replace a concurrent publication. In a collision keep both.
            if !removed { _ = renameatx_np(fd,held,fd,name,flags) }
        }
        try revalidate()
        guard try matches(held) else { throw BridgeFailure.changed }
        guard unlinkat(fd,held,0) == 0 else { throw BridgeFailure.io }
        removed = true
    }

    // One owner serializes cursor access and holds the pinned directory.
    final class Cursor: @unchecked Sendable {
        private let directory: UnsafeMutablePointer<DIR>
        fileprivate init(_ directory: UnsafeMutablePointer<DIR>) { self.directory = directory }
        deinit { closedir(directory) }

        func next(upTo limit: Int) -> (names: [String], finished: Bool) {
            var names: [String] = [], remaining = limit
            while remaining > 0 {
                guard let ent = readdir(directory) else { return (names,true) }
                let name = withUnsafePointer(to: &ent.pointee.d_name) {
                    $0.withMemoryRebound(to: CChar.self, capacity: Int(MAXPATHLEN)) { String(validatingCString: $0) }
                }
                if name == "." || name == ".." { continue }
                remaining -= 1 // Invalid names count toward the scan budget too.
                if let name { names.append(name) }
            }
            return (names,false)
        }
    }

    func cursor() throws -> Cursor {
        let descriptor = openat(fd, ".", Self.dirFlags, 0)
        guard descriptor >= 0 else { throw BridgeFailure.io }
        guard let dir = fdopendir(descriptor) else { close(descriptor); throw BridgeFailure.io }
        return Cursor(dir)
    }
    package func names(upTo limit: Int = .max) throws -> [String] {
        guard limit > 0 else { return [] }
        return try cursor().next(upTo:limit).names
    }
    package func stableLink(name: String, target: String) throws {
        try Self.name(name)
        if symlinkat(target, fd, name) == 0 { return }
        guard errno == EEXIST else { throw BridgeFailure.io }
        var buf = [UInt8](repeating: 0, count: Int(MAXPATHLEN))
        let n = readlinkat(fd, name, &buf, buf.count)
        guard n > 0, n < buf.count, String(decoding: buf.prefix(n), as: UTF8.self) == target else {
            throw BridgeFailure.unowned
        }
    }
    package func linkTarget(_ name: String) throws -> String? {
        try Self.name(name)
        var st = stat()
        if fstatat(fd,name,&st,AT_SYMLINK_NOFOLLOW) != 0 {
            if errno == ENOENT {return nil}; throw BridgeFailure.io
        }
        guard st.st_mode & S_IFMT == S_IFLNK, st.st_uid == getuid() else {throw BridgeFailure.unowned}
        var bytes = [UInt8](repeating:0,count:Int(MAXPATHLEN))
        let n = readlinkat(fd,name,&bytes,bytes.count)
        guard n>0, n<bytes.count, let target = String(bytes: bytes.prefix(n),encoding:.utf8) else {throw BridgeFailure.unowned}
        return target
    }
    package func repairStableLink(name:String, target:String, previous:String?) throws {
        guard try linkTarget(name) == previous else {throw BridgeFailure.changed}
        guard let previous, previous != target else {try stableLink(name:name,target:target); return}
        // Keep a changed user-owned symlink as a backup; never displace a
        // regular file, and never follow or execute the displaced target.
        let backup = name + ".adb-backup-" + UUID().uuidString
        guard renameatx_np(fd,name,fd,backup,UInt32(RENAME_EXCL))==0 else {throw BridgeFailure.io}
        do { try stableLink(name:name,target:target) }
        catch { _ = renameatx_np(fd,backup,fd,name,UInt32(RENAME_EXCL)); throw error }
    }
    package func removeStableLink(name: String, target: String) throws {
        try Self.name(name)
        var bytes = [UInt8](repeating: 0, count: Int(MAXPATHLEN))
        let n = readlinkat(fd, name, &bytes, bytes.count)
        guard n > 0, n < bytes.count, String(decoding: bytes.prefix(n), as: UTF8.self) == target else { return }
        guard unlinkat(fd, name, 0) == 0 || errno == ENOENT else { throw BridgeFailure.io }
    }
}
