import Foundation
import Testing

@testable import KanbanCodeCore

/// Edits of the machine policy go through one store action, and the reducer
/// is the only place that materializes lists and carries them along with a
/// machine that is added, renamed or removed.
@Suite("Machine policy in the board")
struct MachinePolicyBoardTests {
    private let cloud = SshMachine(name: "cloud-ws", target: "me@cloud")
    private let devbox = SshMachine(name: "devbox", target: "me@dev")

    private func board(_ projects: [Project], machines: [SshMachine]? = nil) -> AppState {
        let state = AppState()
        state.configuredProjects = projects
        state.boxdSettings = BoxdSettings(sshMachines: machines ?? [cloud, devbox])
        return state
    }

    private func policy(_ state: AppState, _ path: String) -> [String]? {
        state.configuredProjects.first { $0.path == path }?.allowedMachines
    }

    private func persisted(_ effects: [Effect]) -> (projects: [Project], machines: [SshMachine]?)? {
        for effect in effects {
            if case .persistMachinePolicy(let projects, let machines) = effect { return (projects, machines) }
        }
        return nil
    }

    // MARK: - Materialize on write

    @Test("editing one project gives every unrestricted project an explicit list first")
    func materializeOnWrite() throws {
        let state = board([Project(path: "/a"), Project(path: "/b")])

        let effects = Reducer.reduce(state: state, action: .setProjectMachineAccess(projectPath: "/a", machine: "cloud-ws", allowed: false))

        #expect(policy(state, "/a") == ["mac", "devbox"])
        // The other project keeps what it could use before the edit.
        #expect(policy(state, "/b") == ["mac", "cloud-ws", "devbox"])
        let written = try #require(persisted(effects))
        #expect(written.projects == state.configuredProjects)
        #expect(written.machines == nil)
    }

    @Test("projects with a list keep it when another one is edited")
    func listsStay() {
        let state = board([Project(path: "/a", allowedMachines: ["cloud-ws"]), Project(path: "/b")])
        _ = Reducer.reduce(state: state, action: .setProjectMachineAccess(projectPath: "/b", machine: "devbox", allowed: false))
        #expect(policy(state, "/a") == ["cloud-ws"])
        #expect(policy(state, "/b") == ["mac", "cloud-ws"])
    }

    @Test("an edit that changes nothing writes nothing")
    func noChangeNoWrite() {
        let state = board([Project(path: "/a", allowedMachines: ["mac", "cloud-ws"])])
        let effects = Reducer.reduce(state: state, action: .setProjectMachineAccess(projectPath: "/a", machine: "cloud-ws", allowed: true))
        #expect(effects.isEmpty)
        // An unknown project is not an edit either.
        #expect(Reducer.reduce(state: state, action: .setProjectMachineAccess(projectPath: "/nope", machine: "devbox", allowed: true)).isEmpty)
    }

    @Test("materializing on its own fixes the lists once")
    func materializeAction() throws {
        let state = board([Project(path: "/a"), Project(path: "/b", allowedMachines: ["mac"])])
        let first = Reducer.reduce(state: state, action: .materializeMachinePolicy)
        #expect(policy(state, "/a") == ["mac", "cloud-ws", "devbox"])
        #expect(policy(state, "/b") == ["mac"])
        #expect(persisted(first) != nil)
        #expect(Reducer.reduce(state: state, action: .materializeMachinePolicy).isEmpty)
    }

    @Test("a paired peer master counts among the machines a project could use")
    func peersAreKnownMachines() {
        let state = board([Project(path: "/a")], machines: [cloud])
        state.peerStatuses["p1"] = PeerStatus(peerId: "p1", machine: MachineIdentity(id: "m1", name: "peer-box"), online: true)
        _ = Reducer.reduce(state: state, action: .setProjectMachineAccess(projectPath: "/a", machine: "cloud-ws", allowed: false))
        #expect(policy(state, "/a") == ["mac", "peer-box"])
    }

    // MARK: - New, renamed and removed machines

    @Test("a new machine starts with no project ticked, so no existing project can launch there")
    func newMachineGrantsNothing() throws {
        let state = board([Project(path: "/a"), Project(path: "/b", allowedMachines: ["mac"]), Project(path: "/c")])
        let added = SshMachine(name: "work-ws", target: "me@work")

        let effects = Reducer.reduce(state: state, action: .sshMachinesEdited([cloud, devbox, added]))

        for project in state.configuredProjects {
            #expect(!MachinePolicy.isAllowed(machine: "work-ws", for: project), "\(project.path) must not reach work-ws")
            #expect(!state.isMachineAllowed("work-ws", projectPath: project.path))
        }
        // What the unrestricted projects could use before is still theirs.
        #expect(policy(state, "/a") == ["mac", "cloud-ws", "devbox"])
        #expect(policy(state, "/b") == ["mac"])
        #expect(state.boxdSettings?.sshMachines.map(\.name) == ["cloud-ws", "devbox", "work-ws"])
        let written = try #require(persisted(effects))
        #expect(written.machines?.map(\.name) == ["cloud-ws", "devbox", "work-ws"])
        #expect(written.projects == state.configuredProjects)
    }

    @Test("a machine that is still being typed starts with nothing ticked too")
    func incompleteMachineGrantsNothing() {
        let state = board([Project(path: "/a")])
        _ = Reducer.reduce(state: state, action: .sshMachinesEdited([cloud, devbox, SshMachine(name: "machine-3", target: "")]))
        #expect(!state.isMachineAllowed("machine-3", projectPath: "/a"))
        #expect(state.isMachineAllowed("cloud-ws", projectPath: "/a"))
        // Once it is complete it is a machine nobody ticked.
        _ = Reducer.reduce(state: state, action: .sshMachinesEdited([cloud, devbox, SshMachine(name: "machine-3", target: "me@x")]))
        #expect(!state.isMachineAllowed("machine-3", projectPath: "/a"))
    }

    @Test("a renamed machine keeps its projects and its place as a default")
    func renameCarriesTheEntries() {
        let state = board([
            Project(path: "/a", allowedMachines: ["mac", "cloud-ws"], defaultMachine: "cloud-ws"),
            Project(path: "/b", allowedMachines: ["mac"]),
        ])
        let renamed = SshMachine(name: "work-ws", target: cloud.target)

        _ = Reducer.reduce(state: state, action: .sshMachinesEdited([renamed, devbox]))

        #expect(policy(state, "/a") == ["mac", "work-ws"])
        #expect(state.configuredProjects[0].defaultMachine == "work-ws")
        #expect(policy(state, "/b") == ["mac"])
        #expect(!state.isMachineAllowed("cloud-ws", projectPath: "/a"))
        #expect(state.boxdSettings?.sshMachines.map(\.name) == ["work-ws", "devbox"])
    }

    @Test("a removed machine leaves every list, so a machine of that name later starts empty")
    func removeCleansTheEntries() {
        let state = board([
            Project(path: "/a", allowedMachines: ["mac", "cloud-ws", "devbox"], defaultMachine: "cloud-ws"),
            Project(path: "/b"),
        ])

        _ = Reducer.reduce(state: state, action: .sshMachinesEdited([devbox]))

        #expect(policy(state, "/a") == ["mac", "devbox"])
        #expect(state.configuredProjects[0].defaultMachine == nil)
        // Removing a machine does not restrict a project that had no list.
        #expect(policy(state, "/b") == nil)

        // A machine of the same name that comes back starts empty for both.
        _ = Reducer.reduce(state: state, action: .sshMachinesEdited([devbox, cloud]))
        #expect(!state.isMachineAllowed("cloud-ws", projectPath: "/a"))
        #expect(!state.isMachineAllowed("cloud-ws", projectPath: "/b"))
    }

    @Test("an edit of the machines that changes nothing writes nothing")
    func sameMachinesNoWrite() {
        let state = board([Project(path: "/a")])
        #expect(Reducer.reduce(state: state, action: .sshMachinesEdited([cloud, devbox])).isEmpty)
        #expect(policy(state, "/a") == nil)
    }

    // MARK: - One setting, two screens

    @Test("a change from the machine editor is what the project screen reads")
    func machineSideChangesProjectSide() {
        let state = board([Project(path: "/a"), Project(path: "/b")])

        _ = Reducer.reduce(state: state, action: .setMachineProjectAccess(machine: "cloud-ws", projectPaths: ["/a", "/b"], allowed: false))
        // The project screen reads the same field the machine editor wrote.
        #expect(!state.isMachineAllowed("cloud-ws", projectPath: "/a"))
        #expect(!state.isMachineAllowed("cloud-ws", projectPath: "/b"))
        #expect(state.isMachineAllowed("devbox", projectPath: "/a"))

        _ = Reducer.reduce(state: state, action: .setProjectMachineAccess(projectPath: "/a", machine: "cloud-ws", allowed: true))
        #expect(state.isMachineAllowed("cloud-ws", projectPath: "/a"))
        #expect(!state.isMachineAllowed("cloud-ws", projectPath: "/b"))
    }

    @Test("a change from the project screen is what the machine editor reads")
    func projectSideChangesMachineSide() {
        let state = board([Project(path: "/a"), Project(path: "/b")])
        func ticked(_ machine: String) -> [String] {
            state.configuredProjects.filter { state.isMachineAllowed(machine, projectPath: $0.path) }.map(\.path)
        }

        _ = Reducer.reduce(state: state, action: .setProjectMachineAccess(projectPath: "/a", machine: "devbox", allowed: false))
        #expect(ticked("devbox") == ["/b"])
        #expect(ticked("cloud-ws") == ["/a", "/b"])

        _ = Reducer.reduce(state: state, action: .setProjectMachineAccess(projectPath: "/b", machine: "devbox", allowed: false))
        #expect(ticked("devbox").isEmpty)
    }

    @Test("Select all and Select none write every project at once")
    func selectAllAndNone() {
        let state = board([Project(path: "/a", allowedMachines: ["mac"]), Project(path: "/b", allowedMachines: ["mac"])])
        let paths = state.configuredProjects.map(\.path)

        _ = Reducer.reduce(state: state, action: .setMachineProjectAccess(machine: "cloud-ws", projectPaths: paths, allowed: true))
        #expect(paths.allSatisfy { state.isMachineAllowed("cloud-ws", projectPath: $0) })

        _ = Reducer.reduce(state: state, action: .setMachineProjectAccess(machine: "cloud-ws", projectPaths: paths, allowed: false))
        #expect(paths.allSatisfy { !state.isMachineAllowed("cloud-ws", projectPath: $0) })
        // Nothing else moved.
        #expect(policy(state, "/a") == ["mac"])
    }

    // MARK: - Default machine

    @Test("the default machine is set per project and cleared with its machine")
    func defaultMachine() {
        let state = board([Project(path: "/a", allowedMachines: ["mac", "cloud-ws"])])
        _ = Reducer.reduce(state: state, action: .setProjectDefaultMachine(projectPath: "/a", machine: "cloud-ws"))
        #expect(MachinePolicy.effectiveDefault(for: state.configuredProjects[0]) == "cloud-ws")

        _ = Reducer.reduce(state: state, action: .setProjectMachineAccess(projectPath: "/a", machine: "cloud-ws", allowed: false))
        #expect(state.configuredProjects[0].defaultMachine == nil)

        _ = Reducer.reduce(state: state, action: .setProjectDefaultMachine(projectPath: "/a", machine: nil))
        #expect(state.configuredProjects[0].defaultMachine == nil)
    }
}

/// The actions reach settings.json through the store, and the board follows
/// the file.
@Suite("Machine policy persistence")
@MainActor
struct MachinePolicyPersistenceTests {
    private let cloud = SshMachine(name: "cloud-ws", target: "me@cloud")
    private let devbox = SshMachine(name: "devbox", target: "me@dev")

    private func makeDir() throws -> String {
        let dir = NSTemporaryDirectory() + "kanban-machine-board-\(UUID().uuidString)"
        try FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
        return dir
    }

    private func makeStore(_ dir: String, projects: [Project]) async throws -> (BoardStore, SettingsStore) {
        let settings = SettingsStore(basePath: dir)
        try await settings.write(Settings(projects: projects, boxd: BoxdSettings(sshMachines: [cloud, devbox])))
        let coordination = CoordinationStore(basePath: dir)
        let store = BoardStore(
            effectHandler: EffectHandler(coordinationStore: coordination, settingsStore: settings),
            discovery: ClaudeCodeSessionDiscovery(),
            coordinationStore: coordination,
            settingsStore: settings
        )
        let loaded = try await settings.read()
        store.dispatch(.settingsLoaded(
            projects: loaded.projects, excludedPaths: [], remote: nil, remoteMode: .ssh, boxd: loaded.boxd))
        return (store, settings)
    }

    @Test("a tick is written to settings.json and the board follows the file")
    func tickIsPersisted() async throws {
        let dir = try makeDir()
        defer { try? FileManager.default.removeItem(atPath: dir) }
        let (store, settings) = try await makeStore(dir, projects: [Project(path: "/a"), Project(path: "/b")])

        await store.dispatchAndWait(.setProjectMachineAccess(projectPath: "/a", machine: "cloud-ws", allowed: false))

        let saved = try await settings.read()
        #expect(saved.projects.first { $0.path == "/a" }?.allowedMachines == ["mac", "devbox"])
        #expect(saved.projects.first { $0.path == "/b" }?.allowedMachines == ["mac", "cloud-ws", "devbox"])
        #expect(store.state.configuredProjects == saved.projects)
    }

    @Test("a renamed machine and its projects are written together")
    func renameIsPersisted() async throws {
        let dir = try makeDir()
        defer { try? FileManager.default.removeItem(atPath: dir) }
        let (store, settings) = try await makeStore(
            dir, projects: [Project(path: "/a", allowedMachines: ["mac", "cloud-ws"])])

        await store.dispatchAndWait(.sshMachinesEdited([SshMachine(name: "work-ws", target: cloud.target), devbox]))

        let saved = try await settings.read()
        #expect(saved.boxd?.sshMachines.map(\.name) == ["work-ws", "devbox"])
        #expect(saved.projects.first?.allowedMachines == ["mac", "work-ws"])
    }

    @Test("writing the policy leaves the other fields of a project alone")
    func otherFieldsSurvive() async throws {
        let dir = try makeDir()
        defer { try? FileManager.default.removeItem(atPath: dir) }
        let (store, settings) = try await makeStore(dir, projects: [Project(path: "/a")])

        // The project is edited elsewhere while the board still has the old copy.
        try await settings.updateProject(Project(path: "/a", name: "renamed", githubFilter: "is:open"))
        await store.dispatchAndWait(.setProjectMachineAccess(projectPath: "/a", machine: "devbox", allowed: false))

        let projects = try await settings.read().projects
        let saved = try #require(projects.first)
        #expect(saved.name == "renamed")
        #expect(saved.githubFilter == "is:open")
        #expect(saved.allowedMachines == ["mac", "cloud-ws"])
    }
}
