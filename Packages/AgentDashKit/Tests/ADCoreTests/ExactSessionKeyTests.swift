import ADCore
import Testing

private struct Row: Identifiable {
    let id: SessionKey
    let title: String
}

private let composed = SessionKey(agent: .claudeCode, nativeID: "prompt-history:/work/caf\u{E9}")
private let decomposed = SessionKey(agent: .claudeCode, nativeID: "prompt-history:/work/cafe\u{301}")

@Test("NFR-2: session keys that differ only by normalization stay apart by bytes, other keys match as before")
func exactSessionKeyComparesIdBytes() {
    #expect(composed == decomposed)
    #expect(!composed.nativeID.utf8.elementsEqual(decomposed.nativeID.utf8))
    #expect(composed.exact != decomposed.exact)
    #expect(composed.exact == SessionKey(agent: .claudeCode, nativeID: "prompt-history:/work/caf\u{E9}").exact)
    #expect(composed.exact != SessionKey(agent: .codex, nativeID: composed.nativeID).exact)

    let both: Set = [composed.exact, decomposed.exact]
    #expect(both.count == 2)
    #expect(Set([composed.exact, composed.exact]).count == 1)
    // The wrapper hands back the bytes it was given, not a normalized spelling.
    let bytes = both.map { Array($0.key.nativeID.utf8) }
    #expect(bytes.contains(Array(composed.nativeID.utf8)) && bytes.contains(Array(decomposed.nativeID.utf8)))
}

@Test("NFR-2: a lookup by exact id keeps both normalization twins and resolves each key to its own item")
func exactLookupKeepsNormalizationTwins() {
    let rows = [Row(id: composed, title: "Composed twin"), Row(id: decomposed, title: "Decomposed twin")]
    // The unwrapped key merges the twins (this is what made the first one win).
    #expect(Dictionary(rows.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first }).count == 1)

    let lookup = rows.keyedByExactID()
    #expect(lookup.count == 2)
    #expect(lookup[composed.exact]?.title == "Composed twin")
    #expect(lookup[decomposed.exact]?.title == "Decomposed twin")
    // A selection that carries the second twin's bytes finds the second twin.
    let selected: SessionKey? = rows[1].id
    #expect(selected.flatMap { lookup[$0.exact] }?.title == "Decomposed twin")
    #expect(lookup[SessionKey(agent: .codex, nativeID: composed.nativeID).exact] == nil)
}

@Test("NFR-2: byte-identical duplicates keep the first item and do not trap")
func exactLookupKeepsFirstOfByteIdenticalDuplicates() {
    let rows = [Row(id: composed, title: "First"), Row(id: composed, title: "Second")]
    let lookup = rows.keyedByExactID()
    #expect(lookup.count == 1 && lookup[composed.exact]?.title == "First")
    #expect([Row]().keyedByExactID().isEmpty)
}
