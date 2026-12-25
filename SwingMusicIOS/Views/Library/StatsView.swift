import SwiftUI

/// Swing Music v3 听歌统计与排行榜页面（支持 本周 / 本月 / 今年 / 全部 + 按时长 / 按次数）
struct StatsView: View {
    @ObservedObject var playlistVM: PlaylistViewModel
    @ObservedObject private var playback = PlaybackManager.shared

    enum Period: String, CaseIterable, Identifiable {
        case week = "week"
        case month = "month"
        case year = "year"
        case alltime = "alltime"

        var id: String { rawValue }
        var title: String {
            switch self {
            case .week: return "本周"
            case .month: return "本月"
            case .year: return "今年"
            case .alltime: return "全部"
            }
        }
    }

    enum OrderBy: String, CaseIterable, Identifiable {
        case playduration = "playduration"
        case playcount = "playcount"

        var id: String { rawValue }
        var title: String {
            switch self {
            case .playduration: return "按听歌时长"
            case .playcount: return "按播放次数"
            }
        }
    }

    enum ChartTab: Int {
        case tracks = 0
        case artists = 1
        case albums = 2
    }

    @State private var period: Period = .month
    @State private var orderBy: OrderBy = .playduration
    @State private var chartTab: ChartTab = .tracks

    @State private var overview: StatsOverviewResponse?
    @State private var topTracks: [Track] = []
    @State private var topArtists: [Artist] = []
    @State private var topAlbums: [Album] = []
    @State private var summary: ScrobbleSummary?
    @State private var isLoading: Bool = false
    @State private var errorMessage: String?
    @State private var trackForPlaylist: Track?

    private let statGridColumns = [
        GridItem(.flexible(), spacing: 10),
        GridItem(.flexible(), spacing: 10)
    ]

    var body: some View {
        List {
            // MARK: - 本周概览统计卡片
            if let overview = overview, !overview.stats.isEmpty {
                Section(header: HStack {
                    Text("听歌概览")
                    Spacer()
                    if !overview.dates.isEmpty {
                        Text(overview.dates)
                            .font(.caption2)
                            .foregroundColor(.secondary)
                    }
                }) {
                    LazyVGrid(columns: statGridColumns, spacing: 10) {
                        ForEach(overview.stats) { item in
                            VStack(alignment: .leading, spacing: 5) {
                                HStack(spacing: 6) {
                                    Image(systemName: iconForStat(item.cssclass))
                                        .font(.caption)
                                        .foregroundColor(colorForStat(item.cssclass))
                                    Text(localizedStatLabel(item.text))
                                        .font(.caption2)
                                        .foregroundColor(.secondary)
                                        .lineLimit(1)
                                }
                                Text(item.value)
                                    .font(.subheadline.bold())
                                    .foregroundColor(.primary)
                                    .lineLimit(2)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(10)
                            .background(Color(UIColor.secondarySystemBackground))
                            .cornerRadius(10)
                        }
                    }
                    .padding(.vertical, 4)
                    .listRowInsets(EdgeInsets(top: 6, leading: 12, bottom: 6, trailing: 12))
                }
            }

            // MARK: - 榜单维度筛选
            Section {
                VStack(spacing: 10) {
                    Picker("时间范围", selection: $period) {
                        ForEach(Period.allCases) { p in
                            Text(p.title).tag(p)
                        }
                    }
                    .pickerStyle(.segmented)

                    HStack {
                        Picker("分类", selection: $chartTab) {
                            Text("热门歌曲").tag(ChartTab.tracks)
                            Text("热门艺人").tag(ChartTab.artists)
                            Text("热门专辑").tag(ChartTab.albums)
                        }
                        .pickerStyle(.segmented)
                    }

                    if let s = summary, !s.text.isEmpty {
                        HStack(spacing: 6) {
                            Image(systemName: trendIcon(s.trend))
                                .font(.caption)
                                .foregroundColor(trendColor(s.trend))
                            Text(s.text)
                                .font(.caption)
                                .foregroundColor(.secondary)
                            Spacer()
                            Text(s.dates)
                                .font(.caption2)
                                .foregroundColor(.secondary)
                        }
                    }
                }
                .padding(.vertical, 4)
            }

            if let err = errorMessage {
                Section {
                    Text(err)
                        .font(.footnote)
                        .foregroundColor(.red)
                }
            }

            // MARK: - 榜单内容
            if isLoading && topTracks.isEmpty && topArtists.isEmpty && topAlbums.isEmpty {
                Section {
                    HStack {
                        Spacer()
                        ProgressView("正在加载排行榜...")
                        Spacer()
                    }
                    .padding(.vertical, 20)
                }
            } else {
                switch chartTab {
                case .tracks:
                    tracksChartSection
                case .artists:
                    artistsChartSection
                case .albums:
                    albumsChartSection
                }
            }

            Section {
                Color.clear.frame(height: 68).listRowBackground(Color.clear)
            }
        }
        .listStyle(.insetGrouped)
        .navigationTitle("听歌统计")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .navigationBarTrailing) {
                Menu {
                    ForEach(OrderBy.allCases) { ord in
                        Button {
                            orderBy = ord
                        } label: {
                            HStack {
                                Text(ord.title)
                                if orderBy == ord {
                                    Image(systemName: "checkmark")
                                }
                            }
                        }
                    }
                } label: {
                    Image(systemName: "arrow.up.arrow.down.circle")
                }
            }
        }
        .refreshable {
            await loadAll()
        }
        .task {
            await loadAll()
        }
        .onChange(of: period) { _ in
            Task { await loadCurrentChart() }
        }
        .onChange(of: orderBy) { _ in
            Task { await loadCurrentChart() }
        }
        .onChange(of: chartTab) { _ in
            Task { await loadCurrentChart() }
        }
        .sheet(item: $trackForPlaylist) { track in
            AddToPlaylistSheet(
                itemType: "tracks",
                itemHash: track.trackhash,
                itemTitle: track.title,
                playlistVM: playlistVM
            )
        }
    }

    private var tracksChartSection: some View {
        Section(header: HStack {
            Text("热门歌曲 Top \(topTracks.count)")
            Spacer()
            if !topTracks.isEmpty {
                Button("全部播放") {
                    playback.playTracks(topTracks, startingAt: 0, source: "stats:\(period.rawValue)")
                }
                .font(.caption)
            }
        }) {
            if topTracks.isEmpty {
                Text("该时间段内暂无播放记录")
                    .foregroundColor(.secondary)
            } else {
                ForEach(Array(topTracks.enumerated()), id: \.element.id) { idx, track in
                    HStack(spacing: 8) {
                        rankBadge(idx + 1)
                        TrackRowView(
                            track: track,
                            onTap: {
                                playback.playTracks(topTracks, startingAt: idx, source: "stats:\(period.rawValue)")
                            },
                            onAddToPlaylist: { t in trackForPlaylist = t }
                        )
                    }
                }
            }
        }
    }

    private var artistsChartSection: some View {
        Section(header: Text("热门艺人 Top \(topArtists.count)")) {
            if topArtists.isEmpty {
                Text("该时间段内暂无播放记录")
                    .foregroundColor(.secondary)
            } else {
                ForEach(Array(topArtists.enumerated()), id: \.element.id) { idx, artist in
                    NavigationLink {
                        ArtistDetailView(artisthash: artist.artisthash, initialName: artist.name, playlistVM: playlistVM)
                    } label: {
                        HStack(spacing: 12) {
                            rankBadge(idx + 1)
                            ArtworkView(source: .artist(image: artist.image, size: "small"), isCircular: true)
                                .frame(width: 44, height: 44)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(artist.name)
                                    .font(.body)
                                    .lineLimit(1)
                                if let help = artist.helpText, !help.isEmpty {
                                    Text(help)
                                        .font(.caption)
                                        .foregroundColor(.secondary)
                                }
                            }
                        }
                    }
                }
            }
        }
    }

    private var albumsChartSection: some View {
        Section(header: Text("热门专辑 Top \(topAlbums.count)")) {
            if topAlbums.isEmpty {
                Text("该时间段内暂无播放记录")
                    .foregroundColor(.secondary)
            } else {
                ForEach(Array(topAlbums.enumerated()), id: \.element.id) { idx, album in
                    NavigationLink {
                        AlbumDetailView(albumhash: album.albumhash, initialTitle: album.title, playlistVM: playlistVM)
                    } label: {
                        HStack(spacing: 12) {
                            rankBadge(idx + 1)
                            ArtworkView(source: .album(image: album.image, albumhash: album.albumhash, size: "small"), cornerRadius: 6)
                                .frame(width: 46, height: 46)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(album.title)
                                    .font(.body)
                                    .lineLimit(1)
                                HStack(spacing: 6) {
                                    Text(album.artistNames)
                                        .lineLimit(1)
                                    if let help = album.helpText, !help.isEmpty {
                                        Text("· \(help)")
                                    }
                                }
                                .font(.caption)
                                .foregroundColor(.secondary)
                            }
                        }
                    }
                }
            }
        }
    }

    private func rankBadge(_ rank: Int) -> some View {
        let color: Color
        switch rank {
        case 1: color = .orange
        case 2: color = .gray
        case 3: color = .brown
        default: color = .secondary
        }
        return Text("\(rank)")
            .font(.caption.bold().monospacedDigit())
            .foregroundColor(rank <= 3 ? .white : color)
            .frame(width: 24, height: 24)
            .background(rank <= 3 ? color : Color(UIColor.tertiarySystemFill))
            .clipShape(Circle())
    }

    private func loadAll() async {
        isLoading = true
        errorMessage = nil
        defer { isLoading = false }

        if let ov = try? await APIClient.shared.fetchStats() {
            overview = ov
        }
        await loadCurrentChart()
    }

    private func loadCurrentChart() async {
        isLoading = true
        errorMessage = nil
        defer { isLoading = false }

        do {
            switch chartTab {
            case .tracks:
                let res = try await APIClient.shared.fetchTopTracks(duration: period.rawValue, limit: 30, orderBy: orderBy.rawValue)
                topTracks = res.tracks
                summary = res.scrobbles
            case .artists:
                let res = try await APIClient.shared.fetchTopArtists(duration: period.rawValue, limit: 25, orderBy: orderBy.rawValue)
                topArtists = res.artists
                summary = res.scrobbles
            case .albums:
                let res = try await APIClient.shared.fetchTopAlbums(duration: period.rawValue, limit: 25, orderBy: orderBy.rawValue)
                topAlbums = res.albums
                summary = res.scrobbles
            }
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func iconForStat(_ css: String) -> String {
        switch css {
        case "toptrack": return "crown.fill"
        case "streams": return "play.circle.fill"
        case "playtime": return "clock.fill"
        case "favorites": return "heart.fill"
        default: return "music.note.list"
        }
    }

    private func colorForStat(_ css: String) -> Color {
        switch css {
        case "toptrack": return .orange
        case "streams": return .accentColor
        case "playtime": return .green
        case "favorites": return .pink
        default: return .indigo
        }
    }

    private func localizedStatLabel(_ raw: String) -> String {
        let lower = raw.lowercased()
        if lower.contains("top track") { return "本周最常听" }
        if lower.contains("in your library") { return "曲库总量" }
        if lower == "this week" { return "本周统计" }
        return raw
    }

    private func trendIcon(_ trend: String) -> String {
        switch trend {
        case "rising": return "arrow.up.right"
        case "falling": return "arrow.down.right"
        default: return "minus"
        }
    }

    private func trendColor(_ trend: String) -> Color {
        switch trend {
        case "rising": return .green
        case "falling": return .orange
        default: return .secondary
        }
    }
}
