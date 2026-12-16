import Foundation

/// Which machines a project may run on. The rule lives here and nowhere
/// else: every launch, resume, move and dialog asks this type.
///
/// A project lists its machines in `Project.allowedMachines`: "mac" is this
/// master, any other entry the name of a machine. Names compare without case
/// or surrounding blanks. A nil list means unrestricted; it only exists so a
/// settings file written before the policy decodes unchanged. Every edit of
/// the policy turns nil lists into explicit ones first (`materialized`), so a
/// machine added later never reaches a project by itself.
public enum MachinePolicy {
    /// The token of this master.
    public static let localMachine = "mac"

    /// How two machine names are compared.
    public static func key(_ name: String) -> String {
        name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }

    // MARK: - Reading the policy

    /// Whether a card of `project` may run on `machine`. A nil machine is one
    /// that does not exist yet (a new boxd machine), which only a project
    /// without a list may use. A project that is not configured has no policy.
    public static func isAllowed(machine: String?, for project: Project?) -> Bool {
        guard let project, let allowed = project.allowedMachines else { return true }
        guard let machine else { return false }
        let wanted = key(machine)
        guard !wanted.isEmpty else { return false }
        return allowed.contains { key($0) == wanted }
    }

    /// The machine a launch opens with: the default of the project while the
    /// project still allows it, else the one machine of a list with only one.
    public static func effectiveDefault(for project: Project?) -> String? {
        guard let project else { return nil }
        if let chosen = project.defaultMachine, !key(chosen).isEmpty,
           isAllowed(machine: chosen, for: project) {
            return chosen.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        if let allowed = project.allowedMachines {
            let names = distinct(allowed)
            if names.count == 1 { return names[0] }
        }
        return nil
    }

    /// The machine a dialog opens with among `offered`: the project default,
    /// then the pick remembered from the last launch, each only while the
    /// project allows it and the dialog offers it. A remembered pick the
    /// project no longer allows is dropped.
    public static func initialMachine(for project: Project?, remembered: String?, offered: [String]) -> String? {
        func usable(_ name: String?) -> String? {
            guard let name, isAllowed(machine: name, for: project) else { return nil }
            return offered.first { key($0) == key(name) }
        }
        return usable(effectiveDefault(for: project)) ?? usable(remembered)
    }

    /// The configured project a path belongs to: the project at that path,
    /// else the closest project above it (a worktree lives under its project).
    public static func project(for path: String, in projects: [Project]) -> Project? {
        func trimmed(_ value: String) -> String {
            var out = value
            while out.count > 1, out.hasSuffix("/") { out.removeLast() }
            return out
        }
        let target = trimmed(path)
        if let exact = projects.first(where: { trimmed($0.path) == target }) { return exact }
        return projects
            .filter { target.hasPrefix(trimmed($0.path) + "/") }
            .max { trimmed($0.path).count < trimmed($1.path).count }
    }

    /// What the user reads when a launch is refused.
    public static func refusalMessage(machine: String?, project: Project?) -> String {
        let place = machine.map { key($0) == localMachine ? "this Mac" : $0 } ?? "a new machine"
        let name = project?.name ?? "This project"
        return "\(name) is not allowed to run on \(place). Change the allowed machines in the project settings."
    }

    // MARK: - Editing the policy

    /// `names` without blanks or repeats; the first spelling of a name wins.
    public static func distinct(_ names: [String]) -> [String] {
        var seen = Set<String>()
        var out: [String] = []
        for name in names {
            let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty, seen.insert(key(trimmed)).inserted else { continue }
            out.append(trimmed)
        }
        return out
    }

    /// Every project without a list gets one: this Mac and the machines it
    /// could use before the change. Projects with a list stay as they are.
    public static func materialized(_ projects: [Project], knownMachines: [String]) -> [Project] {
        let explicit = distinct([localMachine] + knownMachines)
        return projects.map { original in
            var updated = original
            if updated.allowedMachines == nil { updated.allowedMachines = explicit }
            return updated
        }
    }

    /// Allows or forbids `machine` for the projects at `projectPaths`.
    /// Forbidding the default machine of a project clears the default.
    public static func settingAccess(
        _ projects: [Project], machine: String, projectPaths: Set<String>, allowed: Bool
    ) -> [Project] {
        let name = machine.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return projects }
        return projects.map { original in
            guard projectPaths.contains(original.path) else { return original }
            var updated = original
            var list = original.allowedMachines ?? []
            let present = list.contains { key($0) == key(name) }
            if allowed {
                if !present { list.append(name) }
            } else {
                list.removeAll { key($0) == key(name) }
                if let chosen = original.defaultMachine, key(chosen) == key(name) { updated.defaultMachine = nil }
            }
            updated.allowedMachines = list
            return updated
        }
    }

    /// Sets the default machine of one project.
    public static func settingDefault(_ projects: [Project], projectPath: String, machine: String?) -> [Project] {
        projects.map { original in
            guard original.path == projectPath else { return original }
            var updated = original
            let name = machine?.trimmingCharacters(in: .whitespacesAndNewlines)
            updated.defaultMachine = (name?.isEmpty == false) ? name : nil
            return updated
        }
    }

    /// A machine got a new name: its entries follow in every list.
    public static func renaming(_ projects: [Project], from old: String, to new: String) -> [Project] {
        let name = new.trimmingCharacters(in: .whitespacesAndNewlines)
        return projects.map { original in
            var updated = original
            if let list = original.allowedMachines, list.contains(where: { key($0) == key(old) }) {
                // A blank name stays in the list while the user types the
                // next one, so the entries find their way to the final name.
                let renamed = list.map { key($0) == key(old) ? name : $0 }
                var seen = Set<String>()
                updated.allowedMachines = renamed.filter { seen.insert(key($0)).inserted }
            }
            if let chosen = original.defaultMachine, key(chosen) == key(old) {
                updated.defaultMachine = name
            }
            return updated
        }
    }

    /// A machine is gone: its entries leave every list.
    public static func removing(_ projects: [Project], machine: String) -> [Project] {
        projects.map { original in
            var updated = original
            updated.allowedMachines?.removeAll { key($0) == key(machine) }
            if let chosen = original.defaultMachine, key(chosen) == key(machine) { updated.defaultMachine = nil }
            return updated
        }
    }

    /// Carries the lists along with an edit of the ssh machine names, in
    /// order. One machine that changed its name is a rename; anything else
    /// (a machine gone, two edits at once) removes the entries of the names
    /// that disappeared, so a machine never inherits the access of another.
    /// A machine that appears gets no entries.
    public static func applyingMachineListChange(
        _ projects: [Project], from old: [String], to new: [String]
    ) -> [Project] {
        if old.count == new.count {
            let changed = zip(old, new).filter { $0.0 != $0.1 }
            if changed.filter({ key($0.0) != key($0.1) }).count <= 1 {
                return changed.reduce(projects) { renaming($0, from: $1.0, to: $1.1) }
            }
        }
        let remaining = Set(new.map(key))
        return old.filter { !remaining.contains(key($0)) }
            .reduce(projects) { removing($0, machine: $1) }
    }
}

extension AppState {
    /// The machines a project could use now: this Mac and `machineChoices`.
    public var policyMachineNames: [String] {
        MachinePolicy.distinct([MachinePolicy.localMachine] + machineChoices.map(\.name))
    }

    /// The configured project at `path` (or the one it lives under).
    public func configuredProject(at path: String?) -> Project? {
        guard let path else { return nil }
        return MachinePolicy.project(for: path, in: configuredProjects)
    }

    /// Whether the project at `projectPath` allows `machine`. Both settings
    /// screens read this, so they cannot disagree. A path without a
    /// configured project has no policy.
    public func isMachineAllowed(_ machine: String, projectPath: String?) -> Bool {
        MachinePolicy.isAllowed(machine: machine, for: configuredProject(at: projectPath))
    }

    /// Applies an edit of the machine policy to `configuredProjects`: every
    /// project still without a list gets one first (see `MachinePolicy`).
    func editMachinePolicy(_ edit: ([Project]) -> [Project]) -> [Effect] {
        let before = configuredProjects
        let after = edit(MachinePolicy.materialized(before, knownMachines: policyMachineNames))
        guard after != before else { return [] }
        configuredProjects = after
        return [.persistMachinePolicy(projects: after, sshMachines: nil)]
    }
}
