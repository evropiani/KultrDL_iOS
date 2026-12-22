import Foundation

/**
 * New releases by everyone the user plays, not only the couple of dozen
 * artists the suggestions grow from: hundreds of artists, asked about in
 * turn. The most played every day, the others every three days.
 */
public enum ReleaseScout {
    /** How many artists are kept an eye on, most liked first. */
    public static let most = 400
    /** This many of them are asked about every day. */
    public static let daily = 50
    /** Asked about at a time, so that new releases show up as they are found. */
    public static let batch = 40
    private static let hour: Int64 = 3_600_000

    /** Whose turn it is: the most liked first, then those waiting longest. [asked]: when each was, by artist key. */
    public static func due(_ artists: [ArtistScore], asked: [String: Int64], now: Int64, most: Int = most) -> [ArtistScore] {
        var due: [(rank: Int, at: Int64, artist: ArtistScore)] = []
        for (rank, artist) in artists.prefix(most).enumerated() {
            let at = asked[artist.key] ?? 0
            if now - at >= (rank < daily ? 20 : 68) * hour { due.append((rank, at, artist)) }
        }
        due.sort { a, b in
            if (a.rank < daily) != (b.rank < daily) { return a.rank < daily }
            return a.at != b.at ? a.at < b.at : a.rank < b.rank
        }
        return due.map(\.artist)
    }

    /** What came of asking, by artist key ([ArtistScore.key]). Failures are in none of the three, and asked again. */
    public struct Answer: Sendable {
        /** Who they are in the catalogue. */
        public var refs: [String: ArtistRef] = [:]
        /** Not in the catalogue. */
        public var unknown: [String] = []
        /** Their recent releases. */
        public var checked: [String: ReleaseCheck] = [:]
    }

    /** Looks [artists] up (unless [refs] has them) and asks for their releases, a few at a time. */
    public static func ask(
        _ artists: [ArtistScore],
        refs: [String: ArtistRef],
        now: Int64,
        today: Day = .today(),
        log: @escaping @Sendable (String) -> Void = { _ in },
        find: @escaping @Sendable (String) async throws -> ArtistRef?,
        releases: @escaping @Sendable (ArtistRef) async throws -> [TrackCollection]
    ) async -> Answer {
        let from = today.adding(days: -Following.keepDays)
        let gate = AsyncGate(4)
        let answers = await parallelMap(artists) { artist -> (key: String, ref: ArtistRef?, check: ReleaseCheck?)? in
            await gate.acquire()
            defer { gate.release() }
            if Task.isCancelled { return nil }
            var ref = refs[artist.key]
            do {
                if ref == nil { ref = try await find(artist.name) }
                guard let ref else { return (artist.key, nil, nil) }
                let recent = try await releases(ref).filter { c in Day(c.releaseDate).map { $0 >= from } ?? false }
                return (artist.key, ref, ReleaseCheck(at: now, releases: recent))
            } catch {
                log("\(artist.name): \(error.localizedDescription)")
                // Known but not answered about: worth remembering who they are.
                if let ref { return (artist.key, ref, nil) }
                return nil
            }
        }
        var answer = Answer()
        for case let (key, ref, check)? in answers {
            guard let ref else {
                answer.unknown.append(key)
                continue
            }
            answer.refs[key] = ref
            if let check { answer.checked[key] = check }
        }
        return answer
    }

    /** More new releases joined with those already found: newest first, each once. */
    public static func merge(_ found: [Pick], _ more: [Pick], limit: Int = Discovery.mostReleases) -> [Pick] {
        let all = (found + more).enumerated().sorted { a, b in
            let x = a.element.collection.releaseDate ?? "", y = b.element.collection.releaseDate ?? ""
            return x != y ? x > y : a.offset < b.offset
        }
        return Array(all.map(\.element).distinct { $0.key }.prefix(limit))
    }
}
