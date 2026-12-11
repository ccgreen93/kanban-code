import Foundation

/// Where a launch, a resume or a move puts a card.
enum MachineTarget: Equatable {
    /// This master.
    case local
    /// A machine, by the name the caller used.
    case machine(String)
    /// A boxd machine that does not exist yet.
    case newMachine
}

/// A launch the machine policy of the project refuses.
enum MachinePolicyError: LocalizedError {
    case refused(String)

    var errorDescription: String? {
        switch self {
        case .refused(let message): message
        }
    }
}

// MARK: - Machine policy

extension MasterEngine {
    /// The name a project lists for the machine `target` names: "mac" for
    /// this master, the name of the machine choice for an ssh machine or the
    /// peer master on it (named by its name or its id), else `target`.
    func policyMachine(_ target: String) -> String {
        let trimmed = target.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return trimmed }
        if isLocalMachine(trimmed) { return MachinePolicy.localMachine }
        let lower = trimmed.lowercased()
        let choice = store.state.machineChoices.first {
            $0.name.lowercased() == lower || $0.master?.id == trimmed || $0.master?.name.lowercased() == lower
        }
        return choice?.name ?? trimmed
    }

    /// The machine of `target` as `MachinePolicy` names it; nil for a machine
    /// that does not exist yet.
    func policyName(for target: MachineTarget) -> String? {
        switch target {
        case .local: MachinePolicy.localMachine
        case .machine(let name): policyMachine(name)
        case .newMachine: nil
        }
    }

    /// Why a card of `projectPath` may not go to `target`; nil when it may.
    /// `projects` defaults to the projects of the board.
    func machineRefusal(projectPath: String?, target: MachineTarget, projects: [Project]? = nil) -> String? {
        guard let projectPath,
              let project = MachinePolicy.project(for: projectPath, in: projects ?? store.state.configuredProjects)
        else { return nil }
        let machine = policyName(for: target)
        guard !MachinePolicy.isAllowed(machine: machine, for: project) else { return nil }
        return MachinePolicy.refusalMessage(machine: machine, project: project)
    }

    /// Refuses the launch of a card the policy keeps off `target`: logs it and
    /// shows the reason on the card. Returns the reason, nil when it may go.
    @discardableResult
    func refuseMachine(cardId: String, projectPath: String?, target: MachineTarget) -> String? {
        guard let message = machineRefusal(projectPath: projectPath, target: target) else { return nil }
        KanbanCodeLog.warn("machine-policy", "Refused card=\(cardId.prefix(12)) on \(policyName(for: target) ?? "a new machine"): \(message)")
        store.dispatch(.cardStartReported(cardId: cardId, report: .failed(message)))
        return message
    }

    /// Where a launch or resume with these arguments runs, following the
    /// branches `launch` and `resume` take: a peer master, a machine this
    /// master drives, the mutagen host, else here.
    func launchTarget(runRemotely: Bool, machineChoice: BoxdMachineChoice?, currentMachine: String?, projectPath: String) -> MachineTarget {
        guard runRemotely else { return .local }
        let name = machineChoice?.machineName ?? (machineChoice == nil ? currentMachine : nil)
        if let name, peerMachine(named: name) != nil { return .machine(name) }
        if store.state.remoteMode.runsOnMachines, boxdSupervisor != nil {
            return name.map { .machine($0) } ?? .newMachine
        }
        if let remote = store.state.globalRemoteSettings, projectPath.hasPrefix(remote.localPath) {
            return .machine(remote.host)
        }
        return .local
    }

    /// Where `launchRemoteCard` puts a card that never ran. `machine` is
    /// "mac", a machine name, or nil for the defaults of the project.
    func remoteLaunchTarget(projectPath: String, machine: String?) -> MachineTarget {
        let requested = machine?.trimmingCharacters(in: .whitespacesAndNewlines)
        let named = (requested?.isEmpty == false) ? requested : nil
        if let named, !isLocalMachine(named), peerMachine(named: named) != nil { return .machine(named) }
        let choice = platform.remoteMachineChoice(named.map { isLocalMachine($0) ? "mac" : $0 }, projectPath)
        return launchTarget(runRemotely: choice.runRemotely, machineChoice: choice.machine, currentMachine: nil, projectPath: projectPath)
    }

    /// Why a launch from the remote API may not run, checked before its card
    /// exists. Nil when it may, or when it only creates the card.
    public func remoteLaunchRefusal(_ request: RemoteLaunchRequest) -> String? {
        guard request.launch else { return nil }
        return machineRefusal(
            projectPath: request.projectPath,
            target: remoteLaunchTarget(projectPath: request.projectPath, machine: request.machine))
    }
}
