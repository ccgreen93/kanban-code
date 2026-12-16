import AppKit
import Testing

@testable import KanbanCode

@Suite("Terminal output batching")
@MainActor
struct TerminalBatchingTests {
    /// tmux redraws only what changed: a row drawn once at the start of a big
    /// burst is never sent again, so skipping those bytes leaves it stale.
    @Test("a burst larger than one screen is drawn in full")
    func nothingIsSkipped() async throws {
        let view = BatchedTerminalView(frame: NSRect(x: 0, y: 0, width: 800, height: 400))
        let burst = "\u{1b}[1;1Hfirst" + String(repeating: "\u{1b}[3;1Hredrawn\n", count: 8_000) + "\u{1b}[5;1Hlast"
        view.dataReceived(slice: ArraySlice(burst.utf8))

        func row(_ index: Int) -> String {
            view.getTerminal().getLine(row: index)?.translateToString(trimRight: true) ?? ""
        }
        for _ in 0..<200 where row(4) != "last" {
            try await Task.sleep(for: .milliseconds(10))
        }

        #expect(row(4) == "last")
        #expect(row(0) == "first")
    }
}
