import AppKit
import SwiftUI

struct Song: Equatable {
    var title: String
    var artist: String
    var isPlaying: Bool
}

/// The buttons, by the numbers macOS has for them.
enum PlayerCommand: Int, CaseIterable {
    case playPause = 2, next = 4, previous = 5
}

/// What Control Center shows under Now Playing: the song of the app that played last, which can also be a web page.
struct NowPlaying: Equatable {
    var song: Song
    /// The identifiers of the app. A browser can play through a helper, and then its own is here too.
    var apps: Set<String>

    /// Nil when nothing has played, or for something without a title.
    init?(_ answer: Data) {
        struct Answer: Decodable {
            var title, artist, app, parent: String?
            var isPlaying: Bool?
        }
        guard let answer = try? JSONDecoder().decode(Answer.self, from: answer),
              let title = answer.title, !title.isEmpty else { return nil }
        song = Song(title: title, artist: answer.artist ?? "", isPlaying: answer.isPlaying ?? false)
        apps = Set([answer.app, answer.parent].compactMap { $0 })
    }
}

/// Reads and controls what is playing, without any permission. Since macOS 15.4 only programs that come with macOS may
/// ask for this, so a script in Apple's own osascript asks. It is not a public interface. If a later macOS closes it,
/// there is no song to show and nothing else changes.
enum PlayerScript {
    /// Takes the identifier of an app and the number of a command to send first, if that app is still the one playing.
    static let source = """
    function run(input) {
        $.NSBundle.bundleWithPath('/System/Library/PrivateFrameworks/MediaRemote.framework').load;
        const request = $.NSClassFromString('MRNowPlayingRequest');
        const text = value => { const found = ObjC.unwrap(value); return typeof found === 'string' ? found : null; };
        const client = request.localNowPlayingPlayerPath.client;
        const app = text(client.bundleIdentifier), parent = text(client.parentApplicationBundleIdentifier);
        if (input.length === 2) {
            if (input[0] !== app && input[0] !== parent) return '{}';
            ObjC.bindFunction('MRMediaRemoteSendCommand', ['bool', ['int', 'id']]);
            $.MRMediaRemoteSendCommand(Number(input[1]), $());
            // The command goes out after the call, and the player needs a moment too.
            $.NSRunLoop.currentRunLoop.runUntilDate($.NSDate.dateWithTimeIntervalSinceNow(0.3));
        }
        const info = request.localNowPlayingItem.nowPlayingInfo;
        if (!info || !info.valueForKey) return '{}';
        const get = name => text(info.valueForKey('kMRMediaRemoteNowPlayingInfo' + name));
        return JSON.stringify({ title: get('Title'), artist: get('Artist'), app: app, parent: parent,
                                isPlaying: Boolean(request.localIsPlaying) });
    }
    """

    static func run(_ arguments: [String] = []) async -> NowPlaying? {
        await withCheckedContinuation { done in
            DispatchQueue(label: "Now playing", qos: .userInitiated).async {
                done.resume(returning: answer(to: arguments).flatMap(NowPlaying.init))
            }
        }
    }

    /// Waits no longer than two seconds, so a script that hangs does not keep a preview from opening for good.
    static func answer(to arguments: [String], source: String = source, limit: TimeInterval = 2) -> Data? {
        let script = Process()
        script.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
        script.arguments = ["-l", "JavaScript", "-e", source] + arguments
        let output = Pipe()
        script.standardOutput = output
        script.standardError = FileHandle.nullDevice
        script.standardInput = FileHandle.nullDevice
        do { try script.run() } catch { return nil }
        let stop = DispatchWorkItem { script.terminate() }
        // A queue of its own, because the shared ones can be full of others that wait.
        DispatchQueue(label: "Now playing limit").asyncAfter(deadline: .now() + limit, execute: stop)
        let answer = output.fileHandleForReading.readDataToEndOfFile()
        script.waitUntilExit()
        stop.cancel()
        return script.terminationStatus == 0 ? answer : nil
    }
}

/// How to reach the player. Tests use one that plays nothing.
struct PlayerConnection {
    var read: () async -> NowPlaying?
    /// Sends a command to an app, and gives what is playing after it.
    var send: (PlayerCommand, String) async -> NowPlaying?

    static let live = PlayerConnection(read: { await PlayerScript.run() },
                                       send: { await PlayerScript.run([$1, String($0.rawValue)]) })
}

// MARK: Showing it

/// The song of the app being previewed. Kept in memory only, and only while shown.
@MainActor
final class NowPlayingModel: ObservableObject {
    let app: String
    private let connection: PlayerConnection
    @Published private(set) var song: Song?
    private var commandCount = 0

    /// Nil for an item that is no app, because only apps play.
    init?(item: DockItem, connection: PlayerConnection) {
        guard item.isApp, let path = item.target, let app = Bundle(path: path)?.bundleIdentifier else { return nil }
        self.app = app
        self.connection = connection
    }

    func refresh() async {
        let count = commandCount
        let playing = await connection.read()
        // An answer from before a command would show the old song again for a moment.
        if count == commandCount { show(playing) }
    }

    func perform(_ command: PlayerCommand) async {
        commandCount += 1
        let count = commandCount
        let playing = await connection.send(command, app)
        if count == commandCount { show(playing) }
    }

    /// Another app that starts to play takes over, and then this one has no song to show.
    private func show(_ playing: NowPlaying?) {
        guard !Task.isCancelled else { return }
        let next = playing.flatMap { $0.apps.contains(app) ? $0.song : nil }
        if next != song { song = next }
    }
}

/// The song and its play controls. Empty while there is no song.
struct NowPlayingCard: View {
    @ObservedObject var model: NowPlayingModel
    static let width: CGFloat = 270

    var body: some View {
        if let song = model.song {
            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(song.title).font(.callout.weight(.semibold))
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
            .padding(.leading, 6)
            .frame(width: Self.width, height: 36)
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
