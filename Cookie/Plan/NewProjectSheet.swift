import SwiftUI

struct NewProjectSheet: View {
    let planStore: PlanStore

    @State private var name = ""
    @State private var isSaving = false

    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Project name", text: $name)
                        .accessibilityIdentifier("new-project-name-field")
                }
            }
            .scrollContentBackground(.hidden)
            .background(CookieColor.page.ignoresSafeArea())
            .navigationTitle("New project")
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
                    Button("Create") {
                        Task {
                            isSaving = true
                            let created = await planStore.createProject(name: name, parentID: nil)
                            isSaving = false
                            if created {
                                dismiss()
                            }
                        }
                    }
                    .disabled(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || isSaving)
                    .accessibilityIdentifier("new-project-save-button")
                }
            }
        }
    }
}
