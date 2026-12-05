import ADIsland
import Foundation
import Testing

private func pcm(frames: Int, aiff: Bool = false) -> Data {
    func four(_ text: String) -> Data { Data(text.utf8) }
    func value<T: FixedWidthInteger>(_ number: T) -> Data {
        withUnsafeBytes(of:aiff ? number.bigEndian : number.littleEndian) { Data($0) }
    }
    let audio = Data(repeating:0,count:frames * 2)
    if aiff {
        // 8,000 Hz in the AIFF 80-bit extended float representation.
        let rate = Data([0x40,0x0B,0xFA,0,0,0,0,0,0,0])
        let format = four("COMM") + value(UInt32(18)) + value(UInt16(1)) + value(UInt32(frames))
            + value(UInt16(16)) + rate
        let samples = four("SSND") + value(UInt32(audio.count + 8)) + value(UInt32(0)) + value(UInt32(0)) + audio
        return four("FORM") + value(UInt32(4 + format.count + samples.count)) + four("AIFF") + format + samples
    }
    let format = four("fmt ") + value(UInt32(16)) + value(UInt16(1)) + value(UInt16(1))
        + value(UInt32(8_000)) + value(UInt32(16_000)) + value(UInt16(2)) + value(UInt16(16))
    let samples = four("data") + value(UInt32(audio.count)) + audio
    return four("RIFF") + value(UInt32(4 + format.count + samples.count)) + four("WAVE") + format + samples
}

private struct SoundPackFixture {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent("island-sound-test-" + UUID().uuidString)
    var source: URL { root.appendingPathComponent("source") }
    var storage: IslandSoundPackStorage { .init(directory:root.appendingPathComponent("installed")) }

    init() throws {
        try FileManager.default.createDirectory(at:source,withIntermediateDirectories:true)
    }

    func manifest(_ sounds: [String:String], version: Int = 1, name: String = "Whistle") throws {
        let object: [String:Any] = ["version":version,"name":name,"sounds":sounds]
        try JSONSerialization.data(withJSONObject:object).write(to:source.appendingPathComponent("manifest.json"))
    }
}

@Test("ISL-64: WAV and AIFF are copied; missing events fall back and restore clears the copy")
func soundPackSurvivesItsSourceAndCanBeRestored() throws {
    let fixture = try SoundPackFixture()
    defer { try? FileManager.default.removeItem(at:fixture.root) }
    let wav = pcm(frames:800), aiff = pcm(frames:16_000,aiff:true)
    try wav.write(to:fixture.source.appendingPathComponent("done.wav"))
    try aiff.write(to:fixture.source.appendingPathComponent("failed.aif"))
    try fixture.manifest(["done":"done.wav","failed":"failed.aif"])
    let pack = try IslandSoundPack.importFolder(fixture.source)
    try fixture.storage.install(pack)
    try FileManager.default.removeItem(at:fixture.source)
    let restored = try fixture.storage.load()
    let reloaded = try #require(restored)
    #expect(reloaded.name == "Whistle")
    #expect(reloaded.audio(for:.done) == wav && reloaded.audio(for:.failed) == aiff)
    #expect(reloaded.audio(for:.started) == nil)
    try fixture.storage.restoreBuiltIn()
    #expect(try fixture.storage.load() == nil)
}

@Test("ISL-64: overlong and truncated files cannot replace the installed sound")
func badAudioLeavesTheInstalledPackIntact() throws {
    let fixture = try SoundPackFixture()
    defer { try? FileManager.default.removeItem(at:fixture.root) }
    let good = pcm(frames:800), file = fixture.source.appendingPathComponent("done.wav")
    try fixture.manifest(["done":"done.wav"])
    try good.write(to:file)
    try fixture.storage.install(IslandSoundPack.importFolder(fixture.source))
    try pcm(frames:16_001).write(to:file)
    #expect(throws:IslandSoundPackError.duration) { try IslandSoundPack.importFolder(fixture.source) }
    try good.dropLast(10).write(to:file)
    #expect(throws:IslandSoundPackError.invalidFile) { try IslandSoundPack.importFolder(fixture.source) }
    #expect(try fixture.storage.load()?.audio(for:.done) == good)
}

@Test("ISL-64: unsupported manifest, traversal and symlinked audio are rejected")
func soundPackCannotReadOutsideItsSelectedFolder() throws {
    let fixture = try SoundPackFixture()
    defer { try? FileManager.default.removeItem(at:fixture.root) }
    let external = fixture.root.appendingPathComponent("external.wav")
    try pcm(frames:40).write(to:external)
    try fixture.manifest(["done":"../external.wav"])
    #expect(throws:IslandSoundPackError.invalidFile) { try IslandSoundPack.importFolder(fixture.source) }
    try FileManager.default.createSymbolicLink(at:fixture.source.appendingPathComponent("done.wav"),withDestinationURL:external)
    try fixture.manifest(["done":"done.wav"])
    #expect(throws:IslandSoundPackError.invalidFile) { try IslandSoundPack.importFolder(fixture.source) }
    try fixture.manifest(["unknown":"done.wav"])
    #expect(throws:IslandSoundPackError.manifest) { try IslandSoundPack.importFolder(fixture.source) }
    try fixture.manifest(["done":"done.wav"],version:2)
    #expect(throws:IslandSoundPackError.manifest) { try IslandSoundPack.importFolder(fixture.source) }
}

@Test("ISL-64: JSON duplicate keys are rejected even when the first value would work")
func soundPackRejectsAmbiguousManifest() throws {
    let fixture = try SoundPackFixture()
    defer { try? FileManager.default.removeItem(at:fixture.root) }
    try pcm(frames:40).write(to:fixture.source.appendingPathComponent("done.wav"))
    let manifest = fixture.source.appendingPathComponent("manifest.json")
    for contents in [
        #"{"version":1,"version":9,"name":"Fixture","sounds":{"done":"done.wav"}}"#,
        #"{"version":1,"name":"Fixture","sounds":{"done":"done.wav","\u0064one":"../outside.wav"}}"#
    ] {
        try Data(contents.utf8).write(to:manifest)
        #expect(throws:IslandSoundPackError.manifest) { try IslandSoundPack.importFolder(fixture.source) }
    }
}

@Test("ISL-64: mismatched audio frames are rejected even if the player reports a valid duration")
func soundPackRejectsBadFrameMetadata() throws {
    let fixture = try SoundPackFixture()
    defer { try? FileManager.default.removeItem(at:fixture.root) }
    func little32(_ value: UInt32) -> Data { withUnsafeBytes(of:value.littleEndian) { Data($0) } }
    var stereo = pcm(frames:800)
    stereo[22] = 2 // Two 16-bit channels are four bytes per frame.
    stereo.replaceSubrange(28..<32,with:little32(32_000))
    stereo[32] = 4
    // Keep both RIFF sizes valid while adding only half a stereo frame.
    stereo.replaceSubrange(4..<8,with:little32(UInt32(stereo.count - 6)))
    stereo.replaceSubrange(40..<44,with:little32(1602))
    stereo.append(contentsOf:[0,0])
    var badAlignment = pcm(frames:800)
    badAlignment[32] = 3
    try fixture.manifest(["done":"done.wav"])
    for data in [stereo,badAlignment] {
        try data.write(to:fixture.source.appendingPathComponent("done.wav"))
        #expect(throws:IslandSoundPackError.invalidFile) { try IslandSoundPack.importFolder(fixture.source) }
    }
    var aiff = pcm(frames:800,aiff:true)
    aiff.replaceSubrange(22..<26,with:Data([0,0,2,88])) // COMM claims 600 frames, SSND contains 800.
    try aiff.write(to:fixture.source.appendingPathComponent("done.aiff"))
    try fixture.manifest(["done":"done.aiff"])
    #expect(throws:IslandSoundPackError.invalidFile) { try IslandSoundPack.importFolder(fixture.source) }
}

@Test("ISL-64: a symlinked storage folder cannot replace or unlink another directory's file")
func soundPackStorageDoesNotFollowReplacedDirectory() throws {
    let fixture = try SoundPackFixture()
    defer { try? FileManager.default.removeItem(at:fixture.root) }
    try pcm(frames:40).write(to:fixture.source.appendingPathComponent("done.wav"))
    try fixture.manifest(["done":"done.wav"])
    let pack = try IslandSoundPack.importFolder(fixture.source)
    let other = fixture.root.appendingPathComponent("other")
    try FileManager.default.createDirectory(at:other,withIntermediateDirectories:false)
    let file = other.appendingPathComponent("active.plist"), marker = Data("must remain".utf8)
    try marker.write(to:file)
    try FileManager.default.createSymbolicLink(at:fixture.root.appendingPathComponent("installed"),withDestinationURL:other)
    #expect(throws:IslandSoundPackError.storage) { try fixture.storage.install(pack) }
    #expect(throws:IslandSoundPackError.storage) { try fixture.storage.restoreBuiltIn() }
    #expect(try Data(contentsOf:file) == marker)
}

@Test("ISL-64: app storage operations reject links in any ancestor, not just at the leaf")
func soundPackStorageRejectsSymlinkedAncestors() throws {
    let fixture = try SoundPackFixture()
    defer { try? FileManager.default.removeItem(at:fixture.root) }
    let other = fixture.root.appendingPathComponent("real")
    let contained = other.appendingPathComponent("sounds")
    try FileManager.default.createDirectory(at:contained,withIntermediateDirectories:true)
    let file = contained.appendingPathComponent("active.plist"), marker = Data("must remain".utf8)
    try marker.write(to:file)
    let link = fixture.root.appendingPathComponent("linked-parent")
    try FileManager.default.createSymbolicLink(at:link,withDestinationURL:other)
    let storage = IslandSoundPackStorage(directory:link.appendingPathComponent("sounds"))
    try pcm(frames:40).write(to:fixture.source.appendingPathComponent("done.wav"))
    try fixture.manifest(["done":"done.wav"])
    let pack = try IslandSoundPack.importFolder(fixture.source)
    #expect(throws:IslandSoundPackError.storage) { try storage.install(pack) }
    #expect(throws:IslandSoundPackError.storage) { try storage.load() }
    #expect(throws:IslandSoundPackError.storage) { try storage.restoreBuiltIn() }
    #expect(try Data(contentsOf:file) == marker)
}
