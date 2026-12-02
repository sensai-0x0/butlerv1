import ButlerCore
import SwiftUI

/// Studio section where a recording (or a blank draft) becomes a validated workflow, step by step.
/// Every executable step names an allow-listed tool and a purpose; saving never runs anything.
struct ActiveReflectionView: View {
    @ObservedObject var viewModel: ButlerConsoleViewModel

    private var tools: [ToolMetadata] {
        viewModel.registry.toolsByName.values.sorted { $0.name < $1.name }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: DesignTokens.Spacing.s5) {
            ButlerSectionHeader(
                title: "Active Reflection",
                subtitle: "Shape a recording into a workflow you can trust. Saving keeps a new version on this Mac and runs nothing."
            )
            editor
        }
    }

    private var editor: some View {
        HStack(alignment: .top, spacing: 14) {
            VStack(alignment: .leading, spacing: 10) {
                Text("Author every executable step explicitly. Saving never runs the workflow.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                HStack {
                    TextField("Workflow name", text: $viewModel.reflection.name)
                        .textFieldStyle(.roundedBorder)
                    Picker("Trigger", selection: $viewModel.reflection.trigger) {
                        Text("Manual").tag("manual")
                        Text("User intent").tag("user_intent")
                    }
                    .frame(width: 170)
                }

                VStack(spacing: 10) {
                        ForEach($viewModel.reflection.steps) { $step in
                            GroupBox {
                                VStack(alignment: .leading, spacing: 7) {
                                    HStack {
                                        TextField("Step ID", text: $step.id)
                                            .textFieldStyle(.roundedBorder)
                                            .frame(width: 130)
                                        Picker("Allow-listed tool", selection: $step.tool) {
                                            Text("Choose a tool…").tag("")
                                            ForEach(tools, id: \.name) { tool in
                                                Text(tool.name).tag(tool.name)
                                            }
                                        }
                                        .disabled(step.referenceOnly)
                                        Toggle("Reference only", isOn: $step.referenceOnly)
                                            .toggleStyle(.checkbox)
                                        Button("Remove") {
                                            viewModel.reflection.steps.removeAll { $0.id == step.id }
                                        }
                                    }
                                    if let source = step.sourceSummary {
                                        Text("Imported reference: \(source)")
                                            .font(.caption2)
                                            .foregroundStyle(.secondary)
                                    }
                                    TextField("Purpose (required)", text: $step.purpose)
                                        .textFieldStyle(.roundedBorder)
                                        .disabled(step.referenceOnly)
                                    HStack {
                                        TextField("Dependencies (comma-separated IDs)", text: $step.dependencies)
                                        TextField("Preconditions", text: $step.preconditions)
                                    }
                                    .textFieldStyle(.roundedBorder)
                                    .disabled(step.referenceOnly)
                                    HStack {
                                        TextField("Input names", text: $step.inputs)
                                        TextField("Output names", text: $step.outputs)
                                    }
                                    .textFieldStyle(.roundedBorder)
                                    .disabled(step.referenceOnly)
                                    if let metadata = viewModel.registry.metadata(for: step.tool), !step.referenceOnly {
                                        Text("\(metadata.description) · \(metadata.riskLevel.rawValue) · approval \(metadata.riskLevel == .read ? "not required" : "required")")
                                            .font(.caption2)
                                            .foregroundStyle(.secondary)
                                    }
                                }
                            }
                        }
                }

                HStack {
                    Button("Add tool step", action: viewModel.addReflectionStep)
                    Spacer()
                    Button("Validate / Preview", action: viewModel.previewActiveReflection)
                    Button("Save new version") {
                        Task { await viewModel.saveActiveReflection() }
                    }
                    .buttonStyle(.borderedProminent)
                }
            }

            VStack(alignment: .leading, spacing: 10) {
                if !viewModel.availableChromeDrafts.isEmpty {
                    GroupBox("Import Building recording") {
                        ScrollView {
                            VStack(alignment: .leading, spacing: 6) {
                                ForEach(viewModel.availableChromeDrafts) { recording in
                                    HStack {
                                        VStack(alignment: .leading) {
                                            Text(recording.name).font(.caption.bold())
                                            Text("\(recording.steps.count) structural steps").font(.caption2)
                                        }
                                        Spacer()
                                        Button("Import") { viewModel.importChromeDraft(recording) }
                                    }
                                }
                            }
                            .frame(maxHeight: 130)
                        }
                    }
                }

                GroupBox("Validated plan") {
                        VStack(alignment: .leading, spacing: 8) {
                            if let preview = viewModel.reflectionPreview {
                                Text("\(preview.name) · v\(preview.version)").font(.subheadline.bold())
                                Text("Trigger: \(preview.trigger) · Permissions: \(preview.requiredPermissions.joined(separator: ", "))")
                                    .font(.caption2)
                                ForEach(preview.steps) { step in
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text("\(step.stepID): \(step.tool)").font(.system(.caption, design: .monospaced).bold())
                                        Text(step.purpose).font(.caption)
                                        Text("Depends on: \(step.dependsOn.joined(separator: ", ")) · Approval: \(step.approvalRequired ? "required" : "not required")")
                                            .font(.caption2)
                                            .foregroundStyle(.secondary)
                                    }
                                }
                                Text("No step has been executed.").font(.caption.bold())
                            } else {
                                Text("Validate the draft to inspect its executable DAG, dependencies, permissions, and approval gates.")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            .frame(width: 290)
        }
        .onChange(of: viewModel.reflection) { _, _ in viewModel.reflectionPreview = nil }
    }
}
