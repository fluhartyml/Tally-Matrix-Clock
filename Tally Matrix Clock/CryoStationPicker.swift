//
//  CryoStationPicker.swift
//  Tally Matrix Clock
//
//  Created by Michael Fluharty on 3/31/26.
//

import SwiftUI
import MusicKit

// REM 2026 DEC 04: a follower never plays, so its own player.currentStation is always none and its
// checkmarks never showed. A follower shows the leader's station instead (musicStationRaw, synced by iCloud).
@MainActor
private func shownStation(_ player: MusicPlaybackManager, _ settings: CloudSettings) -> MusicStationOption {
    let isFollower = !settings.leaderDeviceName.isEmpty && !settings.isLeader
    guard isFollower else { return player.currentStation }
    return MusicStationOption(rawValue: settings.musicStationRaw) ?? .none
}

// Roadmap 038: each music category is a NavigationLink that opens its own list,
// instead of folding open in place. Apple's Disclosure Controls are not supported on tvOS.
struct CryoStationPicker: View {
    @Bindable var player: MusicPlaybackManager
    var settings: CloudSettings

    var body: some View {
        ForEach(StationCategory.allCases, id: \.self) { category in
            NavigationLink {
                StationCategoryList(category: category, player: player, settings: settings)
            } label: {
                HStack {
                    SettingsFocusLabel(category.rawValue)
                    Spacer()
                    if shownStation(player, settings) != .none && shownStation(player, settings).category == category {
                        Image(systemName: "checkmark")
                    }
                }
            }
        }

        NavigationLink {
            MyMusicList(player: player, settings: settings)
        } label: {
            Label("My Music", systemImage: "music.note.house.fill")
        }
    }
}

private struct StationCategoryList: View {
    let category: StationCategory
    @Bindable var player: MusicPlaybackManager
    var settings: CloudSettings

    var body: some View {
        List {
            if category == .billboard {
                StationPlayRow(station: .top100USA, player: player, settings: settings)
                ForEach(BillboardDecade.allCases, id: \.self) { decade in
                    NavigationLink {
                        StationList(
                            title: decade.rawValue,
                            stations: MusicStationOption.stations(for: decade),
                            player: player,
                            settings: settings
                        )
                    } label: {
                        HStack {
                            SettingsFocusLabel(decade.rawValue)
                            Spacer()
                            if shownStation(player, settings).decade == decade {
                                Image(systemName: "checkmark")
                            }
                        }
                    }
                }
            } else {
                ForEach(MusicStationOption.stations(for: category), id: \.self) { station in
                    StationPlayRow(station: station, player: player, settings: settings)
                }

                if category == .nature {
                    NavigationLink {
                        StationList(
                            title: "ASMR",
                            stations: MusicStationOption.asmrStations,
                            player: player,
                            settings: settings
                        )
                    } label: {
                        HStack {
                            SettingsFocusLabel("ASMR")
                            Spacer()
                            if MusicStationOption.asmrStations.contains(shownStation(player, settings)) {
                                Image(systemName: "checkmark")
                            }
                        }
                    }
                }
            }
        }
        .navigationTitle(category.rawValue)
    }
}

private struct StationList: View {
    let title: String
    let stations: [MusicStationOption]
    @Bindable var player: MusicPlaybackManager
    var settings: CloudSettings

    var body: some View {
        List {
            ForEach(stations, id: \.self) { station in
                StationPlayRow(station: station, player: player, settings: settings)
            }
        }
        .navigationTitle(title)
    }
}

private struct StationPlayRow: View {
    let station: MusicStationOption
    @Bindable var player: MusicPlaybackManager
    var settings: CloudSettings

    /// REM 2026 DEC 04 — his Apr 04 ruling: "all tvs can alter settings and music choices", and
    /// only the leader plays (AirPlay 2 to the rest). A follower sends the station to the leader;
    /// before this it played it locally and the follower mute stopped it a second later.
    private var isFollower: Bool { !settings.leaderDeviceName.isEmpty && !settings.isLeader }

    var body: some View {
        Button {
            if isFollower {
                settings.requestedStation = station.rawValue
            } else {
                settings.musicStationRaw = station.rawValue   // saved + synced, so a restart keeps it
                Task { await player.play(station: station) }
            }
        } label: {
            HStack {
                SettingsFocusLabel(station.rawValue)
                Spacer()
                if shownStation(player, settings) == station {
                    Image(systemName: "checkmark")
                }
            }
        }
    }
}

// REM 2026 DEC 04 — his word: "if i initiate a new station from a follower or a my music playlist it should
// be sent to the leader". Every My Music play button goes through here: a follower sends the pick to the
// leader (which plays it; AirPlay 2 carries it back), and never starts Apple Music itself.
@MainActor
private func playMyMusic(settings: CloudSettings, kind: CloudSettings.MyMusicKind, id: MusicItemID,
                         title: String, playHere: @escaping () async -> Void) {
    let isFollower = !settings.leaderDeviceName.isEmpty && !settings.isLeader
    if isFollower {
        if let request = CloudSettings.encodeMyMusicRequest(kind: kind, id: id.rawValue, title: title) {
            settings.requestedStation = request
        }
    } else {
        settings.musicStationRaw = MusicStationOption.none.rawValue
        Task { await playHere() }
    }
}

private struct MyMusicList: View {
    @Bindable var player: MusicPlaybackManager
    var settings: CloudSettings

    var body: some View {
        List {
            NavigationLink {
                PlaylistLibraryList(player: player, settings: settings)
            } label: {
                HStack {
                    SettingsFocusLabel("Playlists")
                    Spacer()
                    Text("\(player.libraryPlaylists.count)")
                }
            }

            NavigationLink {
                AlbumLibraryList(player: player, settings: settings)
            } label: {
                HStack {
                    SettingsFocusLabel("Albums")
                    Spacer()
                    Text("\(player.libraryAlbums.count)")
                }
            }

            NavigationLink {
                ArtistLibraryList(player: player, settings: settings)
            } label: {
                HStack {
                    SettingsFocusLabel("Artists")
                    Spacer()
                    Text("\(player.libraryArtists.count)")
                }
            }
        }
        .navigationTitle("My Music")
        .task {
            await player.loadLibrary()
        }
    }
}

private struct PlaylistLibraryList: View {
    @Bindable var player: MusicPlaybackManager
    var settings: CloudSettings

    var body: some View {
        List {
            ForEach(player.libraryPlaylists, id: \.id) { playlist in
                NavigationLink {
                    PlaylistTrackList(playlist: playlist, player: player, settings: settings)
                } label: {
                    SettingsFocusLabel(playlist.name)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .navigationTitle("Playlists")
    }
}

private struct PlaylistTrackList: View {
    let playlist: Playlist
    @Bindable var player: MusicPlaybackManager
    var settings: CloudSettings
    @State private var songs: [Song] = []

    var body: some View {
        List {
            Button {
                playMyMusic(settings: settings, kind: .playlist, id: playlist.id, title: playlist.name) {
                    await player.playPlaylist(playlist)
                }
            } label: {
                Label("Play All (\(songs.count) tracks)", systemImage: "play.fill")
            }

            ForEach(songs, id: \.id) { song in
                Button {
                    playMyMusic(settings: settings, kind: .song, id: song.id, title: song.title) {
                        await player.playSong(song)
                    }
                } label: {
                    HStack {
                        SettingsFocusLabel(song.title)
                            .fixedSize(horizontal: false, vertical: true)
                        Spacer()
                        Text(song.artistName)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
        }
        .navigationTitle(playlist.name)
        .task {
            let detailed = try? await playlist.with([.tracks])
            let tracks = detailed?.tracks ?? []
            songs = tracks.compactMap { track in
                if case let .song(song) = track { return song }
                return nil
            }
        }
    }
}

private struct AlbumLibraryList: View {
    @Bindable var player: MusicPlaybackManager
    var settings: CloudSettings

    var body: some View {
        List {
            ForEach(player.libraryAlbums, id: \.id) { album in
                Button {
                    playMyMusic(settings: settings, kind: .album, id: album.id, title: album.title) {
                        await player.playAlbum(album)
                    }
                } label: {
                    VStack(alignment: .leading, spacing: 4) {
                        SettingsFocusLabel(album.title)
                            .fixedSize(horizontal: false, vertical: true)
                        Text(album.artistName)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
        }
        .navigationTitle("Albums")
    }
}

private struct ArtistLibraryList: View {
    @Bindable var player: MusicPlaybackManager
    var settings: CloudSettings

    var body: some View {
        List {
            ForEach(player.libraryArtists, id: \.id) { artist in
                Button {
                    settings.musicStationRaw = MusicStationOption.none.rawValue
                    Task { await player.loadSongs(for: artist) }
                } label: {
                    SettingsFocusLabel(artist.name)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .navigationTitle("Artists")
    }
}
