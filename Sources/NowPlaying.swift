import AppKit
import SwiftUI

/// The apps whose song Moor can show. macOS only tells its own apps what is playing in general, so Moor asks these two
/// themselves, the way a script would.
enum MusicPlayer: String, CaseIterable {
    case music = "com.apple.Music"
    case spotify = "com.spotify.client"

    init?(_ item: DockItem) {
        guard item.isApp, let path = item.target, let id = Bundle(path: path)?.bundleIdentifier else { return nil }
        self.init(rawValue: id)
    }

    var name: String { self == .music ? "Music" : "Spotify" }
}

struct Song: Equatable {
    var title: String
    var artist: String
    var isPlaying: Bool
    /// Spotify gives an address for the cover. Music hands over the picture itself.
    var cover: URL?

    /// Whether it is the same song, playing or not.
    func isSame(as other: Song) -> Bool { title == other.title && artist == other.artist && cover == other.cover }
}

enum PlayerReading: Equatable {
    case song(Song)
    /// Stopped, or there is nothing to play.
    case nothing
    /// macOS has not allowed Moor to control the app, or not yet.
    case needsPermission
    /// Too busy to answer, or it has just quit.
    case noAnswer
}

enum PlayerCommand: CaseIterable {
    case previous, playPause, next
}

// MARK: Talking to the player

/// The events that a script would send to the players. Their codes are in each app's scripting dictionary.
/// Moor sends them itself because a script would have to be compiled first, and would keep the dock waiting.
enum PlayerEvents {
    enum Failure: Error { case needsPermission, noAnswer, other }

    /// Reads one property of the player, or of its current song.
    typealias Get = (_ property: String, _ ofSong: Bool) throws -> NSAppleEventDescriptor?

    /// - Parameter heard: what Music last announced by itself, for when it does not answer about its song.
    static func read(_ player: MusicPlayer, heard: Song?, get: Get) -> PlayerReading {
        do {
            let state = try get("pPlS", false)?.enumCodeValue
            // Playing, paused, or winding in either direction.
            guard let state, [code("kPSP"), code("kPSp"), code("kPSF"), code("kPSR")].contains(state) else {
                return .nothing
            }
            let isPlaying = state != code("kPSp")
            do {
                let title = try get("pnam", true)?.stringValue ?? ""
                if !title.isEmpty {
                    let cover = player == .spotify ? try get("aUrl", true)?.stringValue : nil
                    return .song(Song(title: title, artist: try get("pArt", true)?.stringValue ?? "",
                                      isPlaying: isPlaying, cover: cover.flatMap(webAddress)))
                }
            } catch Failure.other {}
            // Since macOS 26, Music has no answer for many songs that are streamed and not in the library.
            guard player == .music else { return .nothing }
            return .song(Song(title: heard?.title ?? "", artist: heard?.artist ?? "", isPlaying: isPlaying))
        } catch Failure.needsPermission {
            return .needsPermission
        } catch Failure.noAnswer {
            return .noAnswer
        } catch {
            return .nothing
        }
    }

    /// Covers are only loaded over a secure connection.
    static func webAddress(_ text: String) -> URL? {
        guard let url = URL(string: text), url.scheme == "https", url.host != nil else { return nil }
        return url
    }

    static func event(for command: PlayerCommand, in player: MusicPlayer) -> (suite: String, name: String) {
        switch (player, command) {
        // Starts the song again unless it has only just begun, like the button in Music.
        case (.music, .previous): return ("hook", "Back")
        case (.music, .playPause): return ("hook", "PlPs")
        case (.music, .next): return ("hook", "Next")
        case (.spotify, .previous): return ("spfy", "Prev")
        case (.spotify, .playPause): return ("spfy", "PlPs")
        case (.spotify, .next): return ("spfy", "Next")
        }
    }

    /// Stops at once when macOS would have to ask first, unless `asks` is set. Then it waits for the answer.
    @discardableResult
    static func send(_ suite: String, _ name: String, _ object: NSAppleEventDescriptor? = nil, to process: pid_t,
                     asks: Bool = false) throws -> NSAppleEventDescriptor? {
        let event = NSAppleEventDescriptor(eventClass: code(suite), eventID: code(name),
                                           targetDescriptor: NSAppleEventDescriptor(processIdentifier: process),
                                           returnID: AEReturnID(kAutoGenerateReturnID),
                                           transactionID: AETransactionID(kAnyTransactionID))
        if let object { event.setParam(object, forKeyword: keyDirectObject) }
        var options: NSAppleEventDescriptor.SendOptions = [.waitForReply, .neverInteract]
        if !asks { options.insert(.init(rawValue: UInt(kAEDoNotPromptForUserConsent))) }
        let reply: NSAppleEventDescriptor
        do {
            // macOS gives up on its own question after two minutes.
            reply = try event.sendEvent(options: options, timeout: asks ? 150 : 1)
        } catch {
            throw failure((error as NSError).code)
        }
        if let error = reply.paramDescriptor(forKeyword: keyErrorNumber)?.int32Value, error != 0 {
            throw failure(Int(error))
        }
        return reply.paramDescriptor(forKeyword: keyDirectObject)
    }

    static func failure(_ code: Int) -> Failure {
        switch code {
        case Int(errAEEventNotPermitted), Int(errAEEventWouldRequireUserConsent): return .needsPermission
        case Int(errAETimeout), Int(procNotFound), Int(connectionInvalid): return .noAnswer
        default: return .other
        }
    }

    static func get(from process: pid_t, asks: Bool = false) -> Get {
        { property, ofSong in
            try send("core", "getd", object(property, of: ofSong ? object("pTrk") : nil), to: process, asks: asks)
        }
    }

    /// The picture Music has for its song.
    static func musicCover(from process: pid_t) -> Data? {
        let first = specifier(want: "cArt", form: "indx", NSAppleEventDescriptor(int32: 1), of: object("pTrk"))
        return (try? send("core", "getd", object("pRaw", of: first), to: process))?.data
    }

    /// Stands for a property, such as "name of current track".
    private static func object(_ property: String, of owner: NSAppleEventDescriptor? = nil) -> NSAppleEventDescriptor {
        specifier(want: "prop", form: "prop", NSAppleEventDescriptor(typeCode: code(property)), of: owner)
    }

    private static func specifier(want: String, form: String, _ which: NSAppleEventDescriptor,
                                  of owner: NSAppleEventDescriptor?) -> NSAppleEventDescriptor {
        let record = NSAppleEventDescriptor.record()
        record.setDescriptor(NSAppleEventDescriptor(typeCode: code(want)), forKeyword: code("want"))
        record.setDescriptor(NSAppleEventDescriptor(enumCode: code(form)), forKeyword: code("form"))
        record.setDescriptor(which, forKeyword: code("seld"))
        record.setDescriptor(owner ?? .null(), forKeyword: code("from"))
        return record.coerce(toDescriptorType: code("obj ")) ?? record
    }

    static func code(_ text: String) -> UInt32 { text.utf8.reduce(0) { $0 << 8 | UInt32($1) } }
}

/// Music tells every app when its song changes, without any permission. Kept because it may not answer when asked.
@MainActor
final class MusicAnnouncements {
    static let shared = MusicAnnouncements()
    private(set) var song: Song?
    private var observer: NSObjectProtocol?

    private init() {
        observer = DistributedNotificationCenter.default().addObserver(
            forName: Notification.Name("com.apple.Music.playerInfo"), object: nil, queue: .main
        ) { [weak self] note in
            let song = Self.song(in: note.userInfo)
            MainActor.assumeIsolated { self?.song = song }
        }
    }

    nonisolated static func song(in info: [AnyHashable: Any]?) -> Song? {
        guard let title = info?["Name"] as? String, !title.isEmpty else { return nil }
        return Song(title: title, artist: info?["Artist"] as? String ?? "",
                    isPlaying: info?["Player State"] as? String == "Playing")
    }
}

/// How to reach one open player. Tests use one that plays nothing.
struct PlayerConnection {
    var read: () async -> PlayerReading
    var send: (PlayerCommand) async -> Void
    var cover: (Song) async -> NSImage?

    @MainActor
    static func live(_ player: MusicPlayer, process: pid_t) -> PlayerConnection {
        PlayerConnection(read: {
            let heard = await MusicAnnouncements.shared.song
            return await inBackground { PlayerEvents.read(player, heard: heard, get: PlayerEvents.get(from: process)) }
        }, send: { command in
            let event = PlayerEvents.event(for: command, in: player)
            await inBackground { _ = try? PlayerEvents.send(event.suite, event.name, to: process) }
        }, cover: { song in
            if player == .music { return await inBackground { PlayerEvents.musicCover(from: process) }.flatMap { NSImage(data: $0) } }
            guard let url = song.cover else { return nil }
            var request = URLRequest(url: url, timeoutInterval: 10)
            request.httpShouldHandleCookies = false
            guard let (data, response) = try? await URLSession.shared.data(for: request),
                  (response as? HTTPURLResponse)?.statusCode == 200 else { return nil }
            return NSImage(data: data)
        })
    }

    /// Lets macOS ask whether Moor may control the player. If it was turned down before, macOS does not ask again and
    /// answers at once, so this opens the place where it can be allowed.
    @MainActor
    static func requestPermission(process: pid_t) async {
        let start = Date()
        let isRefused = await inBackground { () -> Bool in
            do {
                _ = try PlayerEvents.get(from: process, asks: true)("pPlS", false)
                return false
            } catch {
                return error as? PlayerEvents.Failure == .needsPermission
            }
        }
        if isRefused && Date().timeIntervalSince(start) < 0.5 { PreviewAccess.openSettings("Privacy_Automation") }
    }

    /// An event waits for its answer, which must not hold up the dock.
    private static func inBackground<Value>(_ work: @escaping () -> Value) async -> Value {
        await withCheckedContinuation { done in
            DispatchQueue.global(qos: .userInitiated).async { done.resume(returning: work()) }
        }
    }
}

// MARK: Showing it

/// The song of the player being previewed. Kept in memory only, and only while shown.
@MainActor
final class NowPlayingModel: ObservableObject {
    let player: MusicPlayer
    private let connection: PlayerConnection
    @Published private(set) var song: Song?
    @Published private(set) var needsPermission = false
    @Published private(set) var cover: NSImage?

    init(player: MusicPlayer, connection: PlayerConnection) {
        self.player = player
        self.connection = connection
    }

    var hasCard: Bool { song != nil || needsPermission }

    func refresh() async {
        let reading = await connection.read()
        guard !Task.isCancelled else { return }
        switch reading {
        case .song(let next): show(next)
        case .nothing: show(nil)
        case .needsPermission:
            show(nil)
            needsPermission = true
        // Keep what is shown, because the next answer may come in time.
        case .noAnswer: break
        }
    }

    private func show(_ next: Song?) {
        if needsPermission { needsPermission = false }
        guard next != song else { return }
        let isSame = next.flatMap { song?.isSame(as: $0) } ?? false
        song = next
        guard !isSame else { return }
        cover = nil
        guard let next else { return }
        Task { [weak self, connection] in
            let picture = await connection.cover(next)
            guard let self, self.song?.isSame(as: next) == true else { return }
            self.cover = picture
        }
    }

    func perform(_ command: PlayerCommand) async {
        if command == .playPause { song?.isPlaying.toggle() }
        await connection.send(command)
        // The player needs a moment before it says what is new.
        try? await Task.sleep(for: .milliseconds(300))
        await refresh()
    }
}

/// The song and its play controls, or what is needed before Moor can show them. Empty while there is no song.
struct NowPlayingCard: View {
    @ObservedObject var model: NowPlayingModel
    var onAllow: () -> Void = {}
    var onTurnOff: () -> Void = {}
    static let width: CGFloat = 270

    var body: some View {
        Group {
            if let song = model.song {
                card(song).frame(width: Self.width, alignment: .leading)
            } else if model.needsPermission {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Allow Moor to control \(model.player.name) to see the song and play controls here.")
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    HStack {
                        Button("Allow…", action: onAllow)
                        Button("Turn Off", action: onTurnOff)
                    }
                    .controlSize(.small)
                }
                .font(.callout)
                .frame(width: Self.width, alignment: .leading)
            }
        }
    }

    private func card(_ song: Song) -> some View {
        HStack(spacing: 10) {
            Group {
                if let cover = model.cover {
                    Image(nsImage: cover).resizable().aspectRatio(contentMode: .fill)
                } else {
                    Image(systemName: "music.note")
                        .font(.title2)
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .background(Color.primary.opacity(0.1))
                }
            }
            .frame(width: 48, height: 48)
            .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
            .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(song.title.isEmpty ? model.player.name : song.title).font(.callout.weight(.semibold))
                if !song.artist.isEmpty { Text(song.artist).font(.caption).foregroundStyle(.secondary) }
            }
            .lineLimit(1)
            .help([song.title, song.artist].filter { !$0.isEmpty }.joined(separator: "\n"))
            Spacer(minLength: 0)
            HStack(spacing: 2) {
                button("backward.fill", "Previous", .previous)
                button(song.isPlaying ? "pause.fill" : "play.fill", song.isPlaying ? "Pause" : "Play", .playPause)
                button("forward.fill", "Next", .next)
            }
        }
    }

    private func button(_ symbol: String, _ label: String, _ command: PlayerCommand) -> some View {
        PlayerButton(symbol: symbol, label: label) { Task { await model.perform(command) } }
    }
}

private struct PlayerButton: View {
    let symbol: String
    let label: String
    let action: () -> Void
    @ViewState private var isHovering = false

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 13))
                .frame(width: 28, height: 28)
                .background(Color.primary.opacity(isHovering ? 0.14 : 0), in: Circle())
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .onHover { isHovering = $0 }
        .help(label)
        .accessibilityLabel(label)
    }
}
