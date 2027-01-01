import Combine
import Security
import SwiftUI

/// What is known about one stock.
enum Stock: Equatable {
    /// The change is since the last close, where 0.01 is 1%.
    case price(Double, change: Double?, at: Date)
    /// There is no such symbol, or the free plan leaves it out.
    case unknown
    /// There is no key yet, or Finnhub refuses it.
    case needsKey
}

/// Gets prices from Finnhub. Its terms do not let Moor share one key, so everyone uses their own.
enum Finnhub {
    typealias Load = (URLRequest) async throws -> (Data, URLResponse)

    static let signUp = URL(string: "https://finnhub.io/register")!
    /// Keeps nothing on disk.
    private static let session = URLSession(configuration: .ephemeral)

    private struct Quote: Decodable {
        let c: Double?
        let dp: Double?
        let t: Double?
    }

    static func load(_ request: URLRequest) async throws -> (Data, URLResponse) { try await session.data(for: request) }

    /// Throws when there is no answer for now, such as without internet or after too many requests.
    static func stock(_ symbol: String, key: String, load: Load = load) async throws -> Stock {
        var address = URLComponents(string: "https://finnhub.io/api/v1/quote")!
        address.queryItems = [URLQueryItem(name: "symbol", value: symbol)]
        var request = URLRequest(url: address.url!)
        request.setValue(key, forHTTPHeaderField: "X-Finnhub-Token")
        let (data, response) = try await load(request)
        switch (response as? HTTPURLResponse)?.statusCode {
        case 200: break
        case 401: return .needsKey
        case 403: return .unknown
        default: throw URLError(.badServerResponse)
        }
        let quote = try JSONDecoder().decode(Quote.self, from: data)
        // A symbol it does not know gets a price of zero.
        guard let price = quote.c, price > 0 else { return .unknown }
        return .price(price, change: quote.dp.map { $0 / 100 }, at: Date(timeIntervalSince1970: quote.t ?? 0))
    }
}

/// Keeps the Finnhub key in the login keychain.
struct StockKey {
    var service = "io.github.jimmy1977.moor.finnhub"

    private var query: [CFString: Any] { [kSecClass: kSecClassGenericPassword, kSecAttrService: service] }

    /// Does not read the key itself, which macOS could ask about.
    var exists: Bool { SecItemCopyMatching(query as CFDictionary, nil) == errSecSuccess }

    /// Can wait for the user to answer macOS, so keep it off the main thread.
    func read() -> String? {
        var found: CFTypeRef?
        let query = query.merging([kSecReturnData: true]) { $1 }
        guard SecItemCopyMatching(query as CFDictionary, &found) == errSecSuccess, let data = found as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }

    func save(_ key: String) -> Bool {
        delete()
        let item = query.merging([kSecValueData: Data(key.utf8), kSecAttrLabel: "Moor stock prices"]) { $1 }
        return SecItemAdd(item as CFDictionary, nil) == errSecSuccess
    }

    func delete() { SecItemDelete(query as CFDictionary) }
}

/// Keeps the prices on the dock up to date. Without a stock on it, nothing is asked or sent.
@MainActor
final class StockWatcher {
    private let store: DockStore
    private let interval: Duration
    private let readKey: () async -> String?
    private let load: Finnhub.Load
    private var subscription: AnyCancellable?
    private var task: Task<Void, Never>?

    /// Tests pass a key and answers of their own, so they never use the real ones.
    init(store: DockStore, interval: Duration = .seconds(120),
         readKey: @escaping () async -> String? = { await Task.detached { StockKey().read() }.value },
         load: @escaping Finnhub.Load = Finnhub.load) {
        self.store = store
        self.interval = interval
        self.readKey = readKey
        self.load = load
        subscription = store.$config.map { Set($0.setups[$0.activeIndex].items.compactMap(\.stockSymbol)) }
            .removeDuplicates()
            .combineLatest(store.stockKeyChanged.prepend(()))
            .sink { [weak self] symbols, _ in self?.watch(symbols.sorted()) }
    }

    deinit { task?.cancel() }

    private func watch(_ symbols: [String]) {
        task?.cancel()
        guard !symbols.isEmpty else { return }
        task = Task { [store, interval, readKey, load] in
            let key = await readKey()
            while !Task.isCancelled {
                for symbol in symbols {
                    // Without an answer, the last price stays. Its tooltip says when it is from.
                    let stock = if let key { try? await Finnhub.stock(symbol, key: key, load: load) } else { Stock.needsKey }
                    guard !Task.isCancelled else { return }
                    if let stock { store.setStock(stock, for: symbol) }
                }
                // Asking again is no use until there is another key, which starts this over.
                if symbols.contains(where: { store.stocks[$0] == .needsKey }) { return }
                try? await Task.sleep(for: interval)
            }
        }
    }
}

/// The questions Moor asks about stocks.
@MainActor
enum StockPrompt {
    static func add(to store: DockStore) {
        guard StockKey().exists || changeKey(in: store) else { return }
        guard let text = AppControl.ask("Which stock?", note: "Type its ticker symbol, such as AAPL for Apple. Only US stocks have prices.",
                                        button: "Add") else { return }
        guard let symbol = symbol(from: text) else { return NSSound.beep() }
        store.add([DockItem(kind: .stock, target: symbol)])
    }

    @discardableResult
    static func changeKey(in store: DockStore) -> Bool {
        guard let key = AppControl.ask(
            "Paste your Finnhub key",
            note: "Moor gets stock prices from Finnhub, where everyone needs a key of their own. It is free for personal use. "
                + "Moor keeps the key in your keychain and sends it only to Finnhub.",
            button: "Save", link: ("Get a Free Key…", Finnhub.signUp)) else { return false }
        guard StockKey().save(key) else {
            NSSound.beep()
            return false
        }
        store.stockKeyChanged.send()
        return true
    }

    /// Nil for text that cannot be a symbol.
    static func symbol(from text: String) -> String? {
        let symbol = text.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        return symbol.range(of: "^[A-Z0-9.:-]{1,15}$", options: .regularExpression) == nil ? nil : symbol
    }
}

struct StockTile: View {
    let size: CGFloat
    let symbol: String
    /// Nil until the first answer.
    let stock: Stock?
    /// Off on a chosen background, where red or green could be lost. The sign still tells them apart.
    var isColored = true

    var body: some View {
        VStack(spacing: 0) {
            Text(symbol)
                .font(.system(size: size * 0.22, weight: .semibold, design: .rounded))
            Text(value)
                .font(.system(size: size * 0.26, weight: .semibold, design: .rounded))
                .monospacedDigit()
            if case .price(_, let change?, _) = stock {
                Text(Self.text(change))
                    .font(.system(size: size * 0.2, weight: .medium))
                    .monospacedDigit()
                    .foregroundStyle(!isColored ? Color.primary : change < 0 ? .red : .green)
            }
        }
        .lineLimit(1)
        .minimumScaleFactor(0.5)
        .edged()
        .frame(width: size, height: size)
        .contentShape(Rectangle())
        .help(details)
        .accessibilityElement()
        .accessibilityLabel(details)
    }

    private var value: String {
        switch stock {
        case .price(let price, _, _): return Self.text(price: price, decimals: price < 1000)
        case .unknown: return "?"
        case .needsKey: return "Key?"
        case nil: return "–"
        }
    }

    var details: String {
        switch stock {
        case .price(let price, let change, let date):
            let change = change.map { " (\(Self.text($0)))" } ?? ""
            return "\(symbol): \(Self.text(price: price))\(change), \(date.formatted(date: .abbreviated, time: .shortened)), from Finnhub"
        case .unknown: return "\(symbol): Finnhub has no free price for this symbol"
        case .needsKey: return "\(symbol): right-click and choose Change Stock Key to see prices"
        case nil: return "\(symbol): no price yet"
        }
    }

    private static func text(price: Double, decimals: Bool = true) -> String {
        price.formatted(.number.precision(.fractionLength(decimals ? 2 : 0)))
    }

    private static func text(_ change: Double) -> String {
        change.formatted(.percent.precision(.fractionLength(1)).sign(strategy: .always(includingZero: false)))
    }
}
