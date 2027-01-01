import SwiftUI
import Testing
@testable import Moor

/// The stock widget and the menu that adds widgets. These use made-up prices and never ask Finnhub.
@MainActor
struct StockTests {
    let settings: SettingsFolder

    init() throws { settings = try SettingsFolder() }

    private static func answer(_ status: Int, _ body: String) -> Finnhub.Load {
        { (Data(body.utf8), HTTPURLResponse(url: $0.url!, statusCode: status, httpVersion: nil, headerFields: nil)!) }
    }

    private static let apple = #"{"c":337.37,"d":-2.61,"dp":-0.77,"h":341,"l":336,"o":340,"pc":339.98,"t":1798750800}"#

    @Test func readsAPrice() async throws {
        let stock = try await Finnhub.stock("AAPL", key: "k", load: Self.answer(200, Self.apple))
        guard case .price(let price, let change?, let date) = stock else {
            Issue.record("Not a price: \(stock)")
            return
        }
        #expect(price == 337.37)
        #expect(abs(change + 0.0077) < 0.000001)
        #expect(date == Date(timeIntervalSince1970: 1_798_750_800))
    }

    @Test(arguments: [
        // What Finnhub says about a symbol that does not exist.
        (200, #"{"c":0,"d":null,"dp":null,"h":0,"l":0,"o":0,"pc":0,"t":0}"#, Stock.unknown),
        (403, #"{"error":"You don't have access to this resource."}"#, .unknown),
        (401, #"{"error":"Invalid API key."}"#, .needsKey),
    ])
    func saysWhyThereIsNoPrice(status: Int, body: String, expected: Stock) async throws {
        #expect(try await Finnhub.stock("X", key: "k", load: Self.answer(status, body)) == expected)
    }

    @Test(arguments: [(429, "{}"), (500, ""), (200, "<html>")])
    func throwsWhenThereIsNoAnswerForNow(status: Int, body: String) async {
        await #expect(throws: (any Error).self) {
            try await Finnhub.stock("X", key: "k", load: Self.answer(status, body))
        }
    }

    /// Addresses end up in logs, so the key must not be in one.
    @Test func sendsTheKeyOutsideTheAddress() async throws {
        _ = try await Finnhub.stock("BRK.B", key: "secret") { request in
            #expect(request.url?.absoluteString == "https://finnhub.io/api/v1/quote?symbol=BRK.B")
            #expect(request.value(forHTTPHeaderField: "X-Finnhub-Token") == "secret")
            return try await Self.answer(200, Self.apple)(request)
        }
    }

    @Test(arguments: [("aapl", "AAPL"), (" brk.b ", "BRK.B"), ("$AAPL", nil), ("A&token=B", nil), ("Apple Inc", nil),
                      (String(repeating: "A", count: 16), nil)] as [(String, String?)])
    func readsASymbol(text: String, expected: String?) {
        #expect(StockPrompt.symbol(from: text) == expected)
    }

    // MARK: Watching

    /// Counts what is asked.
    private final class Asked: @unchecked Sendable {
        var symbols: [String] = []
        var status = 200
        var key: String? = "k"
    }

    private func watcher(of store: DockStore, _ asked: Asked, every interval: Duration = .seconds(60)) -> StockWatcher {
        StockWatcher(store: store, interval: interval, readKey: { asked.key }) { request in
            await MainActor.run {
                asked.symbols.append(request.url?.query ?? "")
                return asked.status
            }.answer(request)
        }
    }

    private func wait(until isDone: () -> Bool) async throws {
        for _ in 0..<100 where !isDone() { try await Task.sleep(for: .milliseconds(20)) }
        #expect(isDone())
    }

    @Test func asksOnlyAboutStocksOnTheDock() async throws {
        let store = settings.store([app("A"), DockItem(kind: .clock)])
        let asked = Asked()
        let watcher = watcher(of: store, asked)
        try await Task.sleep(for: .milliseconds(100))
        #expect(asked.symbols.isEmpty)

        store.add([DockItem(kind: .stock, target: "AAPL"), DockItem(kind: .stock, target: "AAPL")])
        try await wait { store.stocks["AAPL"] != nil }
        // Another change to the dock is no reason to ask again.
        store.update { $0.iconSize = 64 }
        try await Task.sleep(for: .milliseconds(100))
        #expect(asked.symbols == ["symbol=AAPL"])
        withExtendedLifetime(watcher) {}
    }

    @Test func stopsWhenTheStockIsRemoved() async throws {
        let store = settings.store([DockItem(kind: .stock, target: "AAPL")])
        let asked = Asked()
        let watcher = watcher(of: store, asked, every: .milliseconds(20))
        try await wait { asked.symbols.count > 2 }
        store.remove(store.active.items[0])
        try await Task.sleep(for: .milliseconds(50))
        let count = asked.symbols.count
        try await Task.sleep(for: .milliseconds(200))
        #expect(asked.symbols.count == count)
        withExtendedLifetime(watcher) {}
    }

    @Test func keepsTheLastPriceWithoutAnAnswer() async throws {
        let store = settings.store([DockItem(kind: .stock, target: "AAPL")])
        let asked = Asked()
        let watcher = watcher(of: store, asked, every: .milliseconds(20))
        try await wait { store.stocks["AAPL"] != nil }
        let price = store.stocks["AAPL"]
        asked.status = 429
        let count = asked.symbols.count
        try await wait { asked.symbols.count > count + 2 }
        #expect(store.stocks["AAPL"] == price)
        withExtendedLifetime(watcher) {}
    }

    @Test func asksNothingWithoutAKeyUntilThereIsOne() async throws {
        let store = settings.store([DockItem(kind: .stock, target: "AAPL")])
        let asked = Asked()
        asked.key = nil
        let watcher = watcher(of: store, asked)
        try await wait { store.stocks["AAPL"] == .needsKey }
        #expect(asked.symbols.isEmpty)
        asked.key = "k"
        store.stockKeyChanged.send()
        try await wait { store.stocks["AAPL"] != .needsKey }
        withExtendedLifetime(watcher) {}
    }

    @Test func stopsAskingWithAKeyThatIsRefused() async throws {
        let store = settings.store([DockItem(kind: .stock, target: "AAPL")])
        let asked = Asked()
        asked.status = 401
        let watcher = watcher(of: store, asked, every: .milliseconds(20))
        try await wait { store.stocks["AAPL"] == .needsKey }
        try await Task.sleep(for: .milliseconds(200))
        #expect(asked.symbols.count == 1)
        withExtendedLifetime(watcher) {}
    }

    /// Uses the real keychain, under a name of its own.
    @Test(.enabled(if: ProcessInfo.processInfo.environment["GITHUB_ACTIONS"] != nil, "Leaves the keychain of a real Mac alone"))
    func keepsTheKeyInTheKeychain() {
        let key = StockKey(service: "MoorTests-\(UUID().uuidString)")
        defer { key.delete() }
        #expect(!key.exists && key.read() == nil)
        #expect(key.save("first") && key.save("second"))
        #expect(key.exists)
        #expect(key.read() == "second")
    }

    // MARK: On the dock

    @Test func theMenuAddsWidgets() throws {
        let store = settings.store([])
        let menu = NSMenu { $0.addWidgets(to: store) }
        #expect(titles(menu) == "Add Widget [Clock, Battery, Stock…]")
        let widgets = try #require(menu.item(withTitle: "Add Widget")?.submenu)
        try pick("Battery", in: widgets)
        try pick("Clock", in: widgets)
        #expect(layout(store) == "battery clock")
    }

    @Test func aStockIsSavedAndHasItsChoices() {
        let item = DockItem(kind: .stock, target: "AAPL")
        let store = settings.store([item])
        #expect(settings.store().active.items == [item])
        #expect(!item.canGoInFolder)
        #expect(titles(NSMenu { ItemMenu.fill($0, for: item, in: store) }) == """
            Move Left, Move Right, -, Change Stock Key…, -, \
            Add Divider to the Left, Add Divider to the Right, -, Remove from Dock
            """)
    }

    /// The dock works out where its tiles are from their sizes, so a long price must not widen it.
    @Test(arguments: [nil, .unknown, .needsKey, .price(5, change: nil, at: .now),
                      .price(1_234_567.89, change: -0.1234, at: .now)] as [Stock?])
    func alwaysTakesTheSameRoom(stock: Stock?) {
        let tile = StockTile(size: 48, symbol: "LONG.SYMBOL", stock: stock)
        #expect(NSHostingView(rootView: tile).fittingSize == CGSize(width: 48, height: 48))
    }

    @Test func theTooltipSaysWhatIsWrong() {
        func details(_ stock: Stock?) -> String { StockTile(size: 48, symbol: "AAPL", stock: stock).details }
        #expect(details(.needsKey).contains("Change Stock Key"))
        #expect(details(.unknown).contains("no free price"))
        #expect(details(.price(337.37, change: -0.0077, at: .now)).contains("from Finnhub"))
    }
}

private extension Int {
    /// An answer with this status and, when it is fine, a price.
    func answer(_ request: URLRequest) -> (Data, URLResponse) {
        (Data(#"{"c":337.37,"dp":-0.77,"t":1798750800}"#.utf8),
         HTTPURLResponse(url: request.url!, statusCode: self, httpVersion: nil, headerFields: nil)!)
    }
}
