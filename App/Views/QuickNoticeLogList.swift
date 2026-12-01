import SwiftUI
import MiBancoCore

/// «Últimos avisos» en «Avisos al instante»: una línea por banco y otra para «Sin identificar», con cuándo llegó el
/// último aviso por «Pasar aviso a Onyx» y qué se hizo con él. Nunca importes, comercios ni el texto del aviso.
struct QuickNoticeLogList: View {
    let model: LedgerModel

    var body: some View {
        ForEach(quickNoticeLogRows(model.state)) { row in
            VStack(alignment: .leading, spacing: 2) {
                Text(row.title).titan(.option).foregroundStyle(Theme.label)
                Text(row.detail).titan(.meta).foregroundStyle(Theme.label3).fixedSize(horizontal: false, vertical: true)
            }
            .padding(.vertical, 4)
            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("notice-log-\(row.id)")
            .listRowBackground(Theme.grouped)
        }
    }
}
