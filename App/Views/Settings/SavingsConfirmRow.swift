import SwiftUI
import MiBancoCore

/// Remunerada 2: un traspaso del día de la base que no se sabe si ya estaba en el saldo que puso el dueño. No mueve el
/// saldo hasta que responde, con un toque: «Sí, ya estaba» (no se suma nunca) o «No, súmalo». La pregunta dice de qué
/// traspaso habla (importe y día); con el ojo cerrado no lleva ninguna cifra. Vive en Ajustes › Saldos, bajo la fila de
/// la remunerada, y en su hoja (la hoja única de `RootView`): nunca presenta nada.
struct SavingsConfirmRow: View {
    let transfer: Movement
    let baselineAt: Date
    let now: Date
    /// Sangría: 44 pt bajo el logo de Revolut en Ajustes; 0 dentro de la hoja.
    var indent: CGFloat = 44
    /// Prefijo de los identificadores de prueba: «savings-confirm» en Ajustes, «savings-editor-confirm» en la hoja.
    var idPrefix = "savings-confirm"
    let onAnswer: (Bool) -> Void

    @Environment(AppPreferences.self) private var preferences
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        let hidden = preferences.privateMode
        VStack(alignment: .leading, spacing: 10) {
            VStack(alignment: .leading, spacing: 4) {
                Text(savingsConfirmQuestion(transfer, baselineAt: baselineAt, now: now, hidden: hidden))
                    .titan(.callout)
                    .foregroundStyle(Theme.label)
                    .privacySensitive()
                    .fixedSize(horizontal: false, vertical: true)
                // Con el ojo abierto, el nombre del movimiento tal como sale en Inicio; con el ojo cerrado, solo hacia dónde va.
                Text(detail(hidden: hidden))
                    .titan(.meta)
                    .foregroundStyle(Theme.label3)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier(idPrefix)
            // Con tamaños de accesibilidad los dos botones van uno encima del otro, a todo el ancho.
            let layout = typeSize.isAccessibilitySize
                ? AnyLayout(VStackLayout(spacing: 10)) : AnyLayout(HStackLayout(spacing: 10))
            layout {
                answerButton("Sí, ya estaba", spoken: "Sí, ya estaba en el saldo", id: "\(idPrefix)-included",
                             included: true)
                answerButton("No, súmalo", spoken: "No, súmalo al saldo", id: "\(idPrefix)-add", included: false)
            }
        }
        .padding(.leading, indent)
        .padding(.vertical, 6)
        .listRowBackground(Theme.grouped)
        .listRowSeparatorTint(Theme.separator)
    }

    private func detail(hidden: Bool) -> String {
        let direction = savingsConfirmDirection(transfer)
        guard !hidden, let name = transfer.merchant, !name.isEmpty else { return direction }
        return "\(name) · \(direction)"
    }

    private func answerButton(_ title: String, spoken: String, id: String, included: Bool) -> some View {
        Button {
            onAnswer(included)
        } label: {
            Text(title)
                .titan(.meta)
                .fontWeight(.semibold)
                .foregroundStyle(Theme.label)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                .frame(maxWidth: .infinity, minHeight: 44)
                .background(Theme.raised, in: Capsule())
                .contentShape(Capsule())
        }
        .buttonStyle(.pressable)
        .accessibilityLabel(spoken)
        .accessibilityIdentifier(id)
    }
}
