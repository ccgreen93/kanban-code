import SwiftUI
import KanbanCodeCore

/// Role, assistant, model and effort picked for a launch. The pickers below
/// are shared by the new task and launch dialogs, so a card started later
/// offers the same choices as one started at once.
struct LaunchChoices: Equatable {
    var role: String?
    var assistant: CodingAssistant
    var model: String?
    var effort: String?

    /// Tag of the "Custom..." model entry; the id is typed in a text field.
    static let customModel = "__custom__"

    /// The model a launch passes as `--model`, nil for the assistant default.
    static func resolvedModel(_ choice: String, custom: String) -> String? {
        let raw = choice == customModel ? custom : choice
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    /// The effort a launch passes as `--effort`, nil for the assistant default.
    static func resolvedEffort(_ choice: String, assistant: CodingAssistant) -> String? {
        assistant.effortLevels.contains(choice) ? choice : nil
    }

    /// Picker values for a stored model: an alias, or the custom entry with its id.
    static func modelChoice(for model: String?, assistant: CodingAssistant) -> (choice: String, custom: String) {
        guard let model, !model.isEmpty else { return ("", "") }
        return assistant.modelAliases.contains(model) ? (model, "") : (customModel, model)
    }
}

struct RolePicker: View {
    let library: RoleLibrary
    @Binding var choice: String

    var body: some View {
        let selected = library.role(named: choice)
        // One view, so a modifier on it (an onChange) applies once.
        VStack(alignment: .leading, spacing: 6) {
            Picker("Role", selection: $choice) {
                Text("None").tag("")
                ForEach(library.roles) { role in
                    Text(role.skill.map { "\(role.name) (\($0))" } ?? role.name).tag(role.name)
                }
            }
            .help(selected?.description ?? "Preset instructions, model and effort from ~/.kanban-code/roles")
            if let description = selected?.description {
                Text(description)
                    .font(.app(.caption))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

struct ModelEffortPickers: View {
    let assistant: CodingAssistant
    @Binding var model: String
    @Binding var customModel: String
    @Binding var effort: String

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 12) {
                Picker("Model", selection: $model) {
                    Text("Default").tag("")
                    ForEach(assistant.modelAliases, id: \.self) { alias in
                        Text(alias.capitalized).tag(alias)
                    }
                    Divider()
                    Text("Custom...").tag(LaunchChoices.customModel)
                }
                if assistant.supportsEffort {
                    Picker("Effort", selection: $effort) {
                        Text("Default").tag("")
                        ForEach(assistant.effortLevels, id: \.self) { level in
                            Text(level).tag(level)
                        }
                    }
                }
            }
            if model == LaunchChoices.customModel {
                TextField("Model id, e.g. claude-opus-5-5", text: $customModel)
                    .textFieldStyle(.roundedBorder)
                    .font(.app(.caption))
            }
        }
    }
}
