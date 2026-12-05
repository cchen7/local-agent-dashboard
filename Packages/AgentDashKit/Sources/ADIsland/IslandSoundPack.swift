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
              manifest.version == 1, validName(manifest.name), validKeys(manifest.sounds.keys) else {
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
        // Header checks keep a forgiving decoder from accepting truncated
        // or mislabeled containers, and bound every chunk before decoding.
        guard bytes.count >= 12, length(at:4) == bytes.count - 8,
              kind == .wav ? tag("RIFF",at:0) && tag("WAVE",at:8) : tag("FORM",at:0) && tag("AIFF",at:8) else {
            throw IslandSoundPackError.invalidFile
        }
        var offset = 12
        var chunkCount = 0
        var sawFormat = false, sawSamples = false
        while offset < bytes.count {
            chunkCount += 1
            guard chunkCount <= 4096, offset + 8 <= bytes.count else { throw IslandSoundPackError.invalidFile }
            let count = length(at:offset + 4)
            let padded = count + count % 2
            guard padded <= bytes.count - offset - 8 else { throw IslandSoundPackError.invalidFile }
            if tag(kind == .wav ? "fmt " : "COMM",at:offset) {
                guard !sawFormat, count >= (kind == .wav ? 16 : 18) else { throw IslandSoundPackError.invalidFile }
                sawFormat = true
            }
            if tag(kind == .wav ? "data" : "SSND",at:offset) {
                guard !sawSamples, count > (kind == .wav ? 0 : 8) else { throw IslandSoundPackError.invalidFile }
                sawSamples = true
            }
            offset += 8 + padded
        }
        guard sawFormat, sawSamples, let player = try? AVAudioPlayer(data:data),
              player.numberOfChannels > 0 else { throw IslandSoundPackError.invalidFile }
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
    private var file: URL { directory.appendingPathComponent(leaf) }

    public init(directory: URL) { self.directory = directory }

    public func load() throws -> IslandSoundPack? {
        guard FileManager.default.fileExists(atPath:file.path) else { return nil }
        do {
            let root = try SourceFileReader.directoryIdentity(root:directory,requiringLocalVolume:true)
            let bytes = try IslandSoundPack.read(root:directory,leaf:leaf,identity:root,
                                                 limit:IslandSoundPack.maximumStored,unreadable:.storage)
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
            try FileManager.default.createDirectory(at:directory,withIntermediateDirectories:true,
                                                    attributes:[.posixPermissions:0o700])
            _ = try SourceFileReader.directoryIdentity(root:directory,requiringLocalVolume:true)
            try bytes.write(to:file,options:.atomic)
        } catch { throw IslandSoundPackError.storage }
    }

    public func restoreBuiltIn() throws {
        // Intentionally unlink only this exact leaf, never a directory tree.
        guard unlink(file.path(percentEncoded:false)) == 0 || errno == ENOENT else {
            throw IslandSoundPackError.storage
        }
    }
}
