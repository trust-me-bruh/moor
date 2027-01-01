import AppKit
import SwiftUI
import Testing
@testable import Moor

/// What the script answers, and what Moor makes of it.
struct NowPlayingAnswerTests {
    private func read(_ json: String) -> NowPlaying? { NowPlaying(Data(json.utf8)) }

    @Test func readsTheSongOfAnApp() {
        let playing = read(#"{"title":"Blue Train","artist":"John Coltrane","app":"com.google.Chrome","parent":null,"isPlaying":true}"#)
        #expect(playing?.song == Song(title: "Blue Train", artist: "John Coltrane", isPlaying: true))
        #expect(playing?.apps == ["com.google.Chrome"])
    }

    /// Safari plays through a helper that all apps with web pages share.
    @Test func knowsTheBrowserBehindAHelper() {
        let playing = read(#"{"title":"Naima","app":"com.apple.WebKit.GPU","parent":"com.apple.Safari","isPlaying":false}"#)
        #expect(playing?.apps == ["com.apple.WebKit.GPU", "com.apple.Safari"])
        #expect(playing?.song == Song(title: "Naima", artist: "", isPlaying: false))
    }

    @Test(arguments: ["", "{}", "null", "not json", #"{"title":null,"app":"com.google.Chrome"}"#, #"{"title":"","app":"a"}"#])
    func thereIsNoSongWithoutATitle(answer: String) { #expect(read(answer) == nil) }

    /// The numbers are macOS's own.
    @Test func sendsTheRightNumbers() {
        #expect(PlayerCommand.playPause.rawValue == 2)
        #expect(PlayerCommand.next.rawValue == 4)
        #expect(PlayerCommand.previous.rawValue == 5)
    }

    @Test func aScriptThatFailsOrHangsGivesNothing() {
        #expect(PlayerScript.answer(to: [], source: "function run() { return 'yes' }").map { String(decoding: $0, as: UTF8.self) } == "yes\n")
        #expect(PlayerScript.answer(to: [], source: "function run() { throw new Error('no') }") == nil)
        let start = Date()
        #expect(PlayerScript.answer(to: [], source: "function run() { delay(30) }", limit: 1) == nil)
        #expect(Date().timeIntervalSince(start) < 10)
    }
}

/// The interface is not public, so this shows when a new macOS no longer has it. Nothing plays on GitHub's Macs, so
/// only the pieces are checked.
@Suite(.enabled(if: ProcessInfo.processInfo.isOperatingSystemAtLeast(.init(majorVersion: 26, minorVersion: 0, patchVersion: 0))))
struct NowPlayingInterfaceTests {
    @Test func macOSStillHasTheInterface() throws {
        let bundle = try #require(Bundle(path: "/System/Library/PrivateFrameworks/MediaRemote.framework"))
        try #require(bundle.load())
        let request: AnyClass = try #require(NSClassFromString("MRNowPlayingRequest"))
        for name in ["localNowPlayingPlayerPath", "localNowPlayingItem", "localIsPlaying"] {
            #expect(class_getClassMethod(request, NSSelectorFromString(name)) != nil, "\(name)")
        }
        let library = try #require(dlopen("/System/Library/PrivateFrameworks/MediaRemote.framework/MediaRemote", RTLD_LAZY))
        #expect(dlsym(library, "MRMediaRemoteSendCommand") != nil)
    }
}

/// A player that plays nothing and does as it is told.
@MainActor
final class FakePlayer {
    var playing: NowPlaying?
    var sent: [PlayerCommand] = []

    init(_ playing: NowPlaying?) { self.playing = playing }

    static func answer(_ title: String, from app: String, isPlaying: Bool = true) -> NowPlaying? {
        NowPlaying(Data(#"{"title":"\#(title)","artist":"Artist","app":"\#(app)","isPlaying":\#(isPlaying)}"#.utf8))
    }

    var connection: PlayerConnection {
        PlayerConnection(read: { self.playing }, send: { self.take($0, for: $1) })
    }

    private func take(_ command: PlayerCommand, for app: String) -> NowPlaying? {
        guard playing?.apps.contains(app) == true else { return playing }
        sent.append(command)
        if command == .playPause { playing?.song.isPlaying.toggle() } else { playing?.song.title += "+" }
        return playing
    }
}

@MainActor
struct NowPlayingModelTests {
    /// Always there, on every Mac.
    static let finder = DockItem(kind: .file, target: "/System/Library/CoreServices/Finder.app")
    static let finderID = "com.apple.finder"

    private func model(_ player: FakePlayer) throws -> NowPlayingModel {
        try #require(NowPlayingModel(item: Self.finder, connection: player.connection))
    }

    @Test func onlyAppsHaveASong() {
        let player = FakePlayer(nil).connection
        #expect(NowPlayingModel(item: DockItem(kind: .link, target: "https://music.youtube.com"), connection: player) == nil)
        #expect(NowPlayingModel(item: DockItem(kind: .clock), connection: player) == nil)
        #expect(NowPlayingModel(item: Self.finder, connection: player)?.app == Self.finderID)
    }

    @Test func controlsReachThePlayerAndShowWhatChanged() async throws {
        let player = FakePlayer(FakePlayer.answer("Song", from: Self.finderID))
        let model = try model(player)
        await model.refresh()
        #expect(model.song == Song(title: "Song", artist: "Artist", isPlaying: true))
        await model.perform(.playPause)
        #expect(model.song?.isPlaying == false)
        await model.perform(.next)
        #expect(model.song?.title == "Song+")
        await model.perform(.previous)
        #expect(player.sent == [.playPause, .next, .previous])
    }

    @Test func theSongOfAnotherAppIsNotShown() async throws {
        let player = FakePlayer(FakePlayer.answer("Song", from: "com.example.other"))
        let model = try model(player)
        await model.refresh()
        #expect(model.song == nil)
        player.playing = FakePlayer.answer("Song", from: Self.finderID)
        await model.refresh()
        #expect(model.song != nil)
        // The other app took over just before the click.
        player.playing = FakePlayer.answer("Other", from: "com.example.other")
        await model.perform(.next)
        #expect(player.sent.isEmpty)
        #expect(model.song == nil)
    }

    @Test func theSongNeedsNoWindowPreviews() async throws {
        let preview = PreviewModel(item: Self.finder, showsWindows: false,
                                   nowPlaying: try model(FakePlayer(FakePlayer.answer("Song", from: Self.finderID))))
        #expect(!preview.hasContents)
        await preview.refreshAll(processes: [], scale: 1)
        #expect(preview.hasContents)
        #expect(!PreviewModel(item: Self.finder, showsWindows: false).hasContents)
    }

    @Test func aLongTitleDoesNotMakeTheCardWider() async throws {
        for title in ["Song", String(repeating: "A very long title ", count: 20)] {
            let model = try model(FakePlayer(FakePlayer.answer(title, from: Self.finderID)))
            await model.refresh()
            let size = NSHostingView(rootView: NowPlayingCard(model: model)).fittingSize
            #expect(size == CGSize(width: NowPlayingCard.width, height: 36))
        }
    }

    @Test func thereIsNoCardWithoutASong() async throws {
        let model = try model(FakePlayer(nil))
        await model.refresh()
        #expect(NSHostingView(rootView: NowPlayingCard(model: model)).fittingSize.height == 0)
    }
}
