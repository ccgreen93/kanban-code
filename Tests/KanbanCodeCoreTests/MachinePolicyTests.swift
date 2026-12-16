import Foundation
import Testing

@testable import KanbanCodeCore

/// The rule that keeps a project on the machines it lists: one pure helper
/// every launch, resume, move and dialog asks.
@Suite("Machine policy")
struct MachinePolicyTests {
    private func project(_ allowed: [String]?, default machine: String? = nil, path: String = "/work/app") -> Project {
        Project(path: path, name: "app", allowedMachines: allowed, defaultMachine: machine)
    }

    // MARK: - isAllowed

    @Test("a project without a list is unrestricted")
    func nilListAllowsEverything() {
        let open = project(nil)
        #expect(MachinePolicy.isAllowed(machine: "mac", for: open))
        #expect(MachinePolicy.isAllowed(machine: "cloud-ws", for: open))
        // A machine that does not exist yet, like a new boxd machine.
        #expect(MachinePolicy.isAllowed(machine: nil, for: open))
    }

    @Test("an empty list allows nothing, this Mac included")
    func emptyListAllowsNothing() {
        let closed = project([])
        #expect(!MachinePolicy.isAllowed(machine: "mac", for: closed))
        #expect(!MachinePolicy.isAllowed(machine: "cloud-ws", for: closed))
        #expect(!MachinePolicy.isAllowed(machine: nil, for: closed))
    }

    @Test("only the machines of the list are allowed")
    func listedMachinesOnly() {
        let work = project(["cloud-ws"])
        #expect(MachinePolicy.isAllowed(machine: "cloud-ws", for: work))
        #expect(!MachinePolicy.isAllowed(machine: "home-server", for: work))
        #expect(!MachinePolicy.isAllowed(machine: "mac", for: work))
        // A machine that does not exist yet is never in a list.
        #expect(!MachinePolicy.isAllowed(machine: nil, for: work))
    }

    @Test("names compare without case or blanks")
    func namesIgnoreCase() {
        let work = project(["Cloud-WS", "MAC"])
        #expect(MachinePolicy.isAllowed(machine: "cloud-ws", for: work))
        #expect(MachinePolicy.isAllowed(machine: " CLOUD-ws ", for: work))
        #expect(MachinePolicy.isAllowed(machine: "mac", for: work))
        #expect(MachinePolicy.isAllowed(machine: "Mac", for: work))
        #expect(!MachinePolicy.isAllowed(machine: "cloud-ws2", for: work))
        #expect(!MachinePolicy.isAllowed(machine: "", for: work))
    }

    @Test("a path without a configured project has no policy")
    func unknownProjectHasNoPolicy() {
        #expect(MachinePolicy.isAllowed(machine: "anywhere", for: nil))
    }

    // MARK: - Defaults

    @Test("the default machine counts while the project allows it")
    func defaultMachine() {
        #expect(MachinePolicy.effectiveDefault(for: project(["mac", "cloud-ws"], default: "Cloud-WS")) == "Cloud-WS")
        #expect(MachinePolicy.effectiveDefault(for: project(nil, default: "cloud-ws")) == "cloud-ws")
        // Forbidden since it was set.
        #expect(MachinePolicy.effectiveDefault(for: project(["mac", "devbox"], default: "cloud-ws")) == nil)
        #expect(MachinePolicy.effectiveDefault(for: project(["mac", "devbox"])) == nil)
        #expect(MachinePolicy.effectiveDefault(for: nil) == nil)
        #expect(MachinePolicy.effectiveDefault(for: project(["mac"], default: "  ")) == "mac")
    }

    @Test("the one allowed machine is the default")
    func singleMachineIsTheDefault() {
        #expect(MachinePolicy.effectiveDefault(for: project(["cloud-ws"])) == "cloud-ws")
        #expect(MachinePolicy.effectiveDefault(for: project(["cloud-ws", "CLOUD-WS"])) == "cloud-ws")
        #expect(MachinePolicy.effectiveDefault(for: project([])) == nil)
    }

    @Test("a dialog opens with the default, then a remembered pick the project still allows")
    func initialMachine() {
        let offered = ["devbox", "cloud-ws"]
        let work = project(["mac", "cloud-ws", "devbox"], default: "cloud-ws")
        #expect(MachinePolicy.initialMachine(for: work, remembered: "devbox", offered: offered) == "cloud-ws")
        let noDefault = project(["mac", "cloud-ws", "devbox"])
        #expect(MachinePolicy.initialMachine(for: noDefault, remembered: "DEVBOX", offered: offered) == "devbox")
        #expect(MachinePolicy.initialMachine(for: noDefault, remembered: nil, offered: offered) == nil)
    }

    @Test("a remembered machine the project no longer allows is dropped")
    func staleRememberedChoice() {
        let offered = ["devbox", "cloud-ws"]
        // devbox was picked last time, then the project lost it.
        let work = project(["mac", "cloud-ws"])
        #expect(MachinePolicy.initialMachine(for: work, remembered: "devbox", offered: offered) == nil)
        // The default that went the same way is dropped too.
        let stale = project(["mac", "cloud-ws"], default: "devbox")
        #expect(MachinePolicy.initialMachine(for: stale, remembered: "devbox", offered: offered) == nil)
        // A remembered machine that is allowed but not offered stays out.
        let gone = project(["mac", "cloud-ws", "old-box"])
        #expect(MachinePolicy.initialMachine(for: gone, remembered: "old-box", offered: offered) == nil)
    }

    // MARK: - Finding the project

    @Test("a worktree finds the project it lives under")
    func projectForPath() {
        let app = Project(path: "/work/app")
        let monorepo = Project(path: "/work")
        let other = Project(path: "/personal/site")
        let projects = [monorepo, app, other]
        #expect(MachinePolicy.project(for: "/work/app", in: projects)?.path == "/work/app")
        #expect(MachinePolicy.project(for: "/work/app/", in: projects)?.path == "/work/app")
        #expect(MachinePolicy.project(for: "/work/app/.claude/worktrees/x", in: projects)?.path == "/work/app")
        #expect(MachinePolicy.project(for: "/work/other", in: projects)?.path == "/work")
        // A sibling that only shares a prefix is not inside the project.
        #expect(MachinePolicy.project(for: "/work/application", in: [app]) == nil)
        #expect(MachinePolicy.project(for: "/elsewhere", in: projects) == nil)
    }

    // MARK: - Decoding

    @Test("settings written before the policy decode as unrestricted")
    func backwardCompatibleDecode() throws {
        let json = """
        {"projects": [{"path": "/work/app", "name": "app", "visible": true}]}
        """
        let settings = try JSONDecoder().decode(Settings.self, from: Data(json.utf8))
        let decoded = try #require(settings.projects.first)
        #expect(decoded.allowedMachines == nil)
        #expect(decoded.defaultMachine == nil)
        #expect(MachinePolicy.isAllowed(machine: "cloud-ws", for: decoded))
    }

    @Test("a project without the policy fields decodes on its own")
    func projectDecodeWithoutFields() throws {
        let json = #"{"path": "/work/app", "name": "app", "visible": true}"#
        let decoded = try JSONDecoder().decode(Project.self, from: Data(json.utf8))
        #expect(decoded.allowedMachines == nil)
        #expect(decoded.defaultMachine == nil)
    }

    @Test("the policy round trips, and an empty list is kept apart from no list")
    func roundTrip() throws {
        for allowed in [nil, [], ["mac", "cloud-ws"]] as [[String]?] {
            let original = project(allowed, default: allowed == nil ? nil : "mac")
            let data = try JSONEncoder().encode(original)
            let decoded = try JSONDecoder().decode(Project.self, from: data)
            #expect(decoded == original)
            #expect(decoded.allowedMachines == allowed)
        }
    }

    @Test("an unrestricted project writes no policy keys")
    func nilIsNotWritten() throws {
        let data = try JSONEncoder().encode(project(nil))
        let object = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
        #expect(object["allowedMachines"] == nil)
        #expect(object["defaultMachine"] == nil)
    }

    // MARK: - Edits

    @Test("materializing gives every unrestricted project this Mac and the machines it had")
    func materialize() {
        let open = project(nil, path: "/a")
        let closed = project(["cloud-ws"], path: "/b")
        let out = MachinePolicy.materialized([open, closed], knownMachines: ["cloud-ws", "Devbox", "devbox"])
        #expect(out[0].allowedMachines == ["mac", "cloud-ws", "Devbox"])
        #expect(out[1].allowedMachines == ["cloud-ws"])
    }

    @Test("ticking adds the machine once, unticking removes it and a default that named it")
    func settingAccess() {
        let work = project(["mac"], default: "mac", path: "/a")
        let ticked = MachinePolicy.settingAccess([work], machine: "Cloud-WS", projectPaths: ["/a"], allowed: true)
        #expect(ticked[0].allowedMachines == ["mac", "Cloud-WS"])
        let again = MachinePolicy.settingAccess(ticked, machine: "cloud-ws", projectPaths: ["/a"], allowed: true)
        #expect(again[0].allowedMachines == ["mac", "Cloud-WS"])
        let unticked = MachinePolicy.settingAccess(again, machine: "MAC", projectPaths: ["/a"], allowed: false)
        #expect(unticked[0].allowedMachines == ["Cloud-WS"])
        #expect(unticked[0].defaultMachine == nil)
        // Another project is not touched.
        let other = project(["mac"], path: "/b")
        let both = MachinePolicy.settingAccess([work, other], machine: "x", projectPaths: ["/a"], allowed: true)
        #expect(both[1].allowedMachines == ["mac"])
    }

    @Test("a renamed machine keeps the access and the default it had")
    func rename() {
        let a = project(["mac", "box"], default: "box", path: "/a")
        let b = project(["mac"], path: "/b")
        let out = MachinePolicy.renaming([a, b], from: "Box", to: "work-ws")
        #expect(out[0].allowedMachines == ["mac", "work-ws"])
        #expect(out[0].defaultMachine == "work-ws")
        #expect(out[1].allowedMachines == ["mac"])
    }

    @Test("a machine removed from the list leaves every project")
    func remove() {
        let a = project(["mac", "box"], default: "box", path: "/a")
        let b = project(["box"], path: "/b")
        let out = MachinePolicy.removing([a, b], machine: "BOX")
        #expect(out[0].allowedMachines == ["mac"])
        #expect(out[0].defaultMachine == nil)
        #expect(out[1].allowedMachines == [])
    }

    @Test("the lists follow an edit of the machine names")
    func machineListChange() {
        let a = project(["mac", "one", "two"], default: "two", path: "/a")
        // One name changed: a rename.
        let renamed = MachinePolicy.applyingMachineListChange([a], from: ["one", "two"], to: ["one", "second"])
        #expect(renamed[0].allowedMachines == ["mac", "one", "second"])
        #expect(renamed[0].defaultMachine == "second")
        // One machine gone.
        let removed = MachinePolicy.applyingMachineListChange([a], from: ["one", "two"], to: ["one"])
        #expect(removed[0].allowedMachines == ["mac", "one"])
        // One machine added: nothing is ticked for it.
        let added = MachinePolicy.applyingMachineListChange([a], from: ["one", "two"], to: ["one", "two", "three"])
        #expect(added[0].allowedMachines == ["mac", "one", "two"])
        #expect(!MachinePolicy.isAllowed(machine: "three", for: added[0]))
    }

    @Test("two edits at once never hand the access of one machine to another")
    func noInheritance() {
        // "one" is removed and "three" appears at the end: a pairing by
        // position would give "two" the access of "one" and "three" that of "two".
        let a = project(["mac", "one"], path: "/a")
        let out = MachinePolicy.applyingMachineListChange([a], from: ["one", "two"], to: ["two", "three"])
        #expect(out[0].allowedMachines == ["mac"])
        #expect(!MachinePolicy.isAllowed(machine: "two", for: out[0]))
        #expect(!MachinePolicy.isAllowed(machine: "three", for: out[0]))
    }

    @Test("a name that is typed in steps keeps the entries")
    func renameThroughBlank() {
        let a = project(["mac", "box"], path: "/a")
        let blank = MachinePolicy.applyingMachineListChange([a], from: ["box"], to: [""])
        let named = MachinePolicy.applyingMachineListChange(blank, from: [""], to: ["work"])
        #expect(MachinePolicy.isAllowed(machine: "work", for: named[0]))
        #expect(MachinePolicy.isAllowed(machine: "mac", for: named[0]))
    }

    @Test("refusals name the project and the machine")
    func refusalMessage() {
        let work = project(["cloud-ws"])
        #expect(MachinePolicy.refusalMessage(machine: "devbox", project: work).contains("app"))
        #expect(MachinePolicy.refusalMessage(machine: "devbox", project: work).contains("devbox"))
        #expect(MachinePolicy.refusalMessage(machine: "mac", project: work).contains("this Mac"))
        #expect(MachinePolicy.refusalMessage(machine: nil, project: work).contains("new machine"))
    }
}

/// The settings file: a project sheet or a reorder that was open while the
/// policy changed must not put an old list back.
@Suite("Machine policy in settings")
struct MachinePolicySettingsTests {
    private func makeDir() throws -> String {
        let dir = NSTemporaryDirectory() + "kanban-machine-policy-\(UUID().uuidString)"
        try FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
        return dir
    }

    @Test("editing a project keeps its machine policy")
    func updateProjectKeepsThePolicy() async throws {
        let dir = try makeDir()
        defer { try? FileManager.default.removeItem(atPath: dir) }
        let store = SettingsStore(basePath: dir)
        try await store.addProject(Project(path: "/work/app", allowedMachines: ["mac", "cloud-ws"], defaultMachine: "cloud-ws"))

        // The sheet was opened before the policy was set and knows nothing of it.
        try await store.updateProject(Project(path: "/work/app", name: "renamed", githubFilter: "is:open"))

        let projects = try await store.read().projects
        let saved = try #require(projects.first)
        #expect(saved.name == "renamed")
        #expect(saved.githubFilter == "is:open")
        #expect(saved.allowedMachines == ["mac", "cloud-ws"])
        #expect(saved.defaultMachine == "cloud-ws")
    }

    @Test("reordering keeps the machine policy")
    func reorderKeepsThePolicy() async throws {
        let dir = try makeDir()
        defer { try? FileManager.default.removeItem(atPath: dir) }
        let store = SettingsStore(basePath: dir)
        try await store.addProject(Project(path: "/a", allowedMachines: ["mac"]))
        try await store.addProject(Project(path: "/b", allowedMachines: ["cloud-ws"]))

        try await store.reorderProjects([Project(path: "/b"), Project(path: "/a")])

        let saved = try await store.read().projects
        #expect(saved.map(\.path) == ["/b", "/a"])
        #expect(saved.map(\.allowedMachines) == [["cloud-ws"], ["mac"]])
    }

    @Test("update applies one edit to the file as a whole")
    func atomicUpdate() async throws {
        let dir = try makeDir()
        defer { try? FileManager.default.removeItem(atPath: dir) }
        let store = SettingsStore(basePath: dir)
        let written = try await store.update { $0.promptTemplate = "hello" }
        #expect(written.promptTemplate == "hello")
        let reread = try await store.read()
        #expect(reread.promptTemplate == "hello")
    }
}
