import Foundation
import Testing

@testable import KanbanCode
@testable import KanbanCodeCore

/// The launch dialogs only offer the machines a project allows, open on its
/// default machine, and drop a remembered pick the project lost.
@Suite("Remote launch options and the machine policy")
struct RemoteLaunchPolicyTests {
    private let path = "/tmp/kanban-policy-\(UUID().uuidString)"

    private func project(_ allowed: [String]?, default machine: String? = nil) -> Project {
        Project(path: path, name: "app", allowedMachines: allowed, defaultMachine: machine)
    }

    private func options(_ project: Project, mode: RemoteMode = .ssh, cardMachine: String? = nil) -> RemoteLaunchOptions {
        RemoteLaunchOptions(
            mode: mode,
            boxd: BoxdSettings(snapshotName: "snap", sshMachines: [
                SshMachine(name: "box", target: "root@10.0.0.1"),
                SshMachine(name: "studio", target: "me@studio"),
            ]),
            cardMachine: cardMachine,
            projects: [project])
    }

    private func forget() {
        UserDefaults.standard.removeObject(forKey: "runOnMachine_\(path)")
    }

    @Test("Run on lists only the machines the project allows")
    func onlyAllowedTargets() {
        let boxOnly = options(project(["box"]))
        #expect(RunTargetOption.options(for: boxOnly, projectPath: path).map(\.label) == ["box (checking)"])

        let macAndStudio = options(project(["MAC", "Studio"]))
        #expect(RunTargetOption.options(for: macAndStudio, projectPath: path).map(\.label) == ["This Mac", "studio (checking)"])

        // No list, no restriction.
        #expect(RunTargetOption.options(for: options(project(nil)), projectPath: path).count == 3)
        // A path outside every project has no policy.
        #expect(RunTargetOption.options(for: boxOnly, projectPath: "/elsewhere").count == 3)
        // A project with an empty list offers nothing.
        #expect(RunTargetOption.options(for: options(project([])), projectPath: path).isEmpty)
    }

    @Test("a new boxd machine is only for a project without a list")
    func newMachineNeedsNoList() {
        let restricted = options(project(["box"]), mode: .boxd)
        #expect(!RunTargetOption.options(for: restricted, projectPath: path).map(\.target).contains(.machine(.newMachine)))
        let open = options(project(nil), mode: .boxd)
        #expect(RunTargetOption.options(for: open, projectPath: path).map(\.target).contains(.machine(.newMachine)))
    }

    @Test("the default machine of the project beats the remembered pick")
    func defaultBeatsRemembered() {
        defer { forget() }
        RemoteLaunchOptions.rememberMachineChoice(.existing("box"), projectPath: path)
        let withDefault = options(project(["mac", "box", "studio"], default: "studio"))
        #expect(withDefault.initialMachineChoice(projectPath: path) == .existing("studio"))
        let withoutDefault = options(project(["mac", "box", "studio"]))
        #expect(withoutDefault.initialMachineChoice(projectPath: path) == .existing("box"))
    }

    @Test("a remembered pick the project no longer allows is not offered again")
    func staleRememberedPick() {
        defer { forget() }
        RemoteLaunchOptions.rememberMachineChoice(.existing("studio"), projectPath: path)
        // The project lost the studio since the last launch.
        let opts = options(project(["mac", "box"]))
        #expect(opts.initialMachineChoice(projectPath: path) == .existing("box"))
        // A default that went the same way does not come back either.
        let staleDefault = options(project(["mac", "box"], default: "studio"))
        #expect(staleDefault.initialMachineChoice(projectPath: path) == .existing("box"))
    }

    @Test("the machine of a card is kept, with a warning when the project dropped it")
    func cardMachineWarning() {
        let opts = options(project(["mac", "box"]), cardMachine: "studio")
        #expect(opts.initialMachineChoice(projectPath: path) == .existing("studio"))
        #expect(opts.disallowedCardMachine(projectPath: path) == "studio")
        // The machine is not offered, so nothing can pick it again.
        #expect(!RunTargetOption.options(for: opts, projectPath: path).map(\.target).contains(.machine(.existing("studio"))))
        #expect(options(project(["mac", "studio"]), cardMachine: "studio").disallowedCardMachine(projectPath: path) == nil)
    }

    @Test("a dialog opens on this Mac or a machine as the project default says")
    func defaultRunRemotely() {
        defer { UserDefaults.standard.removeObject(forKey: "runOnBoxd_\(path)") }
        #expect(RemoteLaunchOptions.initialRunRemotely(
            lastRunRemote: nil, cardMachine: nil, mode: .ssh, projectPath: path, projectDefault: "box") == true)
        #expect(RemoteLaunchOptions.initialRunRemotely(
            lastRunRemote: nil, cardMachine: nil, mode: .ssh, projectPath: path, projectDefault: "mac") == false)
        // The last run of the card and its machine still come first.
        #expect(RemoteLaunchOptions.initialRunRemotely(
            lastRunRemote: false, cardMachine: nil, mode: .ssh, projectPath: path, projectDefault: "box") == false)
        #expect(RemoteLaunchOptions.initialRunRemotely(
            lastRunRemote: nil, cardMachine: "studio", mode: .ssh, projectPath: path, projectDefault: "mac") == true)
    }

    @Test("a task from the API with no machine runs on the default machine of the project")
    func apiDefaults() {
        let onBox = RemoteLaunchOptions.remoteMachineChoice(nil, options: options(project(["mac", "box"], default: "box")), projectPath: path)
        #expect(onBox.runRemotely && onBox.machine == .existing("box"))
        let onMac = RemoteLaunchOptions.remoteMachineChoice(nil, options: options(project(["mac", "box"], default: "mac")), projectPath: path)
        #expect(onMac == (false, nil))
        // A project with only one machine runs there.
        let onlyStudio = RemoteLaunchOptions.remoteMachineChoice(nil, options: options(project(["studio"])), projectPath: path)
        #expect(onlyStudio.runRemotely && onlyStudio.machine == .existing("studio"))
    }
}
