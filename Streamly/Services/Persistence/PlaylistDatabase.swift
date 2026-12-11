import Foundation
import SwiftData

/// Lightweight, `Sendable` snapshot of a channel used by the UI. Built once
/// per catalog load; search and filtering run on these, never on the store.
struct ChannelSummary: Identifiable, Hashable, Sendable {
    let id: UUID
    let playlistID: UUID
    let key: String
    let name: String
    let number: Int?
    let groupName: String
    let logoURL: URL?
    /// Folded name + number + group + playlist name.
    let searchText: String
    /// Still sealed; decrypted only when the channel is played. Empty for Xtream.
    let encryptedStreamURL: Data
    /// Xtream channels: the URL is built from Keychain credentials at play time.
    var xtreamStreamID: Int? = nil
    var streamExtension: String? = nil
    /// XMLTV channel id (`tvg-id` / Xtream `epg_channel_id`), for the guide.
    var tvgID: String? = nil
    /// Name as the guide knows it (`tvg-name`), used when there's no id match.
    var tvgName: String? = nil

    var ref: ChannelRef { ChannelRef(playlistID: playlistID, key: key) }

    static func == (lhs: Self, rhs: Self) -> Bool { lhs.id == rhs.id }
    func hash(into hasher: inout Hasher) { hasher.combine(id) }
}

/// Identity of a channel that survives refreshes (favorites, history).
struct ChannelRef: Hashable, Sendable {
    let playlistID: UUID
    let key: String
}

struct GroupKey: Hashable, Sendable {
    let playlistID: UUID
    let name: String
}

struct GroupSummary: Identifiable, Hashable, Sendable {
    var id: GroupKey { GroupKey(playlistID: playlistID, name: name) }
    let playlistID: UUID
    let name: String
    let channelCount: Int
    let sortIndex: Int

    var displayName: String { name.isEmpty ? "Uncategorized" : name }
}

/// Everything the Live TV screen needs, prepared off the main thread.
struct ChannelCatalog: Sendable {
    var channels: [ChannelSummary] = []
    /// Groups per playlist in playlist order.
    var groups: [UUID: [GroupSummary]] = [:]
    var indicesByGroup: [GroupKey: [Int]] = [:]
    var indexByRef: [ChannelRef: Int] = [:]
    var indexByID: [UUID: Int] = [:]

    static let empty = ChannelCatalog()

    func channel(for ref: ChannelRef) -> ChannelSummary? { indexByRef[ref].map { channels[$0] } }
}

/// Input for `loadCatalog`: which generation of which playlist is live.
struct CatalogPlaylist: Sendable {
    let id: UUID
    let name: String
    let generation: Int
}

struct ChannelWriteResult: Sendable, Equatable {
    let channelCount: Int
    let groupCount: Int
    var duplicateCount = 0
}

/// Heavy SwiftData work (bulk inserts, batch deletes, catalog loads) on
/// background contexts. Every method is `@concurrent` so it never runs on
/// the main actor, and uses a fresh `ModelContext` that never crosses an
/// isolation boundary (contexts are not `Sendable`).
struct PlaylistDatabase: Sendable {
    let container: ModelContainer
    var chunkSize = 2_000

    init(container: ModelContainer) { self.container = container }

    /// Inserts `entries` as generation `generation` of the playlist. Checks
    /// for cancellation between chunks. The caller discards the generation
    /// on failure and activates it on success.
    @concurrent
    func writeChannels(
        _ entries: [M3UEntry],
        playlistID: UUID,
        generation: Int,
        cipher: StreamURLCipher,
        progress: @escaping @Sendable (Int, Int) -> Void
    ) async throws -> ChannelWriteResult {
        let keys = ChannelIdentity.assignKeys(entries.map { ChannelIdentity.baseKey(name: $0.name, tvgID: $0.tvgID) })
        var groupOrder: [String: (index: Int, count: Int)] = [:]

        var start = 0
        while start < entries.count {
            try Task.checkCancellation()
            let end = min(start + chunkSize, entries.count)
            // Fresh context per chunk keeps memory flat on 100k-row imports.
            let context = ModelContext(container)
            context.autosaveEnabled = false
            for index in start..<end {
                let entry = entries[index]
                let group = entry.groupTitle ?? ""
                if var existing = groupOrder[group] {
                    existing.count += 1
                    groupOrder[group] = existing
                } else {
                    groupOrder[group] = (groupOrder.count, 1)
                }
                let numberText = entry.channelNumber.map(String.init) ?? ""
                let searchText = SearchNormalizer.fold("\(entry.name) \(numberText) \(group)")
                context.insert(Channel(
                    playlistID: playlistID, generation: generation, stableKey: keys[index],
                    name: entry.name, searchText: searchText, number: entry.channelNumber,
                    groupName: group, logoURLString: entry.logoURL?.absoluteString,
                    tvgID: entry.tvgID, tvgName: entry.tvgName, sortIndex: index,
                    encryptedStreamURL: try cipher.seal(entry.streamURL)
                ))
            }
            try context.save()
            progress(end, entries.count)
            start = end
        }

        try Task.checkCancellation()
        let context = ModelContext(container)
        context.autosaveEnabled = false
        for (name, info) in groupOrder {
            context.insert(ChannelGroup(
                playlistID: playlistID, generation: generation, name: name,
                sortIndex: info.index, channelCount: info.count
            ))
        }
        try context.save()
        return ChannelWriteResult(channelCount: entries.count, groupCount: groupOrder.count)
    }

    /// Removes every generation of the playlist except `generation`.
    @concurrent
    func activateGeneration(_ generation: Int, playlistID: UUID) async throws {
        let context = ModelContext(container)
        try context.delete(model: Channel.self, where: #Predicate { $0.playlistID == playlistID && $0.generation != generation })
        try context.delete(model: ChannelGroup.self, where: #Predicate { $0.playlistID == playlistID && $0.generation != generation })
        try context.delete(model: ContentCategory.self, where: #Predicate { $0.playlistID == playlistID && $0.generation != generation })
        try context.delete(model: Movie.self, where: #Predicate { $0.playlistID == playlistID && $0.generation != generation })
        try context.delete(model: Series.self, where: #Predicate { $0.playlistID == playlistID && $0.generation != generation })
        try context.save()
    }

    /// Removes one generation (a cancelled or failed import).
    @concurrent
    func discardGeneration(_ generation: Int, playlistID: UUID) async throws {
        let context = ModelContext(container)
        try context.delete(model: Channel.self, where: #Predicate { $0.playlistID == playlistID && $0.generation == generation })
        try context.delete(model: ChannelGroup.self, where: #Predicate { $0.playlistID == playlistID && $0.generation == generation })
        try context.delete(model: ContentCategory.self, where: #Predicate { $0.playlistID == playlistID && $0.generation == generation })
        try context.delete(model: Movie.self, where: #Predicate { $0.playlistID == playlistID && $0.generation == generation })
        try context.delete(model: Series.self, where: #Predicate { $0.playlistID == playlistID && $0.generation == generation })
        try context.save()
    }

    /// Removes all channels and groups of a deleted playlist.
    @concurrent
    func deleteAll(playlistID: UUID) async throws {
        let context = ModelContext(container)
        try context.delete(model: Channel.self, where: #Predicate { $0.playlistID == playlistID })
        try context.delete(model: ChannelGroup.self, where: #Predicate { $0.playlistID == playlistID })
        try context.delete(model: ContentCategory.self, where: #Predicate { $0.playlistID == playlistID })
        try context.delete(model: Movie.self, where: #Predicate { $0.playlistID == playlistID })
        try context.delete(model: Series.self, where: #Predicate { $0.playlistID == playlistID })
        try context.delete(model: PlaybackProgress.self, where: #Predicate { $0.playlistID == playlistID })
        try context.save()
    }

    /// Startup hygiene: drops rows of deleted playlists and of imports that
    /// were interrupted (app quit/crash) before their generation went live.
    @concurrent
    func purgeStaleRows(valid: [UUID: Int]) async throws {
        let context = ModelContext(container)
        let validIDs = Array(valid.keys)
        try context.delete(model: Channel.self, where: #Predicate { !validIDs.contains($0.playlistID) })
        try context.delete(model: ChannelGroup.self, where: #Predicate { !validIDs.contains($0.playlistID) })
        try context.delete(model: ContentCategory.self, where: #Predicate { !validIDs.contains($0.playlistID) })
        try context.delete(model: Movie.self, where: #Predicate { !validIDs.contains($0.playlistID) })
        try context.delete(model: Series.self, where: #Predicate { !validIDs.contains($0.playlistID) })
        try context.delete(model: PlaybackProgress.self, where: #Predicate { !validIDs.contains($0.playlistID) })
        for (id, generation) in valid {
            try context.delete(model: Channel.self, where: #Predicate { $0.playlistID == id && $0.generation != generation })
            try context.delete(model: ChannelGroup.self, where: #Predicate { $0.playlistID == id && $0.generation != generation })
            try context.delete(model: ContentCategory.self, where: #Predicate { $0.playlistID == id && $0.generation != generation })
            try context.delete(model: Movie.self, where: #Predicate { $0.playlistID == id && $0.generation != generation })
            try context.delete(model: Series.self, where: #Predicate { $0.playlistID == id && $0.generation != generation })
        }
        try context.save()
    }

    /// Loads the live generation of each playlist into a `ChannelCatalog`.
    @concurrent
    func loadCatalog(_ playlists: [CatalogPlaylist]) async throws -> ChannelCatalog {
        let context = ModelContext(container)
        var catalog = ChannelCatalog()
        for playlist in playlists {
            try Task.checkCancellation()
            let id = playlist.id, generation = playlist.generation
            let foldedPlaylistName = SearchNormalizer.fold(playlist.name)

            var groupDescriptor = FetchDescriptor<ChannelGroup>(
                predicate: #Predicate { $0.playlistID == id && $0.generation == generation },
                sortBy: [SortDescriptor(\.sortIndex)]
            )
            groupDescriptor.includePendingChanges = false
            catalog.groups[id] = try context.fetch(groupDescriptor).map {
                GroupSummary(playlistID: id, name: $0.name, channelCount: $0.channelCount, sortIndex: $0.sortIndex)
            }

            var descriptor = FetchDescriptor<Channel>(
                predicate: #Predicate { $0.playlistID == id && $0.generation == generation },
                sortBy: [SortDescriptor(\.sortIndex)]
            )
            descriptor.includePendingChanges = false
            let rows = try context.fetch(descriptor)
            catalog.channels.reserveCapacity(catalog.channels.count + rows.count)
            for row in rows {
                let index = catalog.channels.count
                let summary = ChannelSummary(
                    id: row.id, playlistID: id, key: row.stableKey, name: row.name, number: row.number,
                    groupName: row.groupName, logoURL: row.logoURLString.flatMap(URL.init(string:)),
                    searchText: row.searchText + " " + foldedPlaylistName,
                    encryptedStreamURL: row.encryptedStreamURL,
                    xtreamStreamID: row.xtreamStreamID, streamExtension: row.streamExtension,
                    tvgID: row.tvgID, tvgName: row.tvgName
                )
                catalog.channels.append(summary)
                catalog.indicesByGroup[GroupKey(playlistID: id, name: row.groupName), default: []].append(index)
                catalog.indexByRef[summary.ref] = index
                catalog.indexByID[summary.id] = index
            }
        }
        return catalog
    }

    @concurrent
    func channelCount(playlistID: UUID) async throws -> Int {
        let context = ModelContext(container)
        return try context.fetchCount(FetchDescriptor<Channel>(predicate: #Predicate { $0.playlistID == playlistID }))
    }
}
