import CryptoKit
import Foundation

/// A snapshot of the immutable source text. Both indexes use identical boundaries.
/// Only local, opaque identifiers are persisted. Prompts use batch-relative numbers.
struct MaterialLibrary {
    struct Part {
        let document: UUID
        let name: String
        let start: Int
        let sections: [String]
        let revision: String
        var id: String { document.uuidString + "-" + String(start) }
        var cost: Int { sections.reduce(0) { $0 + $1.count + 8 } + name.count }
    }

    let parts: [Part]

    init(_ files: [Material]) {
        var result: [Part] = []
        var labels: [String: Int] = [:]
        for file in files {
            if Task.isCancelled { break }
            let prefix = String(file.name.suffix(120))
            labels[prefix, default: 0] += 1
            let count = labels[prefix]!
            let label = count > 1 ? "\(prefix) (\(count))" : prefix
            let revision = Self.revision(file)
            var sections: [String] = []
            var start = 0
            var characters = 0
            func finish() {
                if !sections.isEmpty {
                    result.append(
                        Part(document: file.id, name: label, start: start, sections: sections, revision: revision))
                    start += sections.count
                    sections = []
                    characters = 0
                }
            }
            for section in MaterialIndex.sections(file.text) {
                if characters + section.count > 16_000 { finish() }
                sections.append(section)
                characters += section.count
            }
            finish()
        }
        parts = result
    }

    static func revision(_ file: Material) -> String {
        var hash = SHA256()
        hash.update(data: Data(file.name.utf8))
        hash.update(data: Data([0]))
        hash.update(data: Data(file.text.utf8))
        return Data(hash.finalize()).base64EncodedString()
    }
}

/// The on-disk wiki is a derived, per-collection artifact. Neither a generated
/// sentence nor a cross-reference is a source that the answering model can cite.
struct WikiBook: Codable, Equatable {
    struct Note: Codable, Equatable {
        let document: UUID
        let revision: String
        let start: Int
        let anchor: Int
        let name: String
        let title: String
        let topic: String
        let summary: String
        let terms: [String]
        let queries: [String]
        var id: String { document.uuidString + "-" + String(start) }
        var topicKey: String { topic.normalized.compactSpaces }
        var concepts: Set<String> { Set(terms.map { $0.normalized.compactSpaces }).union([topicKey]) }
        var words: String { ([title, topic, summary] + terms + queries).joined(separator: " ") }
    }

    struct Group: Equatable {
        let topic: String
        let members: [String]
        var id: String { members.joined(separator: ",") }
    }

    struct Synthesis: Codable, Equatable {
        let members: [String]
        let summary: String
        let conflict: String
    }

    struct Operation: Codable, Equatable {
        let date: Date
        let added: Int
        let removed: Int
        let compared: Int
    }

    var version = 1
    var notes: [String: Note] = [:]
    var syntheses: [String: Synthesis] = [:]
    var log: [Operation] = []

    var groups: [Group] {
        let topics = Dictionary(grouping: notes.values, by: \.topicKey)
        return topics.keys.sorted().flatMap { topic -> [Group] in
            let all = topics[topic]!.sorted { $0.id < $1.id }
            guard all.count > 1 else { return [] }
            // Bound every comparison. Avoid a one-item final group when possible.
            let groups = (all.count + 23) / 24
            return (0..<groups).map { i in
                let range = (i * all.count / groups)..<((i + 1) * all.count / groups)
                return Group(topic: all[0].topic, members: all[range].map(\.id))
            }
        }
    }

    var missingGroups: [Group] { groups.filter { syntheses[$0.id] == nil } }

    func batches(_ library: MaterialLibrary) -> [[MaterialLibrary.Part]] {
        var batches: [[MaterialLibrary.Part]] = []
        var batch: [MaterialLibrary.Part] = []
        var size = 0
        for part in library.parts where notes[part.id]?.revision != part.revision {
            let cost = part.cost
            if !batch.isEmpty && (batch.count >= 12 || size + cost > 22_000) {
                batches.append(batch)
                batch = []
                size = 0
            }
            batch.append(part)
            size += cost
        }
        if !batch.isEmpty { batches.append(batch) }
        return batches
    }

    /// The caller can resume even after a crash between source and wiki writes.
    /// Forget all summaries that depended on removed or edited material.
    mutating func reconcile(_ library: MaterialLibrary) {
        if version != 1 {
            self = WikiBook()
            return
        }
        guard !notes.isEmpty || !syntheses.isEmpty else { return }
        let prior = notes.count
        var kept: [String: Note] = [:]
        for p in library.parts {
            guard let note = notes[p.id], note.id == p.id, note.revision == p.revision,
                p.sections.indices.contains(note.anchor)
            else { continue }
            kept[p.id] = note
        }
        notes = kept
        trimSyntheses()
        if notes.count < prior {
            log.append(Operation(date: Date(), added: 0, removed: prior - notes.count, compared: 0))
        }
    }

    private mutating func trimSyntheses() {
        let current = Set(groups.map(\.id))
        syntheses = syntheses.filter { key, group in
            key == group.members.joined(separator: ",") && current.contains(key)
        }
    }

    mutating func append(_ pages: [Note]) {
        guard !pages.isEmpty else { return }
        for page in pages { notes[page.id] = page }
        trimSyntheses()
        log.append(Operation(date: Date(), added: pages.count, removed: 0, compared: 0))
    }

    mutating func append(_ comparisons: [Synthesis]) {
        guard !comparisons.isEmpty else { return }
        for item in comparisons { syntheses[item.members.joined(separator: ",")] = item }
        log.append(Operation(date: Date(), added: 0, removed: 0, compared: comparisons.count))
    }
}
