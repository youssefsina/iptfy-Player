#if DEBUG
import Foundation

/// Deterministic synthetic library used for design work, screenshots and UI
/// tests (`--showcase`). Every title, channel and image is invented here;
/// nothing comes from a real provider. Artwork URLs point at the reserved
/// `showcase.invalid` host and are rendered locally by
/// `ShowcaseArtworkFetcher`, so no network request is ever made.
enum ShowcaseCatalog {
    static let host = "showcase.invalid"
    static let serverURL = "http://\(host)"
    static let username = "showcase"
    /// Synthetic, only accepted by the in-process `ShowcasePanel`.
    static let password = "synthetic-pass"

    struct Channel { let id: Int; let name: String; let category: Int }
    struct Movie { let id: Int; let title: String; let category: Int; let year: Int; let rating: Double; let minutes: Int; let genre: String; let plot: String }
    struct Series { let id: Int; let title: String; let category: Int; let year: Int; let rating: Double; let genre: String; let plot: String; let seasons: [Int]; let specials: Int }

    static let liveCategories: [(Int, String)] = [
        (1, "News"), (2, "Sports"), (3, "Cinema"), (4, "Kids"), (5, "Documentary"), (6, "Music"), (7, "عربي"), (8, "Français"),
    ]

    static let channels: [Channel] = {
        let names: [(Int, [String])] = [
            (1, ["Meridian News", "Coastline 24", "World Report", "Capital Business", "Morning Desk", "Weather Now"]),
            (2, ["Pulse Sports", "Arena 1", "Arena 2", "Goal Line", "Racing Live", "Court Side HD"]),
            (3, ["Cinema One", "Classic Screen", "Action Max", "Indie Film Club", "Midnight Movies"]),
            (4, ["Tiny Planet", "Cartoon Harbor", "Curious Kids", "Story Time"]),
            (5, ["Nature Atlas", "History Vault", "Science Now", "Ocean Explorer"]),
            (6, ["Jazz Lounge", "Rhythm TV", "Hit Parade", "Concert Hall"]),
            (7, ["الأفق نيوز", "دراما العائلة", "رياضة بلس"]),
            (8, ["Info Continu", "Rive Gauche TV", "Ciné Soirée"]),
        ]
        var result: [Channel] = []
        for (category, list) in names {
            for name in list { result.append(Channel(id: 100 + result.count + 1, name: name, category: category)) }
        }
        return result
    }()

    static let vodCategories: [(Int, String)] = [(10, "Drama"), (11, "Thriller"), (12, "Comedy"), (13, "Science Fiction"), (14, "Documentary"), (15, "International")]

    static let movies: [Movie] = {
        let raw: [(Int, String, Int, Double, Int, String)] = [
            (10, "The Lantern Keeper", 2023, 7.8, 118, "Drama"), (10, "Paper Rivers", 2021, 7.1, 104, "Drama"),
            (10, "Salt & Cedar", 2024, 8.2, 126, "Drama"), (10, "A Quiet Season", 2019, 6.9, 97, "Drama"),
            (10, "The Last Ferry Home", 2022, 7.4, 111, "Drama"),
            (11, "Midnight Cartography", 2024, 7.9, 122, "Thriller"), (11, "Cold Signal", 2022, 7.0, 101, "Thriller"),
            (11, "The Ninth Floor", 2020, 6.7, 95, "Thriller"), (11, "Undertow", 2023, 7.3, 109, "Thriller"),
            (11, "Blackwater Key", 2021, 6.5, 99, "Thriller"),
            (12, "Uncle Lorenzo's Van", 2023, 7.2, 94, "Comedy"), (12, "Totally Fine", 2024, 6.8, 88, "Comedy"),
            (12, "The Planner's Planner", 2022, 6.4, 92, "Comedy"), (12, "Holiday at Fern Lake", 2020, 6.6, 90, "Comedy"),
            (13, "Orbit of Ash", 2024, 8.0, 131, "Science Fiction"), (13, "Helios Drift", 2023, 7.6, 119, "Science Fiction"),
            (13, "The Long Daylight", 2021, 7.7, 124, "Science Fiction"), (13, "Signal from Kepler", 2022, 7.1, 113, "Science Fiction"),
            (13, "Echo Array", 2020, 6.9, 106, "Science Fiction"), (13, "Neon Tide", 2024, 7.4, 115, "Science Fiction"),
            (14, "Deep Blue Silence", 2023, 8.4, 92, "Documentary"), (14, "Mountains Without Maps", 2022, 8.1, 88, "Documentary"),
            (14, "The Honey Road", 2021, 7.9, 79, "Documentary"), (14, "City of Bicycles", 2024, 7.5, 84, "Documentary"),
            (15, "ليالي القاهرة", 2022, 7.3, 112, "Drama"), (15, "Le Jardin d'Hiver", 2023, 7.6, 103, "Drame"),
            (15, "Été à Marseille", 2021, 6.9, 98, "Comédie"), (15, "Desert Bloom", 2024, 7.2, 107, "Drama"),
        ]
        return raw.enumerated().map { index, entry in
            Movie(id: 2001 + index, title: entry.1, category: entry.0, year: entry.2, rating: entry.3, minutes: entry.4, genre: entry.5,
                  plot: plot(for: entry.1, genre: entry.5))
        }
    }()

    static let seriesCategories: [(Int, String)] = [(20, "Drama Series"), (21, "Comedy Series"), (22, "Documentary Series"), (23, "International")]

    static let series: [Series] = [
        Series(id: 3001, title: "Harbor Lights", category: 20, year: 2022, rating: 8.3, genre: "Drama",
               plot: "A fishing town keeps its secrets until a storm washes the past ashore. Three families, one lighthouse and a summer nobody will forget.",
               seasons: [8, 8, 6], specials: 2),
        Series(id: 3002, title: "The Cartographers", category: 20, year: 2023, rating: 8.0, genre: "Mystery",
               plot: "A team of mapmakers discovers that the streets they chart keep changing overnight.", seasons: [6, 6], specials: 0),
        Series(id: 3003, title: "Signal & Noise", category: 20, year: 2021, rating: 7.6, genre: "Thriller",
               plot: "A late-night radio host starts receiving calls from listeners who claim to live a week in the future.", seasons: [10], specials: 1),
        Series(id: 3004, title: "Kitchen Brigade", category: 21, year: 2024, rating: 7.4, genre: "Comedy",
               plot: "Twelve cooks, one tiny restaurant and a head chef who has never actually cooked.", seasons: [8, 8], specials: 0),
        Series(id: 3005, title: "Orbital", category: 20, year: 2024, rating: 8.1, genre: "Science Fiction",
               plot: "Life on the first commercial space station, where every decision is made four hundred kilometres up.", seasons: [6], specials: 0),
        Series(id: 3006, title: "Northbound", category: 20, year: 2020, rating: 7.2, genre: "Adventure",
               plot: "Four strangers share a car on a two-thousand-kilometre drive to the Arctic Circle.", seasons: [5, 5, 5], specials: 0),
        Series(id: 3007, title: "Small Town Detectives", category: 21, year: 2022, rating: 7.0, genre: "Comedy",
               plot: "Two retired teachers solve the mysteries nobody else in town thinks are mysteries.", seasons: [8], specials: 0),
        Series(id: 3008, title: "Atlas of Birds", category: 22, year: 2023, rating: 8.6, genre: "Documentary",
               plot: "Migration routes filmed across six continents, one species per episode.", seasons: [6], specials: 0),
        Series(id: 3009, title: "Les Voisins", category: 23, year: 2021, rating: 7.3, genre: "Comédie",
               plot: "Un immeuble parisien, six appartements et des voisins qui en savent beaucoup trop.", seasons: [6, 6], specials: 0),
        Series(id: 3010, title: "بيت العائلة", category: 23, year: 2023, rating: 7.5, genre: "Drama",
               plot: "عائلة كبيرة تجتمع في بيت الجد بعد سنوات من الفراق.", seasons: [10], specials: 0),
    ]

    private static func plot(for title: String, genre: String) -> String {
        switch genre {
        case "Thriller": "When a routine assignment goes wrong, one person has a single night to untangle the truth behind \(title.lowercased())."
        case "Comedy", "Comédie": "A small misunderstanding grows into the most chaotic week of everyone's life."
        case "Science Fiction": "Far from home, a small crew discovers that the stars are not where the maps said they would be."
        case "Documentary": "A patient, beautifully filmed journey into one of the planet's least-known places."
        default: "Two people, one unfinished promise and the long road back to the place where it all started."
        }
    }

    /// Unix time a few days ago, so Recently Added has an order.
    static func added(_ index: Int) -> Int { 1_765_000_000 - index * 86_400 }

    // MARK: Artwork URLs

    static func posterURL(movie id: Int) -> String { "\(serverURL)/art/poster/m\(id).png" }
    static func posterURL(series id: Int) -> String { "\(serverURL)/art/poster/s\(id).png" }
    static func backdropURL(_ key: String) -> String { "\(serverURL)/art/backdrop/\(key).png" }
    static func logoURL(channel id: Int) -> String { "\(serverURL)/art/logo/c\(id).png" }
    static func stillURL(episode id: Int) -> String { "\(serverURL)/art/still/e\(id).png" }

    /// Title shown on a generated image, from its key (`m2001`, `s3001`, `c101`, `e4001`).
    static func title(forArtworkKey key: String) -> String {
        guard let first = key.first, let id = Int(key.dropFirst()) else { return "" }
        switch first {
        case "m": return movies.first { $0.id == id }?.title ?? ""
        case "s": return series.first { $0.id == id }?.title ?? ""
        case "c": return channels.first { $0.id == id }?.name ?? ""
        case "e": return episodes(for: id).map { $0.series.title } ?? ""
        default: return ""
        }
    }

    // MARK: Episodes

    struct Episode { let id: Int; let season: Int; let number: Int; let title: String; let minutes: Int }

    private static let episodeTitles = [
        "Arrival", "The Lighthouse", "Low Tide", "Old Debts", "Night Shift", "Crossings", "The Visitor", "Breakwater",
        "Open Water", "Homecoming", "Paper Trail", "Under the Pier",
    ]

    static func episodes(of series: Series) -> [Episode] {
        var result: [Episode] = []
        var next = (series.id - 3000) * 100 + 4000 * 10
        for (offset, count) in series.seasons.enumerated() {
            for number in 1...count {
                next += 1
                result.append(Episode(id: next, season: offset + 1, number: number,
                                      title: episodeTitles[(number - 1 + offset * 3) % episodeTitles.count], minutes: 42 + (number * 7) % 15))
            }
        }
        if series.specials > 0 {
            for number in 1...series.specials {
                next += 1
                result.append(Episode(id: next, season: 0, number: number, title: number == 1 ? "Behind the Scenes" : "Making the Storm", minutes: 24))
            }
        }
        return result
    }

    static func episodes(for episodeID: Int) -> (series: Series, episode: Episode)? {
        for series in series {
            if let episode = episodes(of: series).first(where: { $0.id == episodeID }) { return (series, episode) }
        }
        return nil
    }
}
#endif
