import SwiftUI

struct NewTaskSheet: View {
    let planStore: PlanStore
    let onCreated: () -> Void

    @State private var title = ""
    @State private var includeDueDate = false
    @State private var dueDate = Date()
    @State private var selectedProjectID: String = ""
    @State private var isSaving = false

    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Task name", text: $title)
                        .accessibilityIdentifier("new-task-title-field")
                }

                Section {
                    Toggle("Add due date", isOn: $includeDueDate)
                        .tint(CookieColor.switchOn)

                    if includeDueDate {
                        DatePicker("Due", selection: $dueDate, displayedComponents: .date)
                    }

                    if !planStore.leafProjects.isEmpty {
                        Picker("Project", selection: $selectedProjectID) {
                            Text("None").tag("")
                            ForEach(planStore.leafProjects) { project in
                                Text(project.name).tag(project.id)
                            }
                        }
                    }
                }
            }
            .scrollContentBackground(.hidden)
            .background(CookieColor.page.ignoresSafeArea())
            .navigationTitle("New task")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button {
                        dismiss()
                    } label: {
                        Image(systemName: "xmark")
                            .accessibilityLabel("Close")
                    }
                }

                ToolbarItem(placement: .confirmationAction) {
                    Button("Add") {
                        Task {
                            isSaving = true
                            let saved = await planStore.createTask(
                                title: title,
                                projectID: selectedProjectID.isEmpty ? nil : selectedProjectID,
                                dueDate: includeDueDate ? dueDate : nil,
                                dueTime: nil
                            )
                            isSaving = false
                            if saved {
                                onCreated()
                                dismiss()
                            }
                        }
                    }
                    .disabled(title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || isSaving)
                    .accessibilityIdentifier("new-task-save-button")
                }
            }
        }
    }
}
