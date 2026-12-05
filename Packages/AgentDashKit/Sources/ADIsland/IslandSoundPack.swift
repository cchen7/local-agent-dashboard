import ADCore
import AVFAudio
import Darwin
import Foundation

public enum IslandSoundEvent: String, CaseIterable, Sendable {
    case approval, question, planReady, done, failed, started
}

public enum IslandSoundPackError: Error, Equatable, Sendable {
    case manifest, invalidFile, duration, size, storage
}

public struct IslandSoundPack: Codable, Sendable {
    private enum AudioKind: String, Codable {
        case wav, aiff
    }

    private struct Clip: Codable, Sendable {
        let kind: AudioKind
        let data: Data
    }

    private struct Manifest: Decodable {
        let version: Int
        let name: String
        let sounds: [String:String]
    }

    private static let maximumClip = 4 * 1024 * 1024
    private static let maximumTotal = 12 * 1024 * 1024
    fileprivate static let maximumStored = maximumTotal + 32 * 1024
    private let version: Int
    public let name: String
    private let clips: [String:Clip]

    public func audio(for event: IslandSoundEvent) -> Data? { clips[event.rawValue]?.data }

    public static func importFolder(_ root: URL) throws -> Self {
        guard let identity = try? SourceFileReader.directoryIdentity(root:root,requiringLocalVolume:true) else {
            throw IslandSoundPackError.invalidFile
        }
        let manifestData = try read(root:root,leaf:"manifest.json",identity:identity,limit:8 * 1024,unreadable:.manifest)
        guard let manifest = try? JSONDecoder().decode(Manifest.self,from:manifestData),
              manifest.version == 1, validName(manifest.name), validKeys(manifest.sounds.keys),
              hasUniqueManifestKeys(manifestData,events:manifest.sounds.count) else {
            throw IslandSoundPackError.manifest
        }
        var clips: [String:Clip] = [:]
        var total = 0
        for (event, leaf) in manifest.sounds {
            guard let kind = kind(for:leaf) else { throw IslandSoundPackError.invalidFile }
            let bytes = try read(root:root,leaf:leaf,identity:identity,limit:maximumClip,unreadable:.invalidFile)
            total += bytes.count
            guard total <= maximumTotal else { throw IslandSoundPackError.size }
            try validateAudio(bytes, as:kind)
            clips[event] = .init(kind:kind,data:bytes)
        }
        return .init(version:1,name:manifest.name,clips:clips)
    }

    fileprivate func validateStored() throws {
        guard version == 1, Self.validName(name), Self.validKeys(clips.keys),
              clips.values.allSatisfy({ $0.data.count <= Self.maximumClip }),
              clips.values.reduce(0, { $0 + $1.data.count }) <= Self.maximumTotal else {
            throw IslandSoundPackError.storage
        }
        for clip in clips.values { try Self.validateAudio(clip.data, as:clip.kind) }
    }

    private static func validName(_ name: String) -> Bool {
        !name.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty && name.utf8.count <= 120
            && !name.unicodeScalars.contains(where:CharacterSet.controlCharacters.contains)
    }

    private static func validKeys(_ keys: some Collection<String>) -> Bool {
        !keys.isEmpty && keys.count <= IslandSoundEvent.allCases.count
            && keys.allSatisfy { IslandSoundEvent(rawValue:$0) != nil }
    }

    private static func hasUniqueManifestKeys(_ data: Data, events: Int) -> Bool {
        guard let source = String(data:data,encoding:.utf8),
              let object = (try? JSONSerialization.jsonObject(with:data)) as? [String:Any],
              Set(object.keys) == Set(["version","name","sounds"]) else { return false }
        // The typed grammar has only these two flat objects and string/integer
        // values. Each key adds one unquoted colon, even if a decoder discards
        // a duplicate key. Quoted colons and escapes cannot affect this count.
        var separators = 0, quoted = false, escaped = false
        for byte in source.utf8 {
            if escaped { escaped = false; continue }
            if byte == 0x22 { quoted.toggle() }
            else if quoted && byte == 0x5C { escaped = true }
            else if !quoted && byte == 0x3A { separators += 1 }
        }
        return separators == 3 + events
    }

    private static func kind(for leaf: String) -> AudioKind? {
        guard !leaf.isEmpty, leaf.utf8.count <= 160, !leaf.utf8.contains(0x2F), !leaf.utf8.contains(0x5C),
              !leaf.unicodeScalars.contains(where:CharacterSet.controlCharacters.contains) else { return nil }
        switch (leaf as NSString).pathExtension.lowercased() {
        case "wav": return .wav
        case "aif", "aiff": return .aiff
        default: return nil
        }
    }

    fileprivate static func read(root: URL, leaf: String, identity: SourceFileReader.DirectoryIdentity,
                                 limit: Int, unreadable: IslandSoundPackError) throws -> Data {
        do {
            let file = try SourceFileReader(root:root,relativePath:leaf,expectedRoot:identity)
            let snapshot = try file.snapshot()
            guard snapshot.size <= Int64(limit) else { throw IslandSoundPackError.size }
            var bytes = Data()
            bytes.reserveCapacity(Int(snapshot.size))
            while bytes.count < Int(snapshot.size) {
                let part = try file.read(upToCount:Int(snapshot.size) - bytes.count,offset:Int64(bytes.count))
                guard !part.isEmpty else { throw unreadable }
                bytes.append(part)
            }
            guard try file.snapshot() == snapshot, try file.read(upToCount:1,offset:snapshot.size).isEmpty else {
                throw unreadable
            }
            return bytes
        } catch let error as IslandSoundPackError {
            throw error
        } catch {
            throw unreadable
        }
    }

    private static func validateAudio(_ data: Data, as kind: AudioKind) throws {
        let bytes = Array(data)
        func tag(_ text: String, at offset: Int) -> Bool {
            bytes[offset..<offset+4].elementsEqual(text.utf8)
        }
        func length(at offset: Int) -> Int {
            let order = kind == .wav ? [3,2,1,0] : [0,1,2,3]
            return order.reduce(0) { ($0 << 8) | Int(bytes[offset + $1]) }
        }
        func short(at offset: Int) -> Int {
            let first = Int(bytes[offset]), second = Int(bytes[offset + 1])
            return kind == .wav ? (second << 8) | first : (first << 8) | second
        }
        // Header checks keep a forgiving decoder from accepting truncated
        // or mislabeled containers, and bound every chunk before decoding.
        guard bytes.count >= 12, length(at:4) == bytes.count - 8,
              kind == .wav ? tag("RIFF",at:0) && tag("WAVE",at:8) : tag("FORM",at:0) && tag("AIFF",at:8) else {
            throw IslandSoundPackError.invalidFile
        }
        var offset = 12
        var chunkCount = 0
        var frames: Int?, alignment: Int?, sampleBytes: Int?
        var channels = 0
        while offset < bytes.count {
            chunkCount += 1
            guard chunkCount <= 4096, offset + 8 <= bytes.count else { throw IslandSoundPackError.invalidFile }
            let count = length(at:offset + 4)
            let padded = count + count % 2
            guard padded <= bytes.count - offset - 8 else { throw IslandSoundPackError.invalidFile }
            let payload = offset + 8
            if tag(kind == .wav ? "fmt " : "COMM",at:offset) {
                guard alignment == nil, count >= (kind == .wav ? 16 : 18) else { throw IslandSoundPackError.invalidFile }
                if kind == .wav {
                    let type = short(at:payload), rate = length(at:payload + 4)
                    channels = short(at:payload + 2)
                    let block = short(at:payload + 12), bits = short(at:payload + 14)
                    guard channels > 0, rate > 0, block > 0, length(at:payload + 8) > 0
                    else { throw IslandSoundPackError.invalidFile }
                    var encoding = type
                    if type == 0xFFFE {
                        guard count >= 40, short(at:payload + 16) >= 22 else { throw IslandSoundPackError.invalidFile }
                        encoding = length(at:payload + 24)
                    }
                    if encoding == 1 || encoding == 3 {
                        guard bits > 0, channels * ((bits + 7) / 8) == block,
                              rate * block == length(at:payload + 8) else { throw IslandSoundPackError.invalidFile }
                    }
                    alignment = block
                } else {
                    channels = short(at:payload)
                    let frameCount = length(at:payload + 2), bits = short(at:payload + 6)
                    guard channels > 0, frameCount > 0, bits > 0 else { throw IslandSoundPackError.invalidFile }
                    alignment = channels * ((bits + 7) / 8)
                    frames = frameCount
                }
            }
            if tag(kind == .wav ? "data" : "SSND",at:offset) {
                guard sampleBytes == nil, count > (kind == .wav ? 0 : 8) else { throw IslandSoundPackError.invalidFile }
                let leading = kind == .wav ? 0 : 8 + length(at:payload)
                guard leading < count else { throw IslandSoundPackError.invalidFile }
                sampleBytes = count - leading
            }
            offset += 8 + padded
        }
        guard let alignment, let sampleBytes, sampleBytes % alignment == 0,
              frames.map({ $0 == sampleBytes / alignment }) ?? true,
              let player = try? AVAudioPlayer(data:data), player.numberOfChannels == channels
        else { throw IslandSoundPackError.invalidFile }
        guard player.duration.isFinite, player.duration > 0, player.duration <= 2 else {
            throw IslandSoundPackError.duration
        }
    }
}

/// One atomic snapshot in the caller's private App storage. No source path
/// is persisted. An invalid replacement never reaches the active file.
public struct IslandSoundPackStorage: Sendable {
    private let directory: URL
    private let leaf = "active.plist"

    public init(directory: URL) { self.directory = directory }

    public func load() throws -> IslandSoundPack? {
        guard let fd = try openStorage() else { return nil }
        defer { close(fd) }
        let input = openat(fd,leaf,O_RDONLY | O_CLOEXEC | O_NOFOLLOW | O_NONBLOCK)
        if input < 0, errno == ENOENT { return nil }
        guard input >= 0 else { throw IslandSoundPackError.storage }
        let reader = FileHandle(fileDescriptor:input,closeOnDealloc:true)
        defer { try? reader.close() }
        do {
            var status = stat()
            guard fstat(input,&status) == 0, status.st_mode & S_IFMT == S_IFREG,
                  (1...Int64(IslandSoundPack.maximumStored)).contains(status.st_size) else {
                throw IslandSoundPackError.storage
            }
            let size = Int(status.st_size)
            guard let bytes = try reader.read(upToCount:size + 1), bytes.count == size else {
                throw IslandSoundPackError.storage
            }
            let pack = try PropertyListDecoder().decode(IslandSoundPack.self,from:bytes)
            try pack.validateStored()
            return pack
        } catch { throw IslandSoundPackError.storage }
    }

    public func install(_ pack: IslandSoundPack) throws {
        do {
            try pack.validateStored()
            let encoder = PropertyListEncoder()
            encoder.outputFormat = .binary
            let bytes = try encoder.encode(pack)
            guard bytes.count <= IslandSoundPack.maximumStored else { throw IslandSoundPackError.storage }
            guard let fd = try openStorage(creating:true) else { throw IslandSoundPackError.storage }
            defer { close(fd) }
            let staging = ".staging-" + UUID().uuidString
            let output = openat(fd,staging,O_WRONLY | O_CREAT | O_EXCL | O_CLOEXEC | O_NOFOLLOW,0o600)
            guard output >= 0 else { throw IslandSoundPackError.storage }
            defer { _ = unlinkat(fd,staging,0) }
            let writer = FileHandle(fileDescriptor:output,closeOnDealloc:true)
            try writer.write(contentsOf:bytes)
            try writer.synchronize()
            try writer.close()
            guard renameat(fd,staging,fd,leaf) == 0 else { throw IslandSoundPackError.storage }
        } catch { throw IslandSoundPackError.storage }
    }

    public func restoreBuiltIn() throws {
        guard let fd = try openStorage() else { return }
        defer { close(fd) }
        // Never follow a replaced storage folder or remove a directory tree.
        guard unlinkat(fd,leaf,0) == 0 || errno == ENOENT else {
            throw IslandSoundPackError.storage
        }
    }

    private func openStorage(creating: Bool = false) throws -> Int32? {
        var path = directory.path(percentEncoded:false)
        let host = directory.host(percentEncoded:false)?.lowercased()
        guard directory.isFileURL, host == nil || host == "" || host == "localhost",
              path.hasPrefix("/"), !path.utf8.contains(0) else { throw IslandSoundPackError.storage }
        // Darwin's top-level aliases are used by the system's temporary
        // directory API. Map only these aliases, never an arbitrary symlink.
        if path.hasPrefix("/var/") || path.hasPrefix("/tmp/") { path = "/private" + path }
        let parts = path.utf8.split(separator:0x2F).map { String(decoding:$0,as:UTF8.self) }
        guard !parts.isEmpty, parts.allSatisfy({ $0 != "." && $0 != ".." }) else { throw IslandSoundPackError.storage }
        let flags = O_EXEC | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC | O_NONBLOCK
        func isLocal(_ fd: Int32) -> Bool {
            var volume = statfs()
            return fstatfs(fd,&volume) == 0 && volume.f_flags & UInt32(MNT_LOCAL) != 0
        }
        var current = open("/",flags)
        guard current >= 0 else { throw IslandSoundPackError.storage }
        // Pin every parent before opening the next leaf. O_NOFOLLOW on a
        // whole path alone does not reject a symlink in an ancestor.
        for component in parts {
            guard isLocal(current) else { close(current); throw IslandSoundPackError.storage }
            var next = openat(current,component,flags)
            if next < 0, errno == ENOENT {
                guard creating else { close(current); return nil }
                guard mkdirat(current,component,0o700) == 0 || errno == EEXIST else {
                    close(current); throw IslandSoundPackError.storage
                }
                next = openat(current,component,flags)
            }
            close(current)
            guard next >= 0 else { throw IslandSoundPackError.storage }
            current = next
        }
        guard isLocal(current) else { close(current); throw IslandSoundPackError.storage }
        return current
    }
}
