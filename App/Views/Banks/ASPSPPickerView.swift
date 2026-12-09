import MiBancoCore
import SwiftUI

/// Selector con buscador de bancos de Enable Banking cuando el nombre no encaja a la primera (Plan 2, tarea 11).
struct ASPSPPickerView: View {
    let bank: BankID
    let list: [EBASPSP]
    var onSelect: (EBASPSP) -> Void

    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.presentationGate) private var gate
    @State private var query = ""
    @State private var isSearching = false

    private var filtered: [EBASPSP] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return list }
        return list.filter { $0.name.localizedCaseInsensitiveContains(trimmed) }
    }

    var body: some View {
        List {
            Section {
                if filtered.isEmpty {
                    Text(query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                         ? "No hay bancos disponibles ahora mismo."
                         : "No encuentro «\(query.trimmingCharacters(in: .whitespacesAndNewlines))» en la lista.")
                        .titan(.callout)
                        .foregroundStyle(Theme.label2)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.vertical, 8)
                        .listRowBackground(Theme.grouped)
                } else {
                    ForEach(Array(filtered.enumerated()), id: \.offset) { _, item in
                        Button {
                            onSelect(item)
                            dismiss()
                        } label: {
                            HStack(spacing: Theme.Space.row) {
                                Text(item.name)
                                    .titan(.option)
                                    .foregroundStyle(Theme.label)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                Image(systemName: "chevron.right")
                                    .font(.system(size: 13, weight: .semibold))
                                    .foregroundStyle(Theme.passive)
                                    .accessibilityHidden(true)
                            }
                            .frame(minHeight: 44)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.groupedRow)
                        .listRowBackground(Theme.grouped)
                        .listRowSeparatorTint(Theme.separator)
                    }
                }
            } header: {
                SettingsHeader("Elige tu banco en la lista")
            }
        }
        .scrollContentBackground(.hidden)
        .scrollDismissesKeyboard(.interactively)
        .background(Theme.canvas.ignoresSafeArea())
        .searchable(text: $query, isPresented: $isSearching, prompt: "Buscar \(bank.displayName)")
        .navigationTitle("Elegir \(bank.displayName)")
        .navigationBarTitleDisplayMode(.inline)
        .onChange(of: scenePhase) { _, phase in
            if phase != .active {
                isSearching = false
                query = ""
            }
        }
        .onChange(of: gate?.isLocked) { _, locked in
            if locked == true {
                isSearching = false
                query = ""
            }
        }
    }
}
