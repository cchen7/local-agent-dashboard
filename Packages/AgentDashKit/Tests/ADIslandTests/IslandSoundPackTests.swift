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
