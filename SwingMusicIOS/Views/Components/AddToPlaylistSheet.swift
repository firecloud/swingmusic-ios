import SwiftUI

/// “添加到歌单”弹窗（支持选择已有歌单或现场新建歌单，100% 兼容 iOS 15）
struct AddToPlaylistSheet: View {
    let itemType: String // "tracks" | "album" | "folder"
    let itemHash: String
    let itemTitle: String

    @ObservedObject var playlistVM: PlaylistViewModel
    @Environment(\.presentationMode) private var presentationMode

    @State private var newPlaylistName: String = ""
    @State private var statusMessage: String?
    @State private var isSubmitting: Bool = false

    var body: some View {
        NavigationView {
            List {
                Section(header: Text("新建歌单并加入")) {
                    HStack {
                        TextField("输入新歌单名称", text: $newPlaylistName)
                            .textInputAutocapitalization(.never)
                        Button("创建") {
                            Task { await createAndAdd() }
                        }
                        .disabled(newPlaylistName.trimmingCharacters(in: .whitespaces).isEmpty || isSubmitting)
                    }
                }

                if let msg = statusMessage {
                    Section {
                        Text(msg)
                            .font(.footnote)
                            .foregroundColor(.accentColor)
                    }
                }

                Section(header: Text("选择已有歌单")) {
                    if playlistVM.playlists.isEmpty {
                        Text("暂无歌单，请在上方新建")
                            .foregroundColor(.secondary)
                    } else {
                        ForEach(playlistVM.playlists.filter { !$0.isSystemPlaylist }) { playlist in
                            Button {
                                Task { await addToExisting(playlist) }
                            } label: {
                                HStack(spacing: 12) {
                                    ArtworkView(source: .playlist(playlist: playlist), cornerRadius: 6)
                                        .frame(width: 40, height: 40)
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(playlist.name)
                                            .foregroundColor(.primary)
                                        Text("\(playlist.count) 首歌曲")
                                            .font(.caption)
                                            .foregroundColor(.secondary)
                                    }
                                    Spacer()
                                    Image(systemName: "plus.circle")
                                        .foregroundColor(.accentColor)
                                }
                            }
                            .disabled(isSubmitting)
                        }
                    }
                }
            }
            .navigationTitle("添加到歌单")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭") {
                        presentationMode.wrappedValue.dismiss()
                    }
                }
            }
            .task {
                if playlistVM.playlists.isEmpty {
                    await playlistVM.loadPlaylists()
                }
            }
        }
    }

    private func createAndAdd() async {
        isSubmitting = true
        defer { isSubmitting = false }
        let name = newPlaylistName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return }

        do {
            _ = try await APIClient.shared.saveItemAsPlaylist(
                playlistName: name,
                itemType: itemType,
                itemHash: itemHash
            )
            await playlistVM.loadPlaylists()
            presentationMode.wrappedValue.dismiss()
        } catch {
            statusMessage = error.localizedDescription
        }
    }

    private func addToExisting(_ playlist: Playlist) async {
        isSubmitting = true
        defer { isSubmitting = false }

        do {
            try await APIClient.shared.addToPlaylist(
                playlistID: playlist.id,
                itemType: itemType,
                itemHash: itemHash
            )
            await playlistVM.loadPlaylists()
            presentationMode.wrappedValue.dismiss()
        } catch {
            statusMessage = error.localizedDescription
        }
    }
}
