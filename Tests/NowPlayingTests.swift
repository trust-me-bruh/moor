import AppKit
import SwiftUI
import Testing
@testable import Moor

/// What the players answer, without a player: each test makes up the answers.
struct PlayerReadingTests {
    /// Answers like a player with these properties. A missing one gets the error that a player gives for it.
    private func get(state: String, song: [String: String] = [:]) -> PlayerEvents.Get {
        { property, ofSong in
            if !ofSong && property == "pPlS" { return NSAppleEventDescriptor(enumCode: PlayerEvents.code(state)) }
            guard ofSong, let text = song[property] else { throw PlayerEvents.Failure.other }
            return NSAppleEventDescriptor(string: text)
        }
    }

    private let song = ["pnam": "Blue Train", "pArt": "John Coltrane", "aUrl": "https://i.scdn.co/image/1"]

    @Test(arguments: MusicPlayer.allCases) func readsTheSong(player: MusicPlayer) {
        let cover = player == .spotify ? URL(string: "https://i.scdn.co/image/1") : nil
        var expected = Song(title: "Blue Train", artist: "John Coltrane", isPlaying: true, cover: cover)
        #expect(PlayerEvents.read(player, heard: nil, get: get(state: "kPSP", song: song)) == .song(expected))
        expected.isPlaying = false
        #expect(PlayerEvents.read(player, heard: nil, get: get(state: "kPSp", song: song)) == .song(expected))
    }

    @Test(arguments: MusicPlayer.allCases) func aStoppedPlayerHasNoSong(player: MusicPlayer) {
        #expect(PlayerEvents.read(player, heard: nil, get: get(state: "kPSS", song: song)) == .nothing)
    }

    @Test(arguments: [(PlayerEvents.Failure.needsPermission, PlayerReading.needsPermission), (.noAnswer, .noAnswer),
                      (.other, .nothing)])
    func saysWhyThereIsNoSong(failure: PlayerEvents.Failure, reading: PlayerReading) {
        #expect(PlayerEvents.read(.music, heard: nil) { _, _ in throw failure } == reading)
    }

    /// Music plays many streamed songs without saying which one it is, but it announces them.
    @Test func usesWhatMusicAnnouncedWhenItDoesNotAnswer() {
        let heard = MusicAnnouncements.song(in: ["Name": "Naima", "Artist": "John Coltrane", "Player State": "Playing"])
        #expect(PlayerEvents.read(.music, heard: heard, get: get(state: "kPSp"))
                == .song(Song(title: "Naima", artist: "John Coltrane", isPlaying: false)))
        // There are still controls if Moor was opened too late to hear it.
        #expect(PlayerEvents.read(.music, heard: nil, get: get(state: "kPSP")) == .song(Song(title: "", artist: "", isPlaying: true)))
        #expect(PlayerEvents.read(.spotify, heard: heard, get: get(state: "kPSP")) == .nothing)
        // An answer counts for more than what was announced before.
        #expect(PlayerEvents.read(.music, heard: heard, get: get(state: "kPSP", song: song))
                == .song(Song(title: "Blue Train", artist: "John Coltrane", isPlaying: true)))
    }

    @Test func anAnnouncementWithoutASongIsNone() {
        #expect(MusicAnnouncements.song(in: nil) == nil)
        #expect(MusicAnnouncements.song(in: ["Player State": "Stopped"]) == nil)
        #expect(MusicAnnouncements.song(in: ["Name": "", "Player State": "Playing"]) == nil)
    }

    @Test func loadsCoversOnlySecurely() {
        #expect(PlayerEvents.webAddress("https://i.scdn.co/image/1") != nil)
        for text in ["http://i.scdn.co/image/1", "file:///etc/hosts", "https://", ""] {
            #expect(PlayerEvents.webAddress(text) == nil)
        }
    }

    @Test func tellsRefusalsFromOtherErrors() {
        #expect(PlayerEvents.failure(-1743) == .needsPermission)
        #expect(PlayerEvents.failure(-1744) == .needsPermission)
        #expect(PlayerEvents.failure(-1712) == .noAnswer)
        #expect(PlayerEvents.failure(-600) == .noAnswer)
        #expect(PlayerEvents.failure(-1728) == .other)
    }

    @Test func knowsThePlayersByTheirIdentifier() throws {
        let folder = try SettingsFolder()
        for (id, player) in [("com.spotify.client", MusicPlayer.spotify), ("com.apple.Music", .music), ("com.example.other", nil)] {
            let contents = folder.url.appendingPathComponent("\(id).app/Contents")
            try FileManager.default.createDirectory(at: contents, withIntermediateDirectories: true)
            try PropertyListSerialization.data(fromPropertyList: ["CFBundleIdentifier": id, "CFBundlePackageType": "APPL"],
                                               format: .xml, options: 0)
                .write(to: contents.appendingPathComponent("Info.plist"))
            #expect(MusicPlayer(DockItem(kind: .file, target: contents.deletingLastPathComponent().path)) == player)
        }
        #expect(MusicPlayer(DockItem(kind: .link, target: "https://open.spotify.com")) == nil)
        #expect(MusicPlayer(DockItem(kind: .clock)) == nil)
    }
}

/// A player that plays nothing and does as it is told.
@MainActor
final class FakePlayer {
    var reading: PlayerReading
    var sent: [PlayerCommand] = []
    var coversAsked = 0

    init(_ reading: PlayerReading) { self.reading = reading }

    var connection: PlayerConnection {
        PlayerConnection(read: { await self.answer() }, send: { await self.take($0) }, cover: { _ in await self.picture() })
    }

    private func answer() -> PlayerReading { reading }

    private func take(_ command: PlayerCommand) {
        sent.append(command)
        guard case .song(var song) = reading else { return }
        if command == .playPause { song.isPlaying.toggle() } else { song.title += "+" }
        reading = .song(song)
    }

    private func picture() -> NSImage {
        coversAsked += 1
        return NSImage(size: NSSize(width: 10, height: 10))
    }
}

@MainActor
struct NowPlayingModelTests {
    static let song = Song(title: "Blue Train", artist: "John Coltrane", isPlaying: true)

    private func model(_ player: FakePlayer) -> NowPlayingModel {
        NowPlayingModel(player: .spotify, connection: player.connection)
    }

    private func waitForCover(_ model: NowPlayingModel) async throws {
        for _ in 0..<200 where model.cover == nil { try await Task.sleep(for: .milliseconds(10)) }
        try #require(model.cover != nil)
    }

    @Test func controlsReachThePlayerAndShowWhatChanged() async throws {
        let player = FakePlayer(.song(Self.song))
        let model = model(player)
        await model.refresh()
        #expect(model.song == Self.song)
        await model.perform(.playPause)
        #expect(model.song?.isPlaying == false)
        await model.perform(.next)
        #expect(model.song?.title == "Blue Train+")
        await model.perform(.previous)
        #expect(player.sent == [.playPause, .next, .previous])
    }

    /// The cover is loaded once for each song, not every second.
    @Test func loadsTheCoverOnceForEachSong() async throws {
        let player = FakePlayer(.song(Self.song))
        let model = model(player)
        await model.refresh()
        try await waitForCover(model)
        await model.refresh()
        await model.perform(.playPause)
        #expect(player.coversAsked == 1)
        #expect(model.cover != nil)
        await model.perform(.next)
        try await waitForCover(model)
        #expect(player.coversAsked == 2)
    }

    @Test func aBusyPlayerKeepsItsCard() async {
        let player = FakePlayer(.song(Self.song))
        let model = model(player)
        await model.refresh()
        player.reading = .noAnswer
        await model.refresh()
        #expect(model.song == Self.song)
        player.reading = .nothing
        await model.refresh()
        #expect(!model.hasCard)
    }

    @Test func asksForPermissionOnlyUntilItIsGiven() async {
        let player = FakePlayer(.needsPermission)
        let model = model(player)
        #expect(!model.hasCard)
        await model.refresh()
        #expect(model.needsPermission && model.hasCard)
        player.reading = .song(Self.song)
        await model.refresh()
        #expect(!model.needsPermission && model.hasCard)
    }

    // MARK: Next to the window previews

    private func preview(_ reading: PlayerReading, showsWindows: Bool) async -> PreviewModel {
        let model = PreviewModel(item: app("Spotify"), showsWindows: showsWindows, nowPlaying: model(FakePlayer(reading)))
        await model.nowPlaying?.refresh()
        return model
    }

    @Test func theSongNeedsNoWindowPreviews() async {
        #expect(await preview(.song(Self.song), showsWindows: false).hasContents)
        #expect(await preview(.needsPermission, showsWindows: false).hasContents)
        #expect(await !preview(.nothing, showsWindows: false).hasContents)
    }

    /// Without the permission for the player, the windows are shown all the same.
    @Test func windowPreviewsNeedNoPlayer() async {
        let withoutPlayer = PreviewModel(item: app("Spotify")).hasContents
        #expect(await preview(.nothing, showsWindows: true).hasContents == withoutPlayer)
        #expect(await preview(.needsPermission, showsWindows: true).hasContents)
    }

    // MARK: Drawing

    @Test func aLongTitleDoesNotMakeTheCardWider() async {
        for title in ["Blue Train", String(repeating: "A very long title ", count: 20)] {
            var song = Self.song
            song.title = title
            let model = model(FakePlayer(.song(song)))
            await model.refresh()
            let size = NSHostingView(rootView: NowPlayingCard(model: model)).fittingSize
            #expect(size.width == NowPlayingCard.width)
            #expect(size.height == 48)
        }
    }

    @Test func thereIsNoCardWithoutASong() async {
        let model = model(FakePlayer(.nothing))
        await model.refresh()
        let size = NSHostingView(rootView: NowPlayingCard(model: model)).fittingSize
        #expect(size.height == 0)
    }
}
