import ListingSnapCore
import SwiftUI

struct AddListings: View {
    let model: AppModel
    @State private var text = ""
    @FocusState private var isFocused: Bool
    @Environment(\.dismiss) private var dismiss

    private var lines: [String] {
        text.components(separatedBy: .whitespacesAndNewlines).filter { !$0.isEmpty }
    }

    var body: some View {
        let addresses = lines.compactMap(ListingAddress.init)
        let invalid = lines.first { ListingAddress($0) == nil }
        VStack(alignment: .leading, spacing: 12) {
            Text("Add Listings").font(.headline)
            Text("Paste the address of each listing's page, one per line.").foregroundStyle(.secondary)
            TextEditor(text: $text)
                .font(.body.monospaced())
                .focused($isFocused)
                .frame(height: 130)
                .border(.separator)
                .accessibilityLabel("Listing addresses")
            HStack {
                if let invalid {
                    Text("Not a Zonaprop or MercadoLibre listing: \(invalid)")
                        .font(.caption).foregroundStyle(.red).lineLimit(2)
                }
                Spacer()
                Button("Cancel", role: .cancel) { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Add") {
                    model.add(addresses)
                    dismiss()
                }
                .keyboardShortcut(.defaultAction)
                .disabled(addresses.isEmpty || invalid != nil)
            }
        }
        .padding(20)
        .frame(width: 560)
        .onAppear { isFocused = true }
    }
}
