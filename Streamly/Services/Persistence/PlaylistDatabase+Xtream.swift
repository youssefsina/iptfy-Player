import Foundation
import SwiftData

struct XtreamCatalogWriteResult: Sendable, Equatable {
    var movieCount = 0
    var seriesCount = 0
    var movieCategoryCount = 0
    var seriesCategoryCount = 0
    var duplicateCount = 0
}

/// Value snapshots of the Movies & Series catalog (for Phase 3 browsing).
struct MovieSummary: Identifiable, Hashable, Sendable {
    let id: UUID
    let playlistID: UUID
    let key: String
    let streamID: Int
    let name: String
    let categoryID: String?
    let posterURL: URL?
    let rating: Double?
    let year: Int?
    let containerExtension: String?
}

struct SeriesSummary: Identifiable, Hashable, Sendable {
    let id: UUID
    let playlistID: UUID
    let key: String
    let seriesID: Int
    let name: String
    let categoryID: String?
    let coverURL: URL?
    let plot: String?
    let genre: String?
    let year: Int?
    let rating: Double?
}

struct ContentCategorySummary: Identifiable, Hashable, Sendable {
    var id: String { "\(playlistID.uuidString)/\(kind.rawValue)/\(categoryID)" }
    let playlistID: UUID
    let kind: ContentKind
    let categoryID: String
    let name: String
    let itemCount: Int
}

extension PlaylistDatabase {
    /// Writes Xtream live channels as generation `generation`. Channels keep
    /// provider order; groups follow the provider's category order (unknown
    /// or missing categories become "Uncategorized"). Duplicate stream ids are
    /// dropped. Stable key: "x:<stream_id>".
    @concurrent
    func writeXtreamLive(
        _ channels: [XtreamLiveChannel],
        categories: [XtreamCategory],
        playlistID: UUID,
        generation: Int,
        progress: @escaping @Sendable (Int, Int) -> Void
    ) async throws -> ChannelWriteResult {
        var categoryNames: [String: (name: String, index: Int)] = [:]
        for (index, category) in categories.enumerated() where categoryNames[category.id] == nil {
            categoryNames[category.id] = (category.name, index)
        }
        var seen = Set<Int>()
        var unique: [XtreamLiveChannel] = []
        unique.reserveCapacity(channels.count)
        for channel in channels where seen.insert(channel.streamID).inserted { unique.append(channel) }

        var groupCounts: [String: Int] = [:]
        var start = 0
        while start < unique.count {
            try Task.checkCancellation()
            let end = min(start + chunkSize, unique.count)
            let context = ModelContext(container)
            context.autosaveEnabled = false
            for index in start..<end {
                let channel = unique[index]
                let group = channel.categoryID.flatMap { categoryNames[$0]?.name } ?? ""
                groupCounts[group, default: 0] += 1
                let numberText = channel.number.map(String.init) ?? ""
                context.insert(Channel(
                    playlistID: playlistID, generation: generation, stableKey: "x:\(channel.streamID)",
                    name: channel.name, searchText: SearchNormalizer.fold("\(channel.name) \(numberText) \(group)"),
                    number: channel.number, groupName: group, logoURLString: channel.iconURL,
                    tvgID: channel.epgChannelID, tvgName: nil, sortIndex: index,
                    encryptedStreamURL: Data(), xtreamStreamID: channel.streamID
                ))
            }
            try context.save()
            progress(end, unique.count)
            start = end
        }

        try Task.checkCancellation()
        let context = ModelContext(container)
        context.autosaveEnabled = false
        // Provider category order; "Uncategorized" last.
        let orderByName = Dictionary(categoryNames.values.map { ($0.name, $0.index) }, uniquingKeysWith: min)
        let ordered = groupCounts.keys.sorted {
            (orderByName[$0] ?? .max, $0) < (orderByName[$1] ?? .max, $1)
        }
        for (index, name) in ordered.enumerated() {
            context.insert(ChannelGroup(playlistID: playlistID, generation: generation, name: name,
                                        sortIndex: index, channelCount: groupCounts[name] ?? 0))
        }
        try context.save()
        return ChannelWriteResult(channelCount: unique.count, groupCount: ordered.count, duplicateCount: channels.count - unique.count)
    }

    /// Writes the movie and series catalogs (list metadata only) and their
    /// categories as generation `generation`.
    @concurrent
    func writeXtreamCatalog(
        movies: [XtreamMovie], movieCategories: [XtreamCategory],
        series: [XtreamSeries], seriesCategories: [XtreamCategory],
        playlistID: UUID, generation: Int,
        progress: @escaping @Sendable (Int, Int) -> Void
    ) async throws -> XtreamCatalogWriteResult {
        var result = XtreamCatalogWriteResult()
        let total = movies.count + series.count

        var seenMovies = Set<Int>()
        let uniqueMovies = movies.filter { seenMovies.insert($0.streamID).inserted }
        var seenSeries = Set<Int>()
        let uniqueSeries = series.filter { seenSeries.insert($0.seriesID).inserted }
        result.duplicateCount = (movies.count - uniqueMovies.count) + (series.count - uniqueSeries.count)

        var movieCounts: [String: Int] = [:]
        var start = 0
        while start < uniqueMovies.count {
            try Task.checkCancellation()
            let end = min(start + chunkSize, uniqueMovies.count)
            let context = ModelContext(container)
            context.autosaveEnabled = false
            for index in start..<end {
                let movie = uniqueMovies[index]
                if let category = movie.categoryID { movieCounts[category, default: 0] += 1 }
                context.insert(Movie(
                    playlistID: playlistID, generation: generation, streamID: movie.streamID, name: movie.name,
                    searchText: SearchNormalizer.fold("\(movie.name) \(movie.year.map(String.init) ?? "")"),
                    categoryID: movie.categoryID, posterURLString: movie.posterURL, rating: movie.rating,
                    year: movie.year, addedAt: movie.addedAt, containerExtension: movie.containerExtension, sortIndex: index
                ))
            }
            try context.save()
            progress(end, total)
            start = end
        }

        var seriesCounts: [String: Int] = [:]
        start = 0
        while start < uniqueSeries.count {
            try Task.checkCancellation()
            let end = min(start + chunkSize, uniqueSeries.count)
            let context = ModelContext(container)
            context.autosaveEnabled = false
            for index in start..<end {
                let item = uniqueSeries[index]
                if let category = item.categoryID { seriesCounts[category, default: 0] += 1 }
                context.insert(Series(
                    playlistID: playlistID, generation: generation, seriesID: item.seriesID, name: item.name,
                    searchText: SearchNormalizer.fold("\(item.name) \(item.year.map(String.init) ?? "") \(item.genre ?? "")"),
                    categoryID: item.categoryID, coverURLString: item.coverURL, backdropURLString: item.backdropURL,
                    plot: item.plot, cast: item.cast, director: item.director, genre: item.genre,
                    releaseDate: item.releaseDate, year: item.year, rating: item.rating,
                    lastModified: item.lastModified, sortIndex: index
                ))
            }
            try context.save()
            progress(uniqueMovies.count + end, total)
            start = end
        }

        try Task.checkCancellation()
        let context = ModelContext(container)
        context.autosaveEnabled = false
        var seenCategories = Set<String>()
        for (index, category) in movieCategories.enumerated() where seenCategories.insert("m" + category.id).inserted {
            context.insert(ContentCategory(playlistID: playlistID, generation: generation, kind: .movie, categoryID: category.id,
                                           name: category.name, sortIndex: index, itemCount: movieCounts[category.id] ?? 0))
            result.movieCategoryCount += 1
        }
        for (index, category) in seriesCategories.enumerated() where seenCategories.insert("s" + category.id).inserted {
            context.insert(ContentCategory(playlistID: playlistID, generation: generation, kind: .series, categoryID: category.id,
                                           name: category.name, sortIndex: index, itemCount: seriesCounts[category.id] ?? 0))
            result.seriesCategoryCount += 1
        }
        try context.save()
        result.movieCount = uniqueMovies.count
        result.seriesCount = uniqueSeries.count
        return result
    }

    // MARK: Catalog queries (foundation for the Phase 3 Movies & Series UI)

    @concurrent
    func contentCategories(playlistID: UUID, generation: Int, kind: ContentKind) async throws -> [ContentCategorySummary] {
        let context = ModelContext(container)
        let raw = kind.rawValue
        let descriptor = FetchDescriptor<ContentCategory>(
            predicate: #Predicate { $0.playlistID == playlistID && $0.generation == generation && $0.kindRaw == raw },
            sortBy: [SortDescriptor(\.sortIndex)]
        )
        return try context.fetch(descriptor).map {
            ContentCategorySummary(playlistID: playlistID, kind: kind, categoryID: $0.categoryID, name: $0.name, itemCount: $0.itemCount)
        }
    }

    /// A page of movies, optionally in one category and/or matching a search.
    @concurrent
    func movies(playlistID: UUID, generation: Int, categoryID: String? = nil, search: String = "",
                offset: Int = 0, limit: Int = 200) async throws -> [MovieSummary] {
        let context = ModelContext(container)
        let folded = SearchNormalizer.fold(search)
        var descriptor: FetchDescriptor<Movie>
        switch (categoryID, folded.isEmpty) {
        case (let category?, true):
            descriptor = FetchDescriptor(predicate: #Predicate { $0.playlistID == playlistID && $0.generation == generation && $0.categoryID == category })
        case (let category?, false):
            descriptor = FetchDescriptor(predicate: #Predicate { $0.playlistID == playlistID && $0.generation == generation && $0.categoryID == category && $0.searchText.contains(folded) })
        case (nil, true):
            descriptor = FetchDescriptor(predicate: #Predicate { $0.playlistID == playlistID && $0.generation == generation })
        case (nil, false):
            descriptor = FetchDescriptor(predicate: #Predicate { $0.playlistID == playlistID && $0.generation == generation && $0.searchText.contains(folded) })
        }
        descriptor.sortBy = [SortDescriptor(\.sortIndex)]
        descriptor.fetchOffset = offset
        descriptor.fetchLimit = limit
        return try context.fetch(descriptor).map {
            MovieSummary(id: $0.id, playlistID: playlistID, key: $0.stableKey, streamID: $0.streamID, name: $0.name,
                         categoryID: $0.categoryID, posterURL: $0.posterURLString.flatMap(URL.init(string:)),
                         rating: $0.rating, year: $0.year, containerExtension: $0.containerExtension)
        }
    }

    @concurrent
    func series(playlistID: UUID, generation: Int, categoryID: String? = nil, search: String = "",
                offset: Int = 0, limit: Int = 200) async throws -> [SeriesSummary] {
        let context = ModelContext(container)
        let folded = SearchNormalizer.fold(search)
        var descriptor: FetchDescriptor<Series>
        switch (categoryID, folded.isEmpty) {
        case (let category?, true):
            descriptor = FetchDescriptor(predicate: #Predicate { $0.playlistID == playlistID && $0.generation == generation && $0.categoryID == category })
        case (let category?, false):
            descriptor = FetchDescriptor(predicate: #Predicate { $0.playlistID == playlistID && $0.generation == generation && $0.categoryID == category && $0.searchText.contains(folded) })
        case (nil, true):
            descriptor = FetchDescriptor(predicate: #Predicate { $0.playlistID == playlistID && $0.generation == generation })
        case (nil, false):
            descriptor = FetchDescriptor(predicate: #Predicate { $0.playlistID == playlistID && $0.generation == generation && $0.searchText.contains(folded) })
        }
        descriptor.sortBy = [SortDescriptor(\.sortIndex)]
        descriptor.fetchOffset = offset
        descriptor.fetchLimit = limit
        return try context.fetch(descriptor).map {
            SeriesSummary(id: $0.id, playlistID: playlistID, key: $0.stableKey, seriesID: $0.seriesID, name: $0.name,
                          categoryID: $0.categoryID, coverURL: $0.coverURLString.flatMap(URL.init(string:)),
                          plot: $0.plot, genre: $0.genre, year: $0.year, rating: $0.rating)
        }
    }

    @concurrent
    func catalogCounts(playlistID: UUID) async throws -> (movies: Int, series: Int) {
        let context = ModelContext(container)
        return (try context.fetchCount(FetchDescriptor<Movie>(predicate: #Predicate { $0.playlistID == playlistID })),
                try context.fetchCount(FetchDescriptor<Series>(predicate: #Predicate { $0.playlistID == playlistID })))
    }
}
