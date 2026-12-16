import Foundation
import Testing

@testable import KanbanCodeCore

@Suite("kanban move")
struct CardMoveTests {

    private func refusal(
        by requester: String = "control",
        controls: Bool = true,
        _ target: Link = Link(id: "worker"),
        to column: KanbanCodeColumn = .done,
        placement: CardPlacementMode = .free
    ) -> String? {
        CardMovePolicy.refusal(
            requesterId: requester, requesterControls: controls,
            target: target, column: column, placement: placement)
    }

    @Test("a request written by the CLI decodes")
    func decodesCliRequest() throws {
        let json = """
        {"id":"a","operation":"moveCard","createdAt":"x","parentCardId":"c","cardId":"d","column":"requires_attention"}
        """
        let request = try JSONDecoder().decode(SubagentCommandRequest.self, from: Data(json.utf8))
        #expect(request.operation == .moveCard)
        #expect(request.cardId == "d")
        #expect(request.column.flatMap(KanbanCodeColumn.init(rawValue:)) == .waiting)
    }

    @Test("only a control card moves another card; any card moves itself")
    func permission() {
        #expect(refusal() == nil)
        #expect(refusal(controls: false) != nil)
        #expect(refusal(by: "worker", controls: false) == nil)
    }

    @Test("Strict placement refuses a move it would undo")
    func strictPlacement() {
        #expect(refusal(placement: .strict) != nil)
        #expect(refusal(to: .waiting, placement: .strict) != nil)
        #expect(refusal(to: .backlog, placement: .strict) == nil)
        let merged = Link(id: "worker", prLinks: [PRLink(number: 1, status: .merged)])
        #expect(refusal(merged, placement: .strict) == nil)
    }

    @Test("a card moved to Done stays there while its session is still live")
    func moveHolds() {
        var state = AppState()
        state.cardPlacement = .free
        let link = Link(id: "worker", column: .waiting, sessionLink: SessionLink(sessionId: "s1"))
        _ = Reducer.reduce(state: &state, action: .createManualTask(link))
        _ = Reducer.reduce(state: &state, action: .moveCard(cardId: "worker", to: .done))
        var moved = state.links["worker"]!
        UpdateCardColumn.update(
            link: &moved, activityState: .idleWaiting, hasWorktree: true,
            hasLiveSession: true, placement: .free)
        #expect(moved.column == .done)
    }
}
