import Foundation
import KanbanCodeRemoteKit
import Testing

@testable import KanbanCodeCore

/// One master over a temporary home, with two ssh machines (cloud-ws and
/// devbox) and a paired peer master (peer-box). Nothing is launched: every
/// test here is about a launch the policy refuses before anything starts.
@MainActor
private final class PolicyBench {
    let home: String
    let store: BoardStore
    let engine: MasterEngine
    let settings: SettingsStore
    let boxd: FakeBoxdPort
    let supervisor: BoxdMachineSupervisor
    let peer = MachineIdentity(id: "m-peer", name: "peer-box")

    init(projects: [Project], boardProjects: [Project]? = nil) throws {
        let dir = NSTemporaryDirectory() + "machine-policy-\(UUID().uuidString)"
        try FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
        let tmux = RoutingTmuxAdapter(rush: RushCliAdapter(executable: "/nonexistent/rush"))
        let coordination = CoordinationStore(basePath: dir)
        let settingsStore = SettingsStore(basePath: dir)
        let boardStore = BoardStore(
            effectHandler: EffectHandler(coordinationStore: coordination, settingsStore: settingsStore),
            discovery: ClaudeCodeSessionDiscovery(),
            coordinationStore: coordination,
            settingsStore: settingsStore
        )
        let fake = FakeBoxdPort()
        let boxdSupervisor = BoxdMachineSupervisor(
            boxd: fake, registry: RemoteSessionRegistry(), settingsProvider: { BoxdSettings() },
            cliBundlePath: nil, appVersion: "test", localHome: dir, localKanbanHome: dir + "/.kanban-code")
        var platform = MasterPlatform()
        platform.kanbanHome = dir
        // A named machine runs there, "mac" and nothing run here.
        platform.remoteMachineChoice = { machine, _ in
            guard let machine, machine != "mac" else { return (false, nil) }
            return (true, .existing(machine))
        }
        home = dir
        settings = settingsStore
        store = boardStore
        boxd = fake
        supervisor = boxdSupervisor
        engine = MasterEngine(
            store: boardStore, settingsStore: settingsStore, launcher: LaunchSession(tmux: tmux), tmux: tmux,
            boxdSupervisor: boxdSupervisor, registry: CodingAssistantRegistry(), platform: platform)
        let boxdSettings = BoxdSettings(sshMachines: [
            SshMachine(name: "cloud-ws", target: "me@cloud"),
            SshMachine(name: "devbox", target: "me@dev"),
        ])
        boardStore.dispatch(.localMachineLoaded(MachineIdentity(name: "here")))
        boardStore.dispatch(.peerStatusChanged(PeerStatus(peerId: "p1", machine: peer, online: true)))
        boardStore.dispatch(.settingsLoaded(
            projects: boardProjects ?? projects, excludedPaths: [], remote: nil, remoteMode: .ssh, boxd: boxdSettings))
    }

    deinit { try? FileManager.default.removeItem(atPath: home) }

    /// A card of the project, on the board.
    @discardableResult
    func card(
        _ id: String = "card_a", project: String = "/work/app", column: KanbanCodeColumn = .backlog,
        session: Bool = false, machine: String? = nil
    ) -> Link {
        let link = Link(
            id: id, name: "Card", projectPath: project, column: column, source: .manual, promptBody: "do it",
            sessionLink: session ? SessionLink(sessionId: "sid-\(id)") : nil,
            isRemote: machine != nil,
            remote: machine.map { RemoteLink(machineName: $0) })
        store.dispatch(.createManualTask(link))
        return link
    }

    func failure(_ id: String = "card_a") -> String? { store.state.startFailure(id) }
}

private let workOnly = Project(path: "/work/app", allowedMachines: ["cloud-ws"])
private let macOnly = Project(path: "/work/app", allowedMachines: ["mac"])

@Suite("Machine policy enforcement")
@MainActor
struct MachinePolicyEnforcementTests {

    // MARK: - The helper the engine asks

    @Test("machines are found by any name the callers use for them")
    func aliasesResolveToTheListedName() throws {
        let bench = try PolicyBench(projects: [macOnly])
        #expect(bench.engine.policyMachine("MAC") == "mac")
        #expect(bench.engine.policyMachine("local") == "mac")
        #expect(bench.engine.policyMachine("DevBox") == "devbox")
        // The peer is named by its id as well as by its name.
        #expect(bench.engine.policyMachine("m-peer") == "peer-box")
        #expect(bench.engine.policyMachine("peer-box") == "peer-box")
        #expect(bench.engine.policyMachine("somewhere") == "somewhere")
    }

    @Test("a listed machine is allowed under any spelling, the others are not")
    func refusalFollowsTheList() throws {
        let bench = try PolicyBench(projects: [workOnly])
        #expect(bench.engine.machineRefusal(projectPath: "/work/app", target: .machine("cloud-ws")) == nil)
        #expect(bench.engine.machineRefusal(projectPath: "/work/app", target: .machine("CLOUD-WS")) == nil)
        #expect(bench.engine.machineRefusal(projectPath: "/work/app/.claude/worktrees/x", target: .machine("cloud-ws")) == nil)
        #expect(bench.engine.machineRefusal(projectPath: "/work/app", target: .machine("devbox")) != nil)
        #expect(bench.engine.machineRefusal(projectPath: "/work/app", target: .local) != nil)
        #expect(bench.engine.machineRefusal(projectPath: "/work/app", target: .newMachine) != nil)
        // The peer cannot be reached by its id either.
        #expect(bench.engine.machineRefusal(projectPath: "/work/app", target: .machine("m-peer")) != nil)
        // No project, no policy.
        #expect(bench.engine.machineRefusal(projectPath: "/elsewhere", target: .machine("devbox")) == nil)
        #expect(bench.engine.machineRefusal(projectPath: nil, target: .local) == nil)
    }

    @Test("a project without a list can still go anywhere")
    func unrestrictedProject() throws {
        let bench = try PolicyBench(projects: [Project(path: "/work/app")])
        for target in [MachineTarget.local, .machine("devbox"), .machine("peer-box"), .newMachine] {
            #expect(bench.engine.machineRefusal(projectPath: "/work/app", target: target) == nil)
        }
    }

    // MARK: - launchRemoteCard

    @Test("launchRemoteCard refuses a machine the project does not list, and starts nothing")
    func launchRemoteCardRefuses() throws {
        let bench = try PolicyBench(projects: [workOnly])
        let link = bench.card()

        bench.engine.launchRemoteCard(link: link, worktree: nil, machine: "devbox")

        let message = try #require(bench.failure())
        #expect(message.contains("not allowed"))
        #expect(message.contains("devbox"))
        #expect(bench.store.state.links["card_a"]?.isLaunching != true)
        #expect(bench.store.state.links["card_a"]?.column == .backlog)
        #expect(bench.boxd.calls.isEmpty)
    }

    @Test("launchRemoteCard never falls back to this Mac when the project forbids it")
    func launchRemoteCardDefaultsToMac() throws {
        let bench = try PolicyBench(projects: [workOnly])
        let link = bench.card()

        // No machine asked for: the defaults run it here, which the project forbids.
        bench.engine.launchRemoteCard(link: link, worktree: nil, machine: nil)

        let message = try #require(bench.failure())
        #expect(message.contains("this Mac"))
        #expect(bench.store.state.links["card_a"]?.isLaunching != true)
    }

    @Test("launchRemoteCard does not hand a card to a peer the project does not list")
    func launchRemoteCardRefusesPeer() throws {
        let bench = try PolicyBench(projects: [macOnly])
        let link = bench.card()

        bench.engine.launchRemoteCard(link: link, worktree: nil, machine: "peer-box")

        #expect(bench.failure()?.contains("peer-box") == true)
        #expect(bench.engine.pendingPeerLaunches["card_a"] == nil)
        #expect(bench.store.state.links["card_a"]?.ownerMachine == nil)
    }

    // MARK: - launchOnPeer

    @Test("launchOnPeer keeps a card here when the project does not list the peer")
    func launchOnPeerRefuses() throws {
        let bench = try PolicyBench(projects: [workOnly])
        bench.card()

        let launched = bench.engine.launchOnPeer(cardId: "card_a", prompt: "do it", worktree: nil, peer: bench.peer)

        #expect(launched == false)
        #expect(bench.failure()?.contains("peer-box") == true)
        #expect(bench.engine.pendingPeerLaunches["card_a"] == nil)
        #expect(bench.store.state.links["card_a"]?.ownerMachine == nil)
    }

    @Test("launchOnPeer hands the card over when the project lists the peer")
    func launchOnPeerAllows() throws {
        let bench = try PolicyBench(projects: [Project(path: "/work/app", allowedMachines: ["Peer-Box"])])
        bench.card()

        let launched = bench.engine.launchOnPeer(cardId: "card_a", prompt: "do it", worktree: nil, peer: bench.peer)

        #expect(launched)
        #expect(bench.engine.pendingPeerLaunches["card_a"] != nil)
        #expect(bench.failure() == nil)
    }

    // MARK: - launch and resume

    @Test("launch refuses a machine the project does not list, whatever dialog asked")
    func launchRefuses() throws {
        let bench = try PolicyBench(projects: [workOnly])
        bench.card()
        var answer: String??
        bench.engine.launch(
            cardId: "card_a", prompt: "do it", projectPath: "/work/app", worktreeName: nil,
            runRemotely: true, machineChoice: .existing("devbox"), completion: { answer = .some($0) })

        let message = try #require(answer ?? nil)
        #expect(message.contains("not allowed"))
        #expect(bench.failure() == message)
        #expect(bench.store.state.links["card_a"]?.isLaunching != true)
        #expect(bench.boxd.calls.isEmpty)
    }

    @Test("launch on this Mac is refused for a project that is not allowed here")
    func launchLocalRefuses() throws {
        let bench = try PolicyBench(projects: [workOnly])
        bench.card()
        var answer: String??
        bench.engine.launch(
            cardId: "card_a", prompt: "do it", projectPath: "/work/app", worktreeName: nil,
            runRemotely: false, completion: { answer = .some($0) })

        #expect((answer ?? nil)?.contains("this Mac") == true)
        #expect(bench.store.state.links["card_a"]?.tmuxLink == nil)
    }

    @Test("launch rereads settings.json, which has the last word over a board that lags")
    func launchChecksTheFile() async throws {
        // The board still has no list; the file says the project is mac only.
        let bench = try PolicyBench(projects: [macOnly], boardProjects: [Project(path: "/work/app")])
        try await bench.settings.write(Settings(projects: [macOnly], boxd: BoxdSettings(sshMachines: [
            SshMachine(name: "devbox", target: "me@dev"),
        ])))
        bench.card()

        let message: String? = await withCheckedContinuation { continuation in
            bench.engine.launch(
                cardId: "card_a", prompt: "do it", projectPath: "/work/app", worktreeName: nil,
                runRemotely: true, machineChoice: .existing("devbox"), completion: { continuation.resume(returning: $0) })
        }

        #expect(message?.contains("not allowed") == true)
        #expect(bench.boxd.calls.isEmpty)
    }

    @Test("resume does not move a card off a machine its project no longer lists")
    func resumeRefuses() throws {
        let bench = try PolicyBench(projects: [workOnly])
        bench.card(column: .inProgress, session: true, machine: "devbox")

        bench.engine.resumeRemoteCard("card_a")

        let message = try #require(bench.failure())
        #expect(message.contains("devbox"))
        #expect(bench.store.state.links["card_a"]?.remote?.machineName == "devbox")
        #expect(bench.store.state.links["card_a"]?.isLaunching != true)
        #expect(bench.engine.resumingCards.isEmpty)
        #expect(bench.boxd.calls.isEmpty)
    }

    @Test("resuming a card that never ran is refused before it leaves the backlog")
    func resumeFirstLaunchRefuses() throws {
        let bench = try PolicyBench(projects: [workOnly])
        bench.card()

        bench.engine.resumeRemoteCard("card_a")

        #expect(bench.failure() != nil)
        #expect(bench.store.state.links["card_a"]?.column == .backlog)
    }

    // MARK: - Moves

    @Test("moveCardToMachine refuses a machine the project does not list")
    func moveCardToMachineRefuses() throws {
        let bench = try PolicyBench(projects: [workOnly])
        bench.card(column: .inProgress, session: true)

        bench.engine.moveCardToMachine("card_a", to: "devbox")

        #expect(bench.failure()?.contains("devbox") == true)
        #expect(bench.store.state.links["card_a"]?.isLaunching != true)
        #expect(bench.boxd.calls.isEmpty)
    }

    @Test("moveCardToMachine refuses to bring a card back to a Mac the project does not list")
    func moveCardToMacRefuses() throws {
        let bench = try PolicyBench(projects: [workOnly])
        bench.card(column: .inProgress, session: true, machine: "cloud-ws")

        bench.engine.moveCardToMachine("card_a", to: "mac")

        #expect(bench.failure()?.contains("this Mac") == true)
        #expect(bench.store.state.links["card_a"]?.remote?.machineName == "cloud-ws")
    }

    @Test("moveCard throws the reason, for the API and the move menu")
    func moveCardThrows() async throws {
        let bench = try PolicyBench(projects: [workOnly])
        bench.card(column: .inProgress, session: true)

        do {
            try await bench.engine.moveCard("card_a", to: "devbox")
            Issue.record("the move was not refused")
        } catch let error as MasterPeerError {
            guard case .failed(let message) = error else {
                Issue.record("unexpected error \(error)")
                return
            }
            #expect(message.contains("not allowed"))
        }
        #expect(bench.boxd.calls.isEmpty)
    }

    @Test("staying on this Mac is not a move, so it is not refused")
    func stayingIsNotAMove() async throws {
        let bench = try PolicyBench(projects: [workOnly])
        bench.card(column: .inProgress, session: true)

        try await bench.engine.moveCard("card_a", to: "mac")

        #expect(bench.failure() == nil)
    }

    @Test("a handover is refused before the peer is contacted")
    func handoverRefuses() async throws {
        let bench = try PolicyBench(projects: [macOnly])
        bench.card(column: .inProgress, session: true)

        do {
            try await bench.engine.handover(cardId: "card_a", to: "m-peer")
            Issue.record("the handover was not refused")
        } catch let error as MasterPeerError {
            guard case .failed(let message) = error else {
                Issue.record("unexpected error \(error)")
                return
            }
            #expect(message.contains("peer-box"))
        }
        #expect(bench.store.state.links["card_a"]?.ownerMachine == nil)
    }

    // MARK: - The remote API

    @Test("the API machine field is checked before the card exists")
    func apiMachineField() throws {
        let bench = try PolicyBench(projects: [workOnly])
        func refusal(_ machine: String?, launch: Bool = true) -> String? {
            bench.engine.remoteLaunchRefusal(RemoteLaunchRequest(
                projectPath: "/work/app", prompt: "do it", launch: launch, machine: machine))
        }
        #expect(refusal("devbox")?.contains("devbox") == true)
        #expect(refusal("peer-box") != nil)
        #expect(refusal("Mac")?.contains("this Mac") == true)
        // No machine: the defaults run it here.
        #expect(refusal(nil)?.contains("this Mac") == true)
        #expect(refusal("cloud-ws") == nil)
        #expect(refusal("CLOUD-WS") == nil)
        // Creating the card without starting it uses no machine.
        #expect(refusal("devbox", launch: false) == nil)
    }

    @Test("a task for a machine the project does not list is a 403 and creates no card")
    func apiCreateTaskIsForbidden() async throws {
        let bench = try PolicyBench(projects: [workOnly])
        let host = MasterRemoteControlHost(engine: bench.engine)

        do {
            _ = try await host.createTask(RemoteTaskRequest(project: "/work/app", prompt: "do it", machine: "devbox"))
            Issue.record("the task was not refused")
        } catch let error as RemoteHostError {
            #expect(error.kind == .forbidden)
            #expect(error.message.contains("devbox"))
            #expect(RemoteControlServer.response(for: error).status == 403)
        }
        #expect(bench.store.state.links.isEmpty)
    }

    // MARK: - Last line of defence

    @Test("prepare refuses a machine the project does not list before it touches the machine")
    func prepareRefuses() async throws {
        let bench = try PolicyBench(projects: [workOnly])
        let project = Project(path: "/work/app", allowedMachines: ["cloud-ws"])
        await bench.supervisor.setProjectsProvider { return [project] }

        for (machine, path) in [("devbox", "/work/app"), ("devbox", "/work/app/.claude/worktrees/x"), (nil, "/work/app")] as [(String?, String)] {
            do {
                _ = try await bench.supervisor.prepare(
                    cardId: "card_a", localProjectPath: path, existingMachine: machine,
                    worktreeName: nil, existingWorktree: nil, sessionNames: [])
                Issue.record("prepare did not refuse \(machine ?? "a new machine") for \(path)")
            } catch let error as BoxdSupervisorError {
                #expect(error == .machineNotAllowed(MachinePolicy.refusalMessage(machine: machine, project: project)))
            }
        }
        #expect(bench.boxd.calls.isEmpty)
    }

    @Test("prepare refuses when the projects cannot be read")
    func prepareFailsClosed() async throws {
        let bench = try PolicyBench(projects: [workOnly])
        await bench.supervisor.setProjectsProvider { nil }

        do {
            _ = try await bench.supervisor.prepare(
                cardId: "card_a", localProjectPath: "/work/app", existingMachine: "cloud-ws",
                worktreeName: nil, existingWorktree: nil, sessionNames: [])
            Issue.record("prepare did not refuse")
        } catch let error as BoxdSupervisorError {
            #expect(error == .policyUnavailable)
        }
        #expect(bench.boxd.calls.isEmpty)
    }
}
