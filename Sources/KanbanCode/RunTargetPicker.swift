import SwiftUI
import KanbanCodeCore

/// The "Run on" row of the launch dialogs in the ssh and boxd modes: this
/// Mac, then the machines of the mode (see `RunTargetOption.options`).
struct RunTargetPicker: View {
    let remote: RemoteLaunchOptions
    /// The project of the launch: only the machines it allows are offered.
    var projectPath: String?
    @Binding var runRemotely: Bool
    @Binding var machineChoice: BoxdMachineChoice
    @State private var reachability: [String: Bool] = [:]

    private var options: [RunTargetOption] {
        RunTargetOption.options(for: remote, reachability: reachability, projectPath: projectPath)
    }

    var body: some View {
        Picker("Run on", selection: selection) {
            ForEach(options) { option in
                Text(option.label).tag(option.target)
            }
        }
        .font(.app(.callout))
        .task(id: remote.sshMachines) {
            await probe()
        }
        .onAppear { settleSelection() }
        .onChange(of: options.map(\.target)) { settleSelection() }
        if let machine = remote.disallowedCardMachine(projectPath: projectPath) {
            Label("This card is on \(machine), which the project no longer allows. Pick an allowed machine to move it.",
                  systemImage: "exclamationmark.triangle")
                .font(.app(.caption2))
                .foregroundStyle(.orange)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.leading, 20)
        } else if options.isEmpty {
            Label("The project does not allow any machine. Change it in the project settings.",
                  systemImage: "exclamationmark.triangle")
                .font(.app(.caption2))
                .foregroundStyle(.orange)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.leading, 20)
        }
        if runRemotely, let name = machineChoice.machineName,
           remote.masterMachines.contains(where: { $0.name == name }) {
            Label("\(name) runs Kanban Code itself: the card moves there and keeps going while this Mac is off.",
                  systemImage: "info.circle")
                .font(.app(.caption2))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.leading, 20)
        }
    }

    /// A selection the project does not allow moves to the first allowed
    /// target. The machine a card already sits on is left alone: moving it
    /// is the user's call, and the launch is refused until they make it.
    private func settleSelection() {
        let offered = options
        guard let first = offered.first else { return }
        let current: RunTarget = runRemotely ? .machine(machineChoice) : .mac
        if offered.contains(where: { $0.target == current }) { return }
        if runRemotely, let name = machineChoice.machineName,
           name == remote.cardMachine || name == remote.ownerMachine { return }
        switch first.target {
        case .mac:
            runRemotely = false
        case .machine(let choice):
            machineChoice = choice
            runRemotely = true
        }
    }

    private var selection: Binding<RunTarget> {
        Binding(
            get: { runRemotely ? .machine(machineChoice) : .mac },
            set: { target in
                switch target {
                case .mac:
                    runRemotely = false
                case .machine(let choice):
                    machineChoice = choice
                    runRemotely = true
                }
            }
        )
    }

    private func probe() async {
        guard remote.mode == .ssh else { return }
        await withTaskGroup(of: (String, Bool).self) { group in
            for machine in remote.sshMachines where !remote.masterMachines.contains(where: { $0.name == machine.name }) {
                group.addTask { (machine.name, await SshHostPort.isReachable(target: machine.target)) }
            }
            for await (name, reachable) in group {
                reachability[name] = reachable
            }
        }
    }
}
