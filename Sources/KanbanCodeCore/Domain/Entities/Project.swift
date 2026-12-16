import Foundation

/// A configured project (repository) that Kanban tracks.
public struct Project: Identifiable, Codable, Sendable, Equatable {
    public var id: String { path }
    public let path: String // Project directory (where Claude runs)
    public var name: String // Display name
    public var repoRoot: String? // Git repo root if different from path
    public var visible: Bool
    public var githubFilter: String? // Per-project gh filter, nil = inherit global default
    public var promptTemplate: String? // Per-project template, nil = inherit global
    public var githubIssuePromptTemplate: String? // Per-project issue template, nil = inherit global
    /// Machines a card of this project may run on: "mac" for this master, else
    /// the name of a machine (any case). Nil means unrestricted and exists so
    /// a settings.json written before this field decodes unchanged; the first
    /// machine-policy edit turns it into an explicit list (see `MachinePolicy`).
    public var allowedMachines: [String]?
    /// The machine a launch opens with. Only used while the project allows it.
    public var defaultMachine: String?

    public init(
        path: String,
        name: String? = nil,
        repoRoot: String? = nil,
        visible: Bool = true,
        githubFilter: String? = nil,
        promptTemplate: String? = nil,
        githubIssuePromptTemplate: String? = nil,
        allowedMachines: [String]? = nil,
        defaultMachine: String? = nil
    ) {
        self.path = path
        self.name = name ?? (path as NSString).lastPathComponent
        self.repoRoot = repoRoot
        self.visible = visible
        self.githubFilter = githubFilter
        self.promptTemplate = promptTemplate
        self.githubIssuePromptTemplate = githubIssuePromptTemplate
        self.allowedMachines = allowedMachines
        self.defaultMachine = defaultMachine
    }

    /// The effective git repository root (repoRoot if set, otherwise path).
    public var effectiveRepoRoot: String {
        repoRoot ?? path
    }
}
