import SwiftUI
import KanbanCodeCore

/// Pre-launch confirmation dialog showing editable prompt, options, and editable command.
/// Also used for resume — shows the resume command with remote toggle.
struct LaunchConfirmationDialog: View {
    let cardId: String
    let projectPath: String
    let initialPrompt: String
    var worktreeName: String?
    let hasExistingWorktree: Bool
    let isGitRepo: Bool
    let hasRemoteConfig: Bool
    let remoteHost: String?
    /// Remote backend of this launch. When set it decides the remote row, and
    /// `hasRemoteConfig` / `remoteHost` are ignored.
    var remoteOptions: RemoteLaunchOptions?
    let isResume: Bool
    let sessionId: String?
    let assistant: CodingAssistant
    let initialServiceId: String?
    let modelOverride: String?
    let effortOverride: String?
    /// Shown above the command when the session runs outside Kanban.
    let externalSessionWarning: String?
    /// Assistants a launch may pick; the card's own is always offered.
    let enabledAssistants: [CodingAssistant]
    /// Stages of earlier roles, kept in the prompt when the role changes.
    let roleHistory: [RoleStage]
    @Binding var isPresented: Bool
    /// Boxd machine the user picked. Called just before `onLaunch` when the
    /// launch runs on boxd.
    var onMachineChoice: (BoxdMachineChoice) -> Void = { _ in }
    /// Asks the caller to remove the machine of this card. The caller confirms.
    var onRemoveMachine: (() -> Void)?
    var onLaunch: (String, Bool, String?, Bool, Bool, String?, [ImageAttachment], String?, LaunchChoices) -> Void = { _, _, _, _, _, _, _, _, _ in } // (editedPrompt, createWorktree, worktreeBranch, runRemotely, skipPermissions, commandOverride, images, apiServiceId, choices)

    private let settingsStore = SettingsStore()
    @State private var settings = Settings()
    @State private var apiServices: [APIService] = []
    @State private var selectedServiceId: String?
    @State private var prompt: String
    @State private var images: [ImageAttachment]
    @State private var command: String = ""
    @State private var commandEdited: Bool = false
    @State private var worktreeBranch: String = ""
    @State private var createWorktree: Bool
    @State private var runRemotely: Bool
    @State private var machineChoice: BoxdMachineChoice
    @AppStorage("dangerouslySkipPermissions") private var dangerouslySkipPermissions = true
    @State private var selectedAssistant: CodingAssistant
    /// Roles from `~/.kanban-code/roles/`, read when the dialog opens.
    @State private var roleLibrary = RoleLibrary()
    /// Picked role name, "" for none.
    @State private var roleChoice: String
    /// "" = assistant default, an alias, or `LaunchChoices.customModel`.
    @State private var modelChoice: String
    @State private var customModel: String
    /// "" = assistant default.
    @State private var effortChoice: String

    init(
        cardId: String,
        projectPath: String,
        initialPrompt: String,
        worktreeName: String? = nil,
        hasExistingWorktree: Bool = false,
        isGitRepo: Bool = false,
        hasRemoteConfig: Bool = false,
        remoteHost: String? = nil,
        remoteOptions: RemoteLaunchOptions? = nil,
        isResume: Bool = false,
        sessionId: String? = nil,
        promptImagePaths: [String] = [],
        assistant: CodingAssistant = .claude,
        initialServiceId: String? = nil,
        modelOverride: String? = nil,
        effortOverride: String? = nil,
        externalSessionWarning: String? = nil,
        enabledAssistants: [CodingAssistant] = [],
        role: String? = nil,
        roleHistory: [RoleStage] = [],
        isPresented: Binding<Bool>,
        onLaunch: @escaping (String, Bool, String?, Bool, Bool, String?, [ImageAttachment], String?, LaunchChoices) -> Void = { _, _, _, _, _, _, _, _, _ in },
        onMachineChoice: @escaping (BoxdMachineChoice) -> Void = { _ in },
        onRemoveMachine: (() -> Void)? = nil
    ) {
        self.cardId = cardId
        self.projectPath = projectPath
        self.initialPrompt = initialPrompt
        self.worktreeName = worktreeName
        self.hasExistingWorktree = hasExistingWorktree
        self.isGitRepo = isGitRepo
        self.hasRemoteConfig = hasRemoteConfig
        self.remoteHost = remoteHost
        self.remoteOptions = remoteOptions
        self.isResume = isResume
        self.sessionId = sessionId
        self.assistant = assistant
        self.initialServiceId = initialServiceId
        self.modelOverride = modelOverride
        self.effortOverride = effortOverride
        self.externalSessionWarning = externalSessionWarning
        self.enabledAssistants = enabledAssistants
        self.roleHistory = roleHistory
        self._isPresented = isPresented
        self.onMachineChoice = onMachineChoice
        self.onRemoveMachine = onRemoveMachine
        self.onLaunch = onLaunch
        self._selectedServiceId = State(initialValue: initialServiceId)
        self._selectedAssistant = State(initialValue: assistant)
        self._roleChoice = State(initialValue: role ?? "")
        let model = LaunchChoices.modelChoice(for: modelOverride, assistant: assistant)
        self._modelChoice = State(initialValue: model.choice)
        self._customModel = State(initialValue: model.custom)
        self._effortChoice = State(initialValue: effortOverride.flatMap { LaunchChoices.resolvedEffort($0, assistant: assistant) } ?? "")
        self._prompt = State(initialValue: initialPrompt)
        self._images = State(initialValue: promptImagePaths.compactMap { ImageAttachment.fromPath($0) })
        let mode = remoteOptions?.mode ?? .mutagen
        let cardMachine = remoteOptions?.cardMachine
        let remoteDefault = remoteOptions == nil
            ? (UserDefaults.standard.object(forKey: "runRemotely_\(projectPath)") as? Bool ?? true)
            : RemoteLaunchOptions.initialRunRemotely(
                lastRunRemote: remoteOptions?.lastRunRemote, cardMachine: cardMachine,
                ownerMachine: remoteOptions?.ownerMachine, mode: mode, projectPath: projectPath,
                projectDefault: remoteOptions?.projectDefault(projectPath: projectPath))
        self._runRemotely = State(initialValue: remoteDefault)
        self._machineChoice = State(initialValue: remoteOptions?.initialMachineChoice(projectPath: projectPath)
            ?? cardMachine.map { BoxdMachineChoice.existing($0) } ?? .newMachine)
        self._createWorktree = State(initialValue: UserDefaults.standard.object(forKey: "createWorktree_\(projectPath)") as? Bool ?? true)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    Text(isResume ? "Resume Session" : "Launch Session")
                        .font(.app(.title3))
                        .fontWeight(.semibold)

                    // Project path (read-only)
                    HStack(spacing: 6) {
                        Image(systemName: "folder")
                            .foregroundStyle(.secondary)
                        Text(projectPath)
                            .font(.app(.caption))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                    }

                    if isResume, let externalSessionWarning {
                        Label(externalSessionWarning, systemImage: "exclamationmark.triangle.fill")
                            .font(.app(.callout))
                            .foregroundStyle(.orange)
                            .fixedSize(horizontal: false, vertical: true)
                            .padding(10)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(Color.orange.opacity(0.1), in: RoundedRectangle(cornerRadius: 8))
                    }

                    if !isResume {
                        roleAndAssistantPickers
                    }

                    // API Service picker
                    let servicesForAssistant = apiServices.filter { $0.assistant == selectedAssistant }
                    if !servicesForAssistant.isEmpty {
                        Picker("API Service", selection: $selectedServiceId) {
                            Text("Default").tag(String?.none)
                            ForEach(servicesForAssistant) { service in
                                Text(service.name).tag(String?.some(service.id))
                            }
                        }
                        .onChange(of: selectedServiceId) {
                            if !commandEdited { command = commandPreview }
                        }
                    }

                    if !isResume {
                        modelAndEffortPickers
                    }

                    // Worktree name (if applicable, launch only)
                    if !isResume, let name = worktreeName {
                        HStack(spacing: 6) {
                            Image(systemName: "arrow.triangle.branch")
                                .foregroundStyle(.secondary)
                            Text(name)
                                .font(.app(.caption))
                                .foregroundStyle(.secondary)
                        }
                    }

                    // Session ID (resume only)
                    if isResume, let sid = sessionId {
                        HStack(spacing: 6) {
                            AssistantIcon(assistant: assistant)
                                .frame(width: CGFloat(14).scaled, height: CGFloat(14).scaled)
                                .opacity(0.5)
                            Text(sid)
                                .font(.app(.caption).monospaced())
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                                .truncationMode(.middle)
                        }
                    }

                    // Editable prompt (launch only)
                    if !isResume {
                        PromptSection(
                            text: $prompt,
                            images: $images,
                            minHeight: 120,
                            onSubmit: submitForm,
                            onEscape: { isPresented = false }
                        )
                    }

                    // Checkboxes
                    VStack(alignment: .leading, spacing: 6) {
                        if !isResume && !hasExistingWorktree && selectedAssistant.supportsWorktree {
                            Toggle("Create worktree", isOn: isGitRepo ? $createWorktree : .constant(false))
                                .font(.app(.callout))
                                .disabled(!isGitRepo)
                            if !isGitRepo {
                                Label("Not a git repository", systemImage: "info.circle")
                                    .font(.app(.caption2))
                                    .foregroundStyle(.secondary)
                                    .padding(.leading, 20)
                            }
                            if createWorktree && isGitRepo {
                                HStack {
                                    Text("Branch name")
                                        .font(.app(.callout))
                                        .foregroundStyle(.secondary)
                                    TextField("", text: $worktreeBranch, prompt: Text("Leave empty for a random name"))
                                        .textFieldStyle(.roundedBorder)
                                        .font(.app(.callout))
                                }
                                .padding(.leading, 20)
                            }
                        }

                        remoteSection

                        Toggle("Dangerously skip permissions", isOn: $dangerouslySkipPermissions)
                            .font(.app(.callout))
                    }

                    // Editable command
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Command")
                            .font(.app(.caption))
                            .foregroundStyle(.secondary)
                        if runsOnBoxd {
                            Text("on machine \(selectedMachineLabel)")
                                .font(.app(.caption2))
                                .foregroundStyle(.secondary)
                            if createWorktree && isGitRepo && selectedAssistant.supportsWorktree {
                                Text("The worktree is created on the machine and on this Mac, so the command has no --worktree flag.")
                                    .font(.app(.caption2))
                                    .foregroundStyle(.secondary)
                            }
                        }
                        CommandTextEditor(text: $command, onSubmit: submitForm, onEscape: { isPresented = false })
                            .font(.app(.caption).monospaced())
                            .frame(minHeight: 36, maxHeight: 80)
                            .padding(4)
                            .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 6))
                            .onChange(of: command) {
                                if command != commandPreview {
                                    commandEdited = true
                                }
                            }
                    }
                }
                .padding(20)
            }

            // Buttons pinned outside scroll area
            HStack {
                Spacer()
                Button("Cancel") {
                    isPresented = false
                }
                .keyboardShortcut(.cancelAction)

                Button(isResume ? "Resume" : "Launch", action: submitForm)
                .keyboardShortcut(.defaultAction)
                .disabled(!isResume && prompt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                .buttonStyle(.borderedProminent)
            }
            .padding(.horizontal, 20)
            .padding(.bottom, 16)
            .padding(.top, 8)
        }
        .frame(width: 500)
        .frame(maxHeight: 700)
        .onAppear {
            if !isResume {
                roleLibrary = RoleLibrary.load()
                // A role since removed from the library cannot be picked.
                if roleLibrary.role(named: roleChoice) == nil { roleChoice = "" }
            }
            command = commandPreview
        }
        .task { await reloadServices() }
        .onReceive(NotificationCenter.default.publisher(for: .kanbanCodeSettingsChanged)) { _ in
            Task { await reloadServices() }
        }
        .onChange(of: prompt) {
            if !commandEdited { command = commandPreview }
        }
        .onChange(of: runRemotely) {
            rememberRunRemotely()
            if !commandEdited { command = commandPreview }
        }
        .onChange(of: machineChoice) {
            if !commandEdited { command = commandPreview }
        }
        .onChange(of: createWorktree) {
            UserDefaults.standard.set(createWorktree, forKey: "createWorktree_\(projectPath)")
            if !commandEdited { command = commandPreview }
        }
        .onChange(of: worktreeBranch) {
            if !commandEdited { command = commandPreview }
        }
        .onChange(of: dangerouslySkipPermissions) {
            if !commandEdited { command = commandPreview }
        }
    }

    // MARK: - Role, assistant, model

    @ViewBuilder
    private var roleAndAssistantPickers: some View {
        if !roleLibrary.isEmpty {
            RolePicker(library: roleLibrary, choice: $roleChoice)
                .onChange(of: roleChoice) { applyRole() }
        }
        if assistantChoices.count > 1 {
            Picker("Assistant", selection: $selectedAssistant) {
                ForEach(assistantChoices, id: \.self) { assistant in
                    Text(assistant.displayName).tag(assistant)
                }
            }
        }
    }

    private var modelAndEffortPickers: some View {
        ModelEffortPickers(assistant: selectedAssistant, model: $modelChoice, customModel: $customModel, effort: $effortChoice)
            .onChange(of: selectedAssistant) {
                // Model aliases, effort levels and services belong to one assistant.
                if !selectedAssistant.modelAliases.contains(modelChoice), modelChoice != LaunchChoices.customModel {
                    modelChoice = ""
                }
                if !selectedAssistant.effortLevels.contains(effortChoice) { effortChoice = "" }
                selectedServiceId = settings.defaultAPIServiceIds[selectedAssistant.rawValue]
                if !commandEdited { command = commandPreview }
            }
            .onChange(of: modelChoice) {
                if !commandEdited { command = commandPreview }
            }
            .onChange(of: customModel) {
                if !commandEdited { command = commandPreview }
            }
            .onChange(of: effortChoice) {
                if !commandEdited { command = commandPreview }
            }
    }

    private var selectedRole: Role? { roleLibrary.role(named: roleChoice) }

    /// The enabled assistants, plus the card's own when it is not one.
    private var assistantChoices: [CodingAssistant] {
        enabledAssistants.contains(assistant) ? enabledAssistants : [assistant] + enabledAssistants
    }

    /// A picked role fills in its assistant, model and effort (they stay
    /// editable) and puts its instructions around the task in the prompt.
    /// No role leaves the bare task.
    private func applyRole() {
        guard let role = selectedRole else {
            prompt = PromptBuilder.unwrapRoleTask(prompt)
            return
        }
        if let assistant = role.assistant, assistantChoices.contains(assistant) {
            selectedAssistant = assistant
        }
        let model = LaunchChoices.modelChoice(for: role.model, assistant: selectedAssistant)
        modelChoice = model.choice
        if model.choice == LaunchChoices.customModel { customModel = model.custom }
        effortChoice = role.effort.flatMap { LaunchChoices.resolvedEffort($0, assistant: selectedAssistant) } ?? ""
        prompt = PromptBuilder.wrap(
            prompt.trimmingCharacters(in: .whitespacesAndNewlines),
            in: role,
            next: roleLibrary.transitions.next(after: role.name),
            history: roleHistory
        )
    }

    /// What the command runs with. A resume keeps the card's own values.
    private var choices: LaunchChoices {
        if isResume {
            return LaunchChoices(role: nil, assistant: assistant, model: modelOverride, effort: effortOverride)
        }
        return LaunchChoices(
            role: roleChoice.isEmpty ? nil : roleChoice,
            assistant: selectedAssistant,
            model: LaunchChoices.resolvedModel(modelChoice, custom: customModel),
            effort: LaunchChoices.resolvedEffort(effortChoice, assistant: selectedAssistant)
        )
    }

    // MARK: - Remote row

    @ViewBuilder
    private var remoteSection: some View {
        if remoteMode.runsOnMachines, canRunRemotely, let remoteOptions {
            RunTargetPicker(remote: remoteOptions, projectPath: projectPath, runRemotely: $runRemotely, machineChoice: $machineChoice)
        } else {
            Toggle(remoteToggleLabel, isOn: canRunRemotely ? $runRemotely : .constant(false))
                .font(.app(.callout))
                .disabled(!canRunRemotely)
        }

        if let hint = remoteHint {
            Label(hint, systemImage: "info.circle")
                .font(.app(.caption2))
                .foregroundStyle(.secondary)
                .padding(.leading, 20)
        }

        if isResume, let machine = remoteOptions?.cardMachine {
            Text("Machine \(machine): \(remoteOptions?.cardMachineState?.label ?? "unknown")")
                .font(.app(.caption2))
                .foregroundStyle(.secondary)
                .padding(.leading, 20)
            if !effectiveRunRemotely {
                Label("Continues locally from the mirrored transcript. The machine is kept.", systemImage: "info.circle")
                    .font(.app(.caption2))
                    .foregroundStyle(.secondary)
                    .padding(.leading, 20)
            }
        }

        if runsOnBoxd, let machine = remoteOptions?.cardMachine,
           remoteOptions?.boxd?.sshMachine(named: machine) == nil, let onRemoveMachine {
            Button("Remove machine", role: .destructive, action: onRemoveMachine)
                .controlSize(.small)
                .padding(.leading, 20)
        }
    }

    private var selectedMachineLabel: String {
        machineChoice.machineName ?? "new machine"
    }

    private var remoteToggleLabel: String {
        switch remoteMode {
        case .ssh: "Run on an ssh machine"
        case .boxd: "Run on boxd"
        case .mutagen: "Run remotely"
        }
    }

    private var remoteHint: String? {
        guard !canRunRemotely else { return nil }
        switch remoteMode {
        case .ssh:
            return "Add an ssh machine in Settings > Remote"
        case .boxd:
            if remoteOptions?.boxd == nil { return "Configure boxd in Settings > Remote" }
            return "Install the boxd CLI to run on boxd"
        case .mutagen:
            if remoteOptions?.mutagen != nil { return "Project not under remote sync path" }
            return "Configure remote execution in Settings > Remote"
        }
    }

    private func rememberRunRemotely() {
        // A card that already has a machine keeps the toggle on by itself, so
        // its value is not the project default.
        guard remoteOptions?.cardMachine == nil, remoteOptions?.ownerMachine == nil else { return }
        RemoteLaunchOptions.rememberRunRemotely(runRemotely, mode: remoteMode, projectPath: projectPath)
    }

    // MARK: - Actions

    private func reloadServices() async {
        let loaded = (try? await settingsStore.read()) ?? Settings()
        settings = loaded
        apiServices = loaded.apiServices
        // If the current selection still exists keep it; otherwise fall back to default.
        let currentStillValid = selectedServiceId.flatMap { id in
            apiServices.first { $0.id == id }
        } != nil
        if !currentStillValid {
            selectedServiceId = initialServiceId == nil
                ? loaded.defaultAPIServiceIds[selectedAssistant.rawValue]
                : nil
        }
        if !commandEdited { command = commandPreview }
    }

    private func submitForm() {
        if !isResume {
            guard !prompt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        }
        let override = commandEdited ? command : nil
        let branch = worktreeBranch.trimmingCharacters(in: .whitespacesAndNewlines)
        if runsOnBoxd {
            onMachineChoice(machineChoice)
            if remoteOptions?.cardMachine == nil, remoteOptions?.ownerMachine == nil {
                RemoteLaunchOptions.rememberMachineChoice(machineChoice, projectPath: projectPath)
            }
        }
        onLaunch(prompt, effectiveCreateWorktree, branch.isEmpty ? nil : branch, effectiveRunRemotely, dangerouslySkipPermissions, override, images, selectedServiceId, choices)
        isPresented = false
    }

    // MARK: - Computed

    private var remoteMode: RemoteMode {
        remoteOptions?.mode ?? .mutagen
    }

    private var canRunRemotely: Bool {
        remoteOptions?.canRunRemotely(projectPath: projectPath) ?? hasRemoteConfig
    }

    private var effectiveCreateWorktree: Bool {
        !isResume && !hasExistingWorktree && createWorktree && isGitRepo && selectedAssistant.supportsWorktree
    }

    private var effectiveRunRemotely: Bool {
        runRemotely && canRunRemotely
    }

    /// True when the session runs on a machine: an ssh machine or boxd.
    private var runsOnBoxd: Bool {
        remoteMode.runsOnMachines && effectiveRunRemotely
    }

    private var commandPreview: String {
        var parts: [String] = []

        if effectiveRunRemotely && remoteMode == .mutagen {
            parts.append("SHELL=~/.kanban-code/remote/zsh")
            if selectedAssistant.requiresRemotePathWrapper {
                parts.append("PATH=~/.kanban-code/remote:$PATH")
            }
        }

        let choices = self.choices
        let template = settings.commandTemplate(for: choices.assistant, remote: effectiveRunRemotely)
        let service = selectedServiceId.flatMap { id in apiServices.first { $0.id == id } }
        if isResume, let sid = sessionId {
            let resumeCmd = assistant.resumeCommand(
                sessionId: sid,
                skipPermissions: dangerouslySkipPermissions,
                service: service,
                modelOverride: choices.model,
                effortOverride: choices.effort
            )
            let templated = CodingAssistant.applyCommandTemplate(resumeCmd, template: template)
            parts.append("cd \(projectPath) && \(templated)")
        } else {
            let branch = worktreeBranch.trimmingCharacters(in: .whitespacesAndNewlines)
            let effectiveWorktreeName: String?
            // On boxd the app creates the worktree, so the command carries no
            // worktree flag.
            if effectiveCreateWorktree && !runsOnBoxd {
                effectiveWorktreeName = (worktreeName?.isEmpty == false) ? worktreeName : branch
            } else {
                effectiveWorktreeName = nil
            }
            let launchCmd = choices.assistant.launchCommand(
                skipPermissions: dangerouslySkipPermissions,
                worktreeName: effectiveWorktreeName,
                service: service,
                modelOverride: choices.model,
                effortOverride: choices.effort
            )
            parts.append(CodingAssistant.applyCommandTemplate(launchCmd, template: template))
        }

        return parts.joined(separator: " \\\n  ")
    }

    static func truncatePrompt(_ text: String, maxLength: Int) -> String {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let singleLine = trimmed.components(separatedBy: .newlines)
            .joined(separator: " ")
        if singleLine.count <= maxLength { return singleLine }
        return String(singleLine.prefix(maxLength)) + "..."
    }
}
