import SwiftUI

extension View {
    /// The questions and explanations that following a name can lead to.
    func readerDialogs(_ model: ReaderModel) -> some View {
        modifier(ReaderDialogs(model: model))
    }

    /// Shows an alert while `item` has a value, and clears it when the alert closes.
    func alert<Item, Actions: View, Message: View>(
        _ title: LocalizedStringKey, item: Binding<Item?>, @ViewBuilder actions: (Item) -> Actions,
        @ViewBuilder message: (Item) -> Message
    ) -> some View {
        let isPresented = Binding(get: { item.wrappedValue != nil }, set: { if !$0 { item.wrappedValue = nil } })
        return alert(title, isPresented: isPresented, presenting: item.wrappedValue, actions: actions, message: message)
    }
}

private struct ReaderDialogs: ViewModifier {
    @Bindable var model: ReaderModel

    func body(content: Content) -> some View {
        content
            .alert("BS Display Code", item: $model.errorMessage) { _ in
                Button("OK", role: .cancel) {}
            } message: { Text($0) }
            .alert("Decompile Libraries?", item: $model.waiver) { waiver in
                Button("I Accept") { Task { await model.answer(waiver, isAccepted: true) } }
                Button("Don't Decompile", role: .cancel) { Task { await model.answer(waiver, isAccepted: false) } }
            } message: { Text($0.text) }
            .sheet(item: $model.documentation) { DocumentationSheet(fallback: $0) }
            .sheet(item: $model.candidates) { CandidatesSheet(candidates: $0) }
    }
}

private extension DecompilingWaiver {
    var text: String {
        """
        The original source for \(assembly) isn't available. Decompiling rebuilds C# from the compiled \
        library, and some licenses forbid it.

        By accepting, you confirm that you have the license or permission to decompile the libraries that \
        \(workspaceName) uses, and that you are responsible for doing so. This app disclaims responsibility \
        for decompiling that breaks a license or a law.

        The reader never decompiles a package that doesn't declare an open-source license. You can change your \
        answer in the Decompiling menu.
        """
    }
}
