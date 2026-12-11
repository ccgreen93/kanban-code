import SwiftUI
import KanbanCodeCore

// Two views of one setting: which machines each project may run on. The
// project sheet lists machines for one project and the ssh machine editor
// lists projects for one machine. Neither keeps a copy of the list: both
// read `AppState.configuredProjects` and change it with a store action, so a
// change on one screen shows on the other at once.

/// How a machine is named in a checklist.
private func machineLabel(_ name: String) -> String {
    MachinePolicy.key(name) == MachinePolicy.localMachine ? "This Mac" : name
}

/// The machines of the project sheet: a checklist for the machines the
/// project may run on, and the machine a launch opens with.
struct ProjectMachinesSection: View {
    let projectPath: String

    private var store: BoardStore { AppComposition.shared.store }

    var body: some View {
        let state = store.state
        Section("Machines") {
            if let project = state.configuredProjects.first(where: { $0.path == projectPath }) {
                let names = machineNames(for: project, state: state)
                Text("Cards of this project only run on the machines ticked here. A launch to any other machine is refused.")
                    .font(.caption)
                    .foregroundStyle(.tertiary)
                    .fixedSize(horizontal: false, vertical: true)
                ForEach(names, id: \.self) { name in
                    Toggle(machineLabel(name), isOn: access(name))
                }
                if project.allowedMachines == nil {
                    Text("No machine is ticked on purpose yet: every machine is allowed until you change this list.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Picker("Default machine", selection: defaultSelection(names: names)) {
                    Text("None").tag(String?.none)
                    ForEach(names.filter { MachinePolicy.isAllowed(machine: $0, for: project) }, id: \.self) { name in
                        Text(machineLabel(name)).tag(Optional(name))
                    }
                }
            } else {
                Text("Save the project first, then choose its machines.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }

    /// This Mac, the machines that exist, and the entries the project lists
    /// for machines that are gone, so they can still be unticked.
    private func machineNames(for project: Project, state: AppState) -> [String] {
        MachinePolicy.distinct(state.policyMachineNames + (project.allowedMachines ?? []))
    }

    private func access(_ name: String) -> Binding<Bool> {
        Binding(
            get: { store.state.isMachineAllowed(name, projectPath: projectPath) },
            set: { store.dispatch(.setProjectMachineAccess(projectPath: projectPath, machine: name, allowed: $0)) }
        )
    }

    private func defaultSelection(names: [String]) -> Binding<String?> {
        Binding(
            get: {
                let project = store.state.configuredProjects.first { $0.path == projectPath }
                guard let chosen = project?.defaultMachine,
                      MachinePolicy.isAllowed(machine: chosen, for: project) else { return nil }
                return names.first { MachinePolicy.key($0) == MachinePolicy.key(chosen) }
            },
            set: { store.dispatch(.setProjectDefaultMachine(projectPath: projectPath, machine: $0)) }
        )
    }
}

/// The projects of one ssh machine in the machine editor: a checklist of the
/// projects that may run there, with Select all and Select none.
struct MachineProjectsChecklist: View {
    let machineName: String

    private var store: BoardStore { AppComposition.shared.store }
    private var machine: String { machineName.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        let state = store.state
        let projects = state.configuredProjects
        if !machine.isEmpty {
            let ticked = projects.filter { state.isMachineAllowed(machine, projectPath: $0.path) }.count
            DisclosureGroup("Projects (\(ticked) of \(projects.count))") {
                if projects.isEmpty {
                    Text("No projects yet. Add them in Settings > Projects.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                } else {
                    HStack {
                        Button("Select all") { setAll(projects, allowed: true) }
                        Button("Select none") { setAll(projects, allowed: false) }
                        Spacer()
                    }
                    .controlSize(.small)
                    ForEach(projects) { project in
                        Toggle(project.name, isOn: access(project.path))
                    }
                }
            }
            .font(.caption)
        }
    }

    private func access(_ projectPath: String) -> Binding<Bool> {
        Binding(
            get: { store.state.isMachineAllowed(machine, projectPath: projectPath) },
            set: { store.dispatch(.setProjectMachineAccess(projectPath: projectPath, machine: machine, allowed: $0)) }
        )
    }

    private func setAll(_ projects: [Project], allowed: Bool) {
        store.dispatch(.setMachineProjectAccess(machine: machine, projectPaths: projects.map(\.path), allowed: allowed))
    }
}
