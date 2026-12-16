import Foundation
import KanbanCodeCore

/// What the launch dialogs need to offer the "run remotely" row.
struct RemoteLaunchOptions {
    var mode: RemoteMode
    /// Mutagen settings, when that mode is configured.
    var mutagen: RemoteSettings?
    /// Boxd settings, when that mode is active.
    var boxd: BoxdSettings?
    /// Machine the card already has.
    var cardMachine: String?
    /// The peer master that owns the card (or takes it over), by the name
    /// the machine choices give it. A resume runs there unless another
    /// place is picked, which moves the card.
    var ownerMachine: String?
    var cardMachineState: RemoteMachineState?
    /// Where the last session of the card ran, when it ran at all. A card
    /// that was moved to the Mac must not offer its machine again by
    /// itself: the choice of the last run is the one that is offered.
    var lastRunRemote: Bool?
    /// Other machines in the org the user may pick.
    var availableMachines: [String] = []
    /// True when the boxd CLI is installed.
    var boxdAvailable: Bool = true
    /// The ssh machines and peer masters, one entry per machine
    /// (`AppState.machineChoices`).
    var machines: [MachineChoice] = []
    /// The configured projects: each one lists the machines it may run on.
    var projects: [Project] = []

    /// The configured project a path belongs to.
    func project(at path: String?) -> Project? {
        path.flatMap { MachinePolicy.project(for: $0, in: projects) }
    }

    /// The machine the project opens launches with ("mac" for this Mac), when
    /// it names one and still allows it.
    func projectDefault(projectPath: String?) -> String? {
        MachinePolicy.effectiveDefault(for: project(at: projectPath))
    }

    /// The machine the card sits on (or the master that owns it) when its
    /// project no longer allows it. The card is not moved by itself: the
    /// dialog says so and the user picks an allowed machine.
    func disallowedCardMachine(projectPath: String?) -> String? {
        let policyProject = project(at: projectPath)
        return [cardMachine, ownerMachine].compactMap { $0 }
            .first { !MachinePolicy.isAllowed(machine: $0, for: policyProject) }
    }

    /// Machines that run a master of their own.
    var masterMachines: [MachineChoice] { machines.filter { $0.master != nil } }

    /// `machines`, plus the complete ssh machines it does not list yet.
    var allMachines: [MachineChoice] {
        var out = machines
        for ssh in sshMachines where !out.contains(where: { $0.name == ssh.name }) {
            out.append(MachineChoice(name: ssh.name, sshMachine: ssh))
        }
        return out
    }

    /// Always-on machines reached over ssh.
    var sshMachines: [SshMachine] {
        (boxd?.sshMachines ?? []).filter(\.isComplete)
    }

    /// Whether a project path can run remotely at all in the active mode.
    func canRunRemotely(projectPath: String?) -> Bool {
        switch mode {
        case .ssh:
            return boxd != nil && (!sshMachines.isEmpty || cardMachine != nil || !masterMachines.isEmpty)
        case .boxd:
            return boxd != nil && (boxdAvailable || cardMachine != nil || !masterMachines.isEmpty)
        case .mutagen:
            guard let mutagen, let projectPath else { return false }
            return projectPath.hasPrefix(mutagen.localPath)
        }
    }

    /// Per-project default of the "run remotely" toggle. The ssh and boxd
    /// modes share it: both run the card on a machine.
    static func defaultRunRemotely(mode: RemoteMode, projectPath: String) -> Bool {
        switch mode {
        case .ssh, .boxd:
            return UserDefaults.standard.object(forKey: "runOnBoxd_\(projectPath)") as? Bool ?? false
        case .mutagen:
            return UserDefaults.standard.object(forKey: "runRemotely_\(projectPath)") as? Bool ?? true
        }
    }

    /// State of the "run remotely" box when a dialog opens. The last run of
    /// the card wins, then the machine of the card, then the project.
    static func initialRunRemotely(
        lastRunRemote: Bool?, cardMachine: String?, ownerMachine: String? = nil, mode: RemoteMode, projectPath: String,
        projectDefault: String? = nil
    ) -> Bool {
        if ownerMachine != nil { return true }
        if let lastRunRemote { return lastRunRemote }
        if cardMachine != nil { return true }
        // The default machine of the project decides before the remembered toggle.
        if let projectDefault { return MachinePolicy.key(projectDefault) != MachinePolicy.localMachine }
        return defaultRunRemotely(mode: mode, projectPath: projectPath)
    }

    /// Machine picked last time for a project, when the pick was a machine
    /// that already exists (an ssh machine or a named boxd machine).
    static func defaultMachineChoice(projectPath: String) -> BoxdMachineChoice {
        guard let name = UserDefaults.standard.string(forKey: "runOnMachine_\(projectPath)"), !name.isEmpty else {
            return .newMachine
        }
        return .existing(name)
    }

    static func rememberMachineChoice(_ choice: BoxdMachineChoice, projectPath: String) {
        UserDefaults.standard.set(choice.machineName ?? "", forKey: "runOnMachine_\(projectPath)")
    }

    /// The machine a dialog opens with: the machine of the card, then the
    /// default machine of the project, then the last pick for the project,
    /// each while the project allows it and it is offered, then the first
    /// allowed ssh machine in the ssh mode (or without the boxd CLI), else a
    /// new boxd machine. A last pick the project no longer allows is dropped.
    func initialMachineChoice(projectPath: String) -> BoxdMachineChoice {
        if let ownerMachine { return .existing(ownerMachine) }
        if let cardMachine { return .existing(cardMachine) }
        let remembered = Self.defaultMachineChoice(projectPath: projectPath)
        let policyProject = project(at: projectPath)
        let offered = RunTargetOption.options(for: self, projectPath: projectPath).map(\.target)
        let offeredMachines = offered.compactMap { target -> String? in
            if case .machine(let choice) = target { return choice.machineName }
            return nil
        }
        if let name = MachinePolicy.initialMachine(for: policyProject, remembered: remembered.machineName, offered: offeredMachines) {
            return .existing(name)
        }
        if remembered == .newMachine, offered.contains(.machine(.newMachine)) { return .newMachine }
        if mode == .ssh, let first = offeredMachines.first { return .existing(first) }
        if !boxdAvailable,
           let first = (sshMachines.map(\.name) + masterMachines.map(\.name))
               .first(where: { MachinePolicy.isAllowed(machine: $0, for: policyProject) }) {
            return .existing(first)
        }
        if offered.contains(.machine(.newMachine)) { return .newMachine }
        return offeredMachines.first.map { .existing($0) } ?? .newMachine
    }

    /// Where a launch from the remote API runs. `machine` is "mac", the
    /// name of a machine, or nil for the defaults a dialog would open with.
    static func remoteMachineChoice(
        _ machine: String?, options: RemoteLaunchOptions, projectPath: String
    ) -> (runRemotely: Bool, machine: BoxdMachineChoice?) {
        let canRun = options.canRunRemotely(projectPath: projectPath)
        if let machine, !machine.isEmpty {
            if machine.lowercased() == "mac" || !canRun { return (false, nil) }
            return (true, options.mode.runsOnMachines ? .existing(machine) : nil)
        }
        // No machine asked for: the default machine of the project, "mac"
        // meaning this Mac.
        if let preferred = options.projectDefault(projectPath: projectPath) {
            if MachinePolicy.key(preferred) == MachinePolicy.localMachine || !canRun { return (false, nil) }
            return (true, options.mode.runsOnMachines ? .existing(preferred) : nil)
        }
        let remote = canRun && defaultRunRemotely(mode: options.mode, projectPath: projectPath)
        guard remote else { return (false, nil) }
        return (true, options.mode.runsOnMachines ? options.initialMachineChoice(projectPath: projectPath) : nil)
    }

    static func rememberRunRemotely(_ value: Bool, mode: RemoteMode, projectPath: String) {
        switch mode {
        case .ssh, .boxd:
            UserDefaults.standard.set(value, forKey: "runOnBoxd_\(projectPath)")
        case .mutagen:
            UserDefaults.standard.set(value, forKey: "runRemotely_\(projectPath)")
        }
    }
}

/// Where a launch runs: this Mac or one of the machines.
enum RunTarget: Hashable {
    case mac
    case machine(BoxdMachineChoice)
}

/// One entry of the "Run on" picker.
struct RunTargetOption: Identifiable, Equatable {
    let target: RunTarget
    let label: String
    /// Name of the ssh machine behind the option, for its reachability.
    var sshMachine: String?
    var id: RunTarget { target }

    /// The entries in order: this Mac, then the machines of the mode. The
    /// ssh mode offers the ssh machines with whether they answer; the boxd
    /// mode offers the machine of the card, a new machine and the other
    /// machines of the org. A card on a machine the mode does not list
    /// still gets its machine offered, last.
    /// Only the targets the project of `projectPath` allows are listed.
    static func options(
        for remote: RemoteLaunchOptions, reachability: [String: Bool] = [:], projectPath: String? = nil
    ) -> [RunTargetOption] {
        let project = remote.project(at: projectPath)
        return allOptions(for: remote, reachability: reachability).filter { option in
            switch option.target {
            case .mac:
                MachinePolicy.isAllowed(machine: MachinePolicy.localMachine, for: project)
            case .machine(let choice):
                // A machine that does not exist yet is for projects without a list.
                MachinePolicy.isAllowed(machine: choice.machineName, for: project)
            }
        }
    }

    private static func allOptions(for remote: RemoteLaunchOptions, reachability: [String: Bool]) -> [RunTargetOption] {
        var options = [RunTargetOption(target: .mac, label: "This Mac")]
        let sshNames = Set(remote.sshMachines.map(\.name))
        switch remote.mode {
        case .ssh:
            // One entry per machine: an ssh machine that runs a master of its
            // own is that master, and a paired master without ssh is listed too.
            for machine in remote.allMachines {
                let state: String
                if machine.master != nil {
                    state = machine.masterOnline ? "online" : "offline"
                } else {
                    switch reachability[machine.name] {
                    case .some(true): state = "online"
                    case .some(false): state = "offline"
                    case .none: state = "checking"
                    }
                }
                options.append(RunTargetOption(
                    target: .machine(.existing(machine.name)),
                    label: "\(machine.name) (\(state))",
                    sshMachine: machine.master == nil ? machine.sshMachine?.name : nil))
            }
        case .boxd:
            for machine in remote.masterMachines {
                options.append(RunTargetOption(
                    target: .machine(.existing(machine.name)),
                    label: "\(machine.name) (\(machine.masterOnline ? "online" : "offline"))"))
            }
            guard remote.boxdAvailable else { break }
            let masterNames = Set(remote.masterMachines.map(\.name))
            if let machine = remote.cardMachine, !sshNames.contains(machine), !masterNames.contains(machine) {
                var label = "boxd: \(machine)"
                if let state = remote.cardMachineState { label += " (\(state.label))" }
                options.append(RunTargetOption(target: .machine(.existing(machine)), label: label))
            }
            let snapshot = remote.boxd?.snapshotName ?? BoxdSettings.defaultSnapshotName
            options.append(RunTargetOption(target: .machine(.newMachine), label: "boxd: new machine from snapshot \(snapshot)"))
            for name in remote.availableMachines where name != remote.cardMachine && !sshNames.contains(name) && !masterNames.contains(name) {
                options.append(RunTargetOption(target: .machine(.existing(name)), label: "boxd: \(name)"))
            }
        case .mutagen:
            break
        }
        if let machine = remote.cardMachine, !options.contains(where: { $0.target == .machine(.existing(machine)) }) {
            var label = machine
            if let state = remote.cardMachineState { label += " (\(state.label))" }
            options.append(RunTargetOption(target: .machine(.existing(machine)), label: label))
        }
        return options
    }
}
