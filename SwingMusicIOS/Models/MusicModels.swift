import Foundation

// MARK: - 基础嵌套模型

/// 曲目或专辑内嵌的简要艺人信息
struct ArtistBrief: Codable, Hashable, Identifiable {
    let name: String
    let artisthash: String

    var id: String { artisthash.isEmpty ? name : artisthash }

    enum CodingKeys: String, CodingKey {
        case name, artisthash
    }

    init(name: String, artisthash: String) {
        self.name = name
        self.artisthash = artisthash
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let rawName = try container.decodeIfPresent(String.self, forKey: .name) ?? "未知艺人"
        name = TextEncodingFixer.shared.fix(rawName)
        artisthash = try container.decodeIfPresent(String.self, forKey: .artisthash) ?? ""
    }
}

/// 音乐流派信息
struct GenreItem: Codable, Hashable, Identifiable {
    let name: String
    let genrehash: String

    var id: String { genrehash.isEmpty ? name : genrehash }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        name = try container.decodeIfPresent(String.self, forKey: .name) ?? ""
        genrehash = try container.decodeIfPresent(String.self, forKey: .genrehash) ?? ""
    }

    enum CodingKeys: String, CodingKey {
        case name, genrehash
    }
}

// MARK: - 曲目 Track

/// 曲目模型（严格对齐 Swing Music v3.0.0 serializers/track.py）
struct Track: Codable, Hashable, Identifiable {
    let trackhash: String
    let title: String
    let album: String
    let albumhash: String
    let artists: [ArtistBrief]
    let albumartists: [ArtistBrief]
    let bitrate: Int
    let duration: Int
    let filepath: String
    let folder: String
    let image: String
    let disc: Int?
    let track: Int?
    let explicit: Bool
    var isFavorite: Bool
    let helpText: String?

    var id: String {
        // 同一首歌不同路径时用 trackhash + filepath 区分列表项，避免 SwiftUI ForEach 冲突
        filepath.isEmpty ? trackhash : "\(trackhash)|\(filepath)"
    }

    /// 展示用艺人名称
    var artistNames: String {
        let names = artists.map { $0.name }.filter { !$0.isEmpty }
        if !names.isEmpty { return names.joined(separator: ", ") }
        let albumNames = albumartists.map { $0.name }.filter { !$0.isEmpty }
        return albumNames.isEmpty ? "未知艺人" : albumNames.joined(separator: ", ")
    }

    /// 音频文件扩展名（小写，例如 flac / ogg / opus / mp3）
    var fileExtension: String {
        let ext = URL(fileURLWithPath: filepath).pathExtension.lowercased()
        return ext.isEmpty ? "mp3" : ext
    }

    /// 展示用格式与码率标签（如 "FLAC · 980 kbps"）
    var qualityBadge: String {
        let ext = fileExtension.uppercased()
        if bitrate > 0 {
            return "\(ext) · \(bitrate)k"
        }
        return ext
    }

    /// 格式化时长（mm:ss）
    var formattedDuration: String {
        Track.formatTime(Double(duration))
    }

    static func formatTime(_ seconds: Double) -> String {
        guard seconds.isFinite, seconds >= 0 else { return "0:00" }
        let total = Int(seconds)
        let mins = total / 60
        let secs = total % 60
        return String(format: "%d:%02d", mins, secs)
    }

    enum CodingKeys: String, CodingKey {
        case trackhash, title, album, albumhash, artists, albumartists
        case bitrate, duration, filepath, folder, image, disc, track, explicit
        case isFavorite = "is_favorite"
        case helpText = "help_text"
    }

    init(
        trackhash: String,
        title: String,
        album: String,
        albumhash: String,
        artists: [ArtistBrief],
        albumartists: [ArtistBrief] = [],
        bitrate: Int = 0,
        duration: Int = 0,
        filepath: String = "",
        folder: String = "",
        image: String = "",
        disc: Int? = nil,
        track: Int? = nil,
        explicit: Bool = false,
        isFavorite: Bool = false,
        helpText: String? = nil
    ) {
        self.trackhash = trackhash
        self.title = title
        self.album = album
        self.albumhash = albumhash
        self.artists = artists
        self.albumartists = albumartists
        self.bitrate = bitrate
        self.duration = duration
        self.filepath = filepath
        self.folder = folder
        self.image = image
        self.disc = disc
        self.track = track
        self.explicit = explicit
        self.isFavorite = isFavorite
        self.helpText = helpText
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        trackhash = try c.decodeIfPresent(String.self, forKey: .trackhash) ?? UUID().uuidString
        let rawFilepath = try c.decodeIfPresent(String.self, forKey: .filepath) ?? ""
        filepath = rawFilepath
        let rawTitle = try c.decodeIfPresent(String.self, forKey: .title) ?? "未知歌曲"
        title = TextEncodingFixer.shared.fixTrackTitle(rawTitle, filepath: rawFilepath)
        let rawAlbum = try c.decodeIfPresent(String.self, forKey: .album) ?? "未知专辑"
        album = TextEncodingFixer.shared.fix(rawAlbum)
        albumhash = try c.decodeIfPresent(String.self, forKey: .albumhash) ?? ""
        artists = try c.decodeIfPresent([ArtistBrief].self, forKey: .artists) ?? []
        albumartists = try c.decodeIfPresent([ArtistBrief].self, forKey: .albumartists) ?? []
        bitrate = (try? c.decodeIfPresent(Int.self, forKey: .bitrate)) ?? Int((try? c.decodeIfPresent(Double.self, forKey: .bitrate)) ?? 0)
        duration = (try? c.decodeIfPresent(Int.self, forKey: .duration)) ?? Int((try? c.decodeIfPresent(Double.self, forKey: .duration)) ?? 0)
        folder = try c.decodeIfPresent(String.self, forKey: .folder) ?? ""
        image = try c.decodeIfPresent(String.self, forKey: .image) ?? (albumhash.isEmpty ? "" : "\(albumhash).webp")
        disc = try? c.decodeIfPresent(Int.self, forKey: .disc)
        track = try? c.decodeIfPresent(Int.self, forKey: .track)
        explicit = (try? c.decodeIfPresent(Bool.self, forKey: .explicit)) ?? false
        isFavorite = (try? c.decodeIfPresent(Bool.self, forKey: .isFavorite)) ?? false
        helpText = try? c.decodeIfPresent(String.self, forKey: .helpText)
    }
}

// MARK: - 专辑 Album

struct Album: Codable, Hashable, Identifiable {
    let albumhash: String
    let title: String
    let albumartists: [ArtistBrief]
    let image: String
    let color: String
    let date: Int?
    let duration: Int?
    let trackcount: Int?
    let type: String?
    let versions: [String]
    var isFavorite: Bool
    let helpText: String?

    var id: String { albumhash }

    var artistNames: String {
        let names = albumartists.map { $0.name }.filter { !$0.isEmpty }
        return names.isEmpty ? "未知艺人" : names.joined(separator: ", ")
    }

    var releaseYearText: String? {
        guard let ts = date, ts > 0 else { return nil }
        let d = Date(timeIntervalSince1970: TimeInterval(ts))
        let year = Calendar.current.component(.year, from: d)
        return year > 1900 ? "\(year)" : nil
    }

    enum CodingKeys: String, CodingKey {
        case albumhash, title, albumartists, image, color, date, duration, trackcount, type, versions
        case isFavorite = "is_favorite"
        case helpText = "help_text"
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        albumhash = try c.decodeIfPresent(String.self, forKey: .albumhash) ?? UUID().uuidString
        let rawTitle = try c.decodeIfPresent(String.self, forKey: .title) ?? "未知专辑"
        title = TextEncodingFixer.shared.fix(rawTitle)
        albumartists = try c.decodeIfPresent([ArtistBrief].self, forKey: .albumartists) ?? []
        image = try c.decodeIfPresent(String.self, forKey: .image) ?? "\(albumhash).webp"
        color = try c.decodeIfPresent(String.self, forKey: .color) ?? ""
        date = try? c.decodeIfPresent(Int.self, forKey: .date)
        duration = try? c.decodeIfPresent(Int.self, forKey: .duration)
        trackcount = try? c.decodeIfPresent(Int.self, forKey: .trackcount)
        type = try? c.decodeIfPresent(String.self, forKey: .type)
        versions = (try? c.decodeIfPresent([String].self, forKey: .versions)) ?? []
        isFavorite = (try? c.decodeIfPresent(Bool.self, forKey: .isFavorite)) ?? false
        if let str = try? c.decodeIfPresent(String.self, forKey: .helpText) {
            helpText = str
        } else if let num = try? c.decodeIfPresent(Int.self, forKey: .helpText) {
            helpText = "\(num)"
        } else {
            helpText = nil
        }
    }
}

/// POST /album 详情响应
struct AlbumDetailResponse: Decodable {
    let info: Album
    let tracks: [Track]
    let copyright: String?
    let otherVersions: [Album]

    enum CodingKeys: String, CodingKey {
        case info, tracks, copyright
        case otherVersions = "other_versions"
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        info = try c.decode(Album.self, forKey: .info)
        tracks = try c.decodeIfPresent([Track].self, forKey: .tracks) ?? []
        copyright = try? c.decodeIfPresent(String.self, forKey: .copyright)
        otherVersions = (try? c.decodeIfPresent([Album].self, forKey: .otherVersions)) ?? []
    }
}

// MARK: - 艺人 Artist

struct Artist: Codable, Hashable, Identifiable {
    let artisthash: String
    let name: String
    let image: String
    let color: String
    let albumcount: Int?
    let trackcount: Int?
    let duration: Int?
    let genres: [GenreItem]
    var isFavorite: Bool
    let helpText: String?

    var id: String { artisthash }

    enum CodingKeys: String, CodingKey {
        case artisthash, name, image, color, albumcount, trackcount, duration, genres
        case isFavorite = "is_favorite"
        case helpText = "help_text"
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        artisthash = try c.decodeIfPresent(String.self, forKey: .artisthash) ?? UUID().uuidString
        let rawName = try c.decodeIfPresent(String.self, forKey: .name) ?? "未知艺人"
        name = TextEncodingFixer.shared.fix(rawName)
        image = try c.decodeIfPresent(String.self, forKey: .image) ?? "\(artisthash).webp"
        color = try c.decodeIfPresent(String.self, forKey: .color) ?? ""
        albumcount = try? c.decodeIfPresent(Int.self, forKey: .albumcount)
        trackcount = try? c.decodeIfPresent(Int.self, forKey: .trackcount)
        duration = try? c.decodeIfPresent(Int.self, forKey: .duration)
        genres = (try? c.decodeIfPresent([GenreItem].self, forKey: .genres)) ?? []
        isFavorite = (try? c.decodeIfPresent(Bool.self, forKey: .isFavorite)) ?? false
        helpText = try? c.decodeIfPresent(String.self, forKey: .helpText)
    }
}

struct ArtistAlbumsGroup: Decodable {
    let albums: [Album]
    let singlesAndEPs: [Album]
    let compilations: [Album]
    let appearances: [Album]

    enum CodingKeys: String, CodingKey {
        case albums, compilations, appearances
        case singlesAndEPs = "singles_and_eps"
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        albums = (try? c.decodeIfPresent([Album].self, forKey: .albums)) ?? []
        singlesAndEPs = (try? c.decodeIfPresent([Album].self, forKey: .singlesAndEPs)) ?? []
        compilations = (try? c.decodeIfPresent([Album].self, forKey: .compilations)) ?? []
        appearances = (try? c.decodeIfPresent([Album].self, forKey: .appearances)) ?? []
    }
}

/// GET /artist/<artisthash> 详情响应
struct ArtistDetailResponse: Decodable {
    let artist: Artist
    let tracks: [Track]
    let albums: ArtistAlbumsGroup
}

// MARK: - 文件夹 Folder

struct FolderItem: Codable, Hashable, Identifiable {
    let name: String
    let path: String
    let trackcount: Int
    let isSym: Bool

    var id: String { path }

    enum CodingKeys: String, CodingKey {
        case name, path, trackcount
        case isSym = "is_sym"
    }

    init(name: String, path: String, trackcount: Int = 0, isSym: Bool = false) {
        self.name = name
        self.path = path
        self.trackcount = trackcount
        self.isSym = isSym
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let rawName = try c.decodeIfPresent(String.self, forKey: .name) ?? ""
        name = TextEncodingFixer.shared.fix(rawName)
        path = try c.decodeIfPresent(String.self, forKey: .path) ?? ""
        trackcount = (try? c.decodeIfPresent(Int.self, forKey: .trackcount)) ?? 0
        isSym = (try? c.decodeIfPresent(Bool.self, forKey: .isSym)) ?? false
    }
}

/// POST /folder 响应
struct FolderContentResponse: Decodable {
    let path: String?
    let folders: [FolderItem]
    let tracks: [Track]
    let total: Int?

    enum CodingKeys: String, CodingKey {
        case path, folders, tracks, total
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        path = try? c.decodeIfPresent(String.self, forKey: .path)
        folders = (try? c.decodeIfPresent([FolderItem].self, forKey: .folders)) ?? []
        tracks = (try? c.decodeIfPresent([Track].self, forKey: .tracks)) ?? []
        total = try? c.decodeIfPresent(Int.self, forKey: .total)
    }
}

/// GET /folder/tracks/all 响应
struct FolderAllTracksResponse: Decodable {
    let tracks: [Track]
}

// MARK: - 歌单 Playlist

struct PlaylistSettings: Codable, Hashable {
    var hasGif: Bool
    var bannerPos: Int
    var squareImg: Bool
    var pinned: Bool

    enum CodingKeys: String, CodingKey {
        case hasGif = "has_gif"
        case bannerPos = "banner_pos"
        case squareImg = "square_img"
        case pinned
    }

    init(hasGif: Bool = false, bannerPos: Int = 50, squareImg: Bool = false, pinned: Bool = false) {
        self.hasGif = hasGif
        self.bannerPos = bannerPos
        self.squareImg = squareImg
        self.pinned = pinned
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        hasGif = (try? c.decodeIfPresent(Bool.self, forKey: .hasGif)) ?? false
        bannerPos = (try? c.decodeIfPresent(Int.self, forKey: .bannerPos)) ?? 50
        squareImg = (try? c.decodeIfPresent(Bool.self, forKey: .squareImg)) ?? false
        pinned = (try? c.decodeIfPresent(Bool.self, forKey: .pinned)) ?? false
    }
}

/// 歌单模型（兼容普通数字 ID 和系统自定义字符串 ID 如 "recentlyadded"）
struct Playlist: Codable, Hashable, Identifiable {
    let id: String
    var name: String
    let image: String?
    let thumb: String?
    let hasImage: Bool
    let images: [String]
    let count: Int
    let duration: Int
    var pinned: Bool
    let lastUpdated: String
    let settings: PlaylistSettings

    /// 是否是系统内置歌单（不可删除/重命名）
    var isSystemPlaylist: Bool {
        Int(id) == nil
    }

    /// 有效的歌单自定义封面文件名
    var validCustomImage: String? {
        guard hasImage, let img = image, !img.isEmpty, img != "None" else { return nil }
        return img
    }

    enum CodingKeys: String, CodingKey {
        case id, name, image, thumb, images, count, duration, pinned, settings
        case hasImage = "has_image"
        case lastUpdated = "last_updated"
        case fallbackLastUpdated = "_last_updated"
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        if let intID = try? c.decode(Int.self, forKey: .id) {
            id = String(intID)
        } else if let strID = try? c.decode(String.self, forKey: .id) {
            id = strID
        } else {
            id = UUID().uuidString
        }
        name = try c.decodeIfPresent(String.self, forKey: .name) ?? "未命名歌单"
        image = try? c.decodeIfPresent(String.self, forKey: .image)
        thumb = try? c.decodeIfPresent(String.self, forKey: .thumb)
        hasImage = (try? c.decodeIfPresent(Bool.self, forKey: .hasImage)) ?? false
        count = (try? c.decodeIfPresent(Int.self, forKey: .count)) ?? 0
        duration = (try? c.decodeIfPresent(Int.self, forKey: .duration)) ?? 0
        settings = (try? c.decodeIfPresent(PlaylistSettings.self, forKey: .settings)) ?? PlaylistSettings()
        pinned = (try? c.decodeIfPresent(Bool.self, forKey: .pinned)) ?? settings.pinned
        let rawUpdated = (try? c.decodeIfPresent(String.self, forKey: .fallbackLastUpdated))
        let normalUpdated = (try? c.decodeIfPresent(String.self, forKey: .lastUpdated)) ?? ""
        lastUpdated = (rawUpdated?.isEmpty == false) ? (rawUpdated ?? normalUpdated) : normalUpdated

        // 兼容后端可能返回的 [String] 或 [["image": "...", "color": "..."]]
        if let strImages = try? c.decodeIfPresent([String].self, forKey: .images) {
            images = strImages
        } else if let dictImages = try? c.decodeIfPresent([[String: String]].self, forKey: .images) {
            images = dictImages.compactMap { $0["image"] }
        } else {
            images = []
        }
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id)
        try c.encode(name, forKey: .name)
        try c.encodeIfPresent(image, forKey: .image)
        try c.encodeIfPresent(thumb, forKey: .thumb)
        try c.encode(hasImage, forKey: .hasImage)
        try c.encode(images, forKey: .images)
        try c.encode(count, forKey: .count)
        try c.encode(duration, forKey: .duration)
        try c.encode(pinned, forKey: .pinned)
        try c.encode(lastUpdated, forKey: .lastUpdated)
        try c.encode(settings, forKey: .settings)
    }
}

struct PlaylistsResponse: Decodable {
    let data: [Playlist]
}

struct CreatePlaylistResponse: Decodable {
    let playlist: Playlist
}

struct PlaylistDetailResponse: Decodable {
    let info: Playlist?
    let tracks: [Track]

    enum CodingKeys: String, CodingKey {
        case info, tracks
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        info = try? c.decodeIfPresent(Playlist.self, forKey: .info)
        tracks = (try? c.decodeIfPresent([Track].self, forKey: .tracks)) ?? []
    }
}

// MARK: - 通用列表、收藏、搜索

struct PaginatedAlbumsResponse: Decodable {
    let items: [Album]
    let total: Int
}

struct PaginatedArtistsResponse: Decodable {
    let items: [Artist]
    let total: Int
}

struct FavoritesOverviewResponse: Decodable {
    let tracks: [Track]
    let albums: [Album]
    let artists: [Artist]
    let count: FavoritesCount?

    struct FavoritesCount: Decodable {
        let tracks: Int
        let albums: Int
        let artists: Int
    }

    enum CodingKeys: String, CodingKey {
        case tracks, albums, artists, count
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        tracks = (try? c.decodeIfPresent([Track].self, forKey: .tracks)) ?? []
        albums = (try? c.decodeIfPresent([Album].self, forKey: .albums)) ?? []
        artists = (try? c.decodeIfPresent([Artist].self, forKey: .artists)) ?? []
        count = try? c.decodeIfPresent(FavoritesCount.self, forKey: .count)
    }
}

struct SearchTopResponse: Decodable {
    let tracks: [Track]
    let albums: [Album]
    let artists: [Artist]

    enum CodingKeys: String, CodingKey {
        case tracks, albums, artists
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        tracks = (try? c.decodeIfPresent([Track].self, forKey: .tracks)) ?? []
        albums = (try? c.decodeIfPresent([Album].self, forKey: .albums)) ?? []
        artists = (try? c.decodeIfPresent([Artist].self, forKey: .artists)) ?? []
    }
}

struct SearchMoreResponse<T: Decodable>: Decodable {
    let results: [T]
    let more: Bool
}

// MARK: - 首页动态分组

enum HomeCardItem: Identifiable, Hashable {
    case album(Album)
    case artist(Artist)
    case track(Track)
    case playlist(Playlist)
    case folder(path: String, count: Int)
    case favorite(count: Int, image: String?)

    var id: String {
        switch self {
        case .album(let a): return "album-\(a.albumhash)"
        case .artist(let a): return "artist-\(a.artisthash)"
        case .track(let t): return "track-\(t.trackhash)"
        case .playlist(let p): return "playlist-\(p.id)"
        case .folder(let path, _): return "folder-\(path)"
        case .favorite: return "favorite-shortcut"
        }
    }
}

struct HomeSection: Identifiable {
    let id: String
    let title: String
    let description: String
    let items: [HomeCardItem]
}

/// 首页原始解码辅助结构
struct RawHomeEntry: Decodable {
    let type: String
    let item: RawHomePayload?

    struct RawHomePayload: Decodable {
        let album: Album?
        let artist: Artist?
        let track: Track?
        let playlist: Playlist?
        let folderPath: String?
        let folderCount: Int?
        let favCount: Int?
        let favImage: String?

        init(from decoder: Decoder) throws {
            album = try? Album(from: decoder)
            artist = try? Artist(from: decoder)
            track = try? Track(from: decoder)
            playlist = try? Playlist(from: decoder)

            let container = try? decoder.container(keyedBy: DynamicKeys.self)
            folderPath = try? container?.decodeIfPresent(String.self, forKey: DynamicKeys(stringValue: "path")!)
            folderCount = try? container?.decodeIfPresent(Int.self, forKey: DynamicKeys(stringValue: "count")!)
            favCount = folderCount
            favImage = try? container?.decodeIfPresent(String.self, forKey: DynamicKeys(stringValue: "image")!)
        }

        struct DynamicKeys: CodingKey {
            var stringValue: String
            var intValue: Int?
            init?(stringValue: String) { self.stringValue = stringValue }
            init?(intValue: Int) { self.intValue = intValue; self.stringValue = "\(intValue)" }
        }
    }

    func toCardItem() -> HomeCardItem? {
        guard let payload = item else { return nil }
        switch type {
        case "album":
            guard let album = payload.album, !album.albumhash.isEmpty else { return nil }
            return .album(album)
        case "artist":
            guard let artist = payload.artist, !artist.artisthash.isEmpty else { return nil }
            return .artist(artist)
        case "track":
            guard let track = payload.track, !track.trackhash.isEmpty else { return nil }
            return .track(track)
        case "playlist":
            guard let playlist = payload.playlist else { return nil }
            return .playlist(playlist)
        case "folder":
            guard let path = payload.folderPath else { return nil }
            return .folder(path: path, count: payload.folderCount ?? 0)
        case "favorite":
            return .favorite(count: payload.favCount ?? 0, image: payload.favImage)
        default:
            return nil
        }
    }
}

struct RawHomeSectionBody: Decodable {
    let title: String?
    let description: String?
    let items: [RawHomeEntry]?
}

// MARK: - 歌词 Lyrics

struct LyricLine: Identifiable, Hashable {
    let id = UUID()
    /// 时间戳（秒）；非同步歌词为 nil
    let timeSeconds: Double?
    let text: String
}

struct LyricsResponse: Decodable {
    let synced: Bool
    let lines: [LyricLine]
    let copyright: String?

    enum CodingKeys: String, CodingKey {
        case lyrics, synced, copyright, error
    }

    struct SyncedLyricDTO: Decodable {
        let time: Double
        let text: String
    }

    init(synced: Bool, lines: [LyricLine], copyright: String? = nil) {
        self.synced = synced
        self.lines = lines
        self.copyright = copyright
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        copyright = try? c.decodeIfPresent(String.self, forKey: .copyright)
        let explicitSynced = try? c.decodeIfPresent(Bool.self, forKey: .synced)

        // 同时兼容 /lyrics（含 synced 字段）与 /plugins/lyrics/search（直接返回同步数组不含 synced 字段）
        if let syncedItems = try? c.decode([SyncedLyricDTO].self, forKey: .lyrics), !syncedItems.isEmpty {
            synced = explicitSynced ?? true
            lines = syncedItems
                .map { LyricLine(timeSeconds: max(0, $0.time / 1000.0), text: TextEncodingFixer.shared.fix($0.text)) }
                .sorted { ($0.timeSeconds ?? 0) < ($1.timeSeconds ?? 0) }
        } else if let plainItems = try? c.decode([String].self, forKey: .lyrics) {
            synced = false
            lines = plainItems.map { LyricLine(timeSeconds: nil, text: TextEncodingFixer.shared.fix($0)) }
        } else {
            synced = false
            lines = []
        }
    }
}

// MARK: - 听歌统计与排行榜 Stats & Charts（对齐 Swing Music v3.0.0 scrobble/__init__.py）

struct StatItem: Decodable, Identifiable, Hashable {
    var id: String { cssclass }
    let cssclass: String
    let text: String
    let value: String
    let image: String?

    enum CodingKeys: String, CodingKey {
        case cssclass, text, value, image
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        cssclass = (try? c.decodeIfPresent(String.self, forKey: .cssclass)) ?? UUID().uuidString
        text = (try? c.decodeIfPresent(String.self, forKey: .text)) ?? ""
        if let strVal = try? c.decode(String.self, forKey: .value) {
            value = TextEncodingFixer.shared.fix(strVal)
        } else if let intVal = try? c.decode(Int.self, forKey: .value) {
            value = "\(intVal)"
        } else {
            value = "—"
        }
        image = try? c.decodeIfPresent(String.self, forKey: .image)
    }
}

struct StatsOverviewResponse: Decodable {
    let stats: [StatItem]
    let dates: String

    enum CodingKeys: String, CodingKey {
        case stats, dates
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        stats = (try? c.decodeIfPresent([StatItem].self, forKey: .stats)) ?? []
        dates = (try? c.decodeIfPresent(String.self, forKey: .dates)) ?? ""
    }
}

struct ScrobbleSummary: Decodable {
    let text: String
    let trend: String
    let dates: String

    enum CodingKeys: String, CodingKey {
        case text, trend, dates
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        text = (try? c.decodeIfPresent(String.self, forKey: .text)) ?? ""
        trend = (try? c.decodeIfPresent(String.self, forKey: .trend)) ?? "stable"
        dates = (try? c.decodeIfPresent(String.self, forKey: .dates)) ?? ""
    }
}

struct TopTracksResponse: Decodable {
    let tracks: [Track]
    let scrobbles: ScrobbleSummary?

    enum CodingKeys: String, CodingKey {
        case tracks, scrobbles
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        tracks = (try? c.decodeIfPresent([Track].self, forKey: .tracks)) ?? []
        scrobbles = try? c.decodeIfPresent(ScrobbleSummary.self, forKey: .scrobbles)
    }
}

struct TopArtistsResponse: Decodable {
    let artists: [Artist]
    let scrobbles: ScrobbleSummary?

    enum CodingKeys: String, CodingKey {
        case artists, scrobbles
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        artists = (try? c.decodeIfPresent([Artist].self, forKey: .artists)) ?? []
        scrobbles = try? c.decodeIfPresent(ScrobbleSummary.self, forKey: .scrobbles)
    }
}

struct TopAlbumsResponse: Decodable {
    let albums: [Album]
    let scrobbles: ScrobbleSummary?

    enum CodingKeys: String, CodingKey {
        case albums, scrobbles
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        albums = (try? c.decodeIfPresent([Album].self, forKey: .albums)) ?? []
        scrobbles = try? c.decodeIfPresent(ScrobbleSummary.self, forKey: .scrobbles)
    }
}
