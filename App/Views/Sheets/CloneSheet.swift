import SwiftUI

struct CloneSheet: View {
    let clone: (String) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var address = ""

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("https://github.com/owner/repository.git", text: $address)
                        .accessibilityLabel("Repository URL")
                        .keyboardType(.URL)
                        .textContentType(.URL)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                } header: {
                    Text("HTTPS URL")
                } footer: {
                    Text("The repository must allow anonymous cloning. Its downloaded branches will be available offline.")
                }
            }
            .navigationTitle("Clone Repository")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Clone") {
                        dismiss()
                        clone(address)
                    }
                    .disabled(address.allSatisfy(\.isWhitespace))
                }
            }
        }
        .presentationSizing(.form)
    }
}
