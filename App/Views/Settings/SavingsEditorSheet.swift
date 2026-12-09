import SwiftUI
import MiBancoCore

/// Hoja de la cuenta remunerada de Revolut (Plan 12), en la hoja única de `RootView` (U55): el saldo de hoy y, si se
/// quiere, el interés anual que enseña Revolut. Guardar es poner una base nueva: desde ahí se siguen los traspasos y se
/// estiman los intereses. Con el ojo cerrado los dos campos son `MaskedAmountTextField` (nunca una cifra a la vista).
struct SavingsEditorSheet: View {
    let model: LedgerModel
    let onClose: () -> Void

    private enum Field: Hashable { case balance, rate }

    @Environment(AppPreferences.self) private var preferences
    @Environment(\.motion) private var motion
    @Environment(\.scenePhase) private var scenePhase
    @State private var balanceText = ""
    @State private var rateText = ""
    @State private var error: String?
    @State private var errorTick = 0
    /// «Quitar cuenta remunerada» pide confirmarlo aquí mismo, dentro de la hoja (ninguna otra presentación, U55).
    @State private var confirmingRemoval = false
    @FocusState private var focused: Field?

    var body: some View {
        let hidden = preferences.privateMode
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                VStack(alignment: .leading, spacing: 8) {
                    Text("Cuenta remunerada")
                        .titan(.sheetTitle)
                        .foregroundStyle(Theme.label)
                        .accessibilityAddTraits(.isHeader)
                    Text("\(AppIdentity.displayName) sigue los traspasos entre Revolut y esta cuenta, y estima los intereses.")
                        .titan(.callout)
                        .foregroundStyle(Theme.label2)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(.top, 12)

                // Remunerada 2: los traspasos por confirmar, con la misma pregunta que en Ajustes › Saldos.
                if let base = model.snapshot.savings?.baselineAt, !model.snapshot.savingsToConfirm.isEmpty {
                    VStack(alignment: .leading, spacing: 8) {
                        ForEach(model.snapshot.savingsToConfirm) { transfer in
                            SavingsConfirmRow(transfer: transfer, baselineAt: base, now: AppClock.now, indent: 0,
                                              idPrefix: "savings-editor-confirm",
                                              onAnswer: { included in answer(transfer.id, included) })
                        }
                    }
                    .padding(12)
                    .background(Theme.raised.opacity(0.5), in: .rect(cornerRadius: Theme.Radius.field))
                    .transition(.opacity)
                }

                field(title: "Saldo de hoy") {
                    MaskedAmountTextField(placeholder: "0,00 €", text: $balanceText, hidden: hidden, editing: focused == .balance)
                        .keyboardType(.numbersAndPunctuation)
                        .submitLabel(.next)
                        .focused($focused, equals: .balance)
                        .onSubmit { focused = .rate }
                        .accessibilityLabel("Saldo de hoy")
                        .accessibilityIdentifier("savings-balance-field")
                }
                field(title: "Interés anual (opcional)") {
                    MaskedAmountTextField(placeholder: "2,00 %", text: $rateText, hidden: hidden, editing: focused == .rate,
                                          mask: "•,••\u{00A0}%", hiddenSpoken: "interés oculto")
                        .keyboardType(.numbersAndPunctuation)
                        .submitLabel(.done)
                        .focused($focused, equals: .rate)
                        .onSubmit(save)
                        .accessibilityLabel("Interés anual (opcional)")
                        .accessibilityIdentifier("savings-rate-field")
                }
                // Quitar el interés también con el ojo cerrado (vaciar el campo así deja el valor de antes).
                if !rateText.isEmpty {
                    Button {
                        focused = nil
                        rateText = ""
                    } label: {
                        Text("Sin interés")
                            .titan(.meta)
                            .fontWeight(.medium)
                            .foregroundStyle(Theme.label2)
                            .frame(minHeight: 44)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.pressable)
                    .accessibilityIdentifier("savings-no-rate")
                }

                // Ronda 2: cambiar solo el interés deja la base; la estimación se rehace desde ella. Se dice antes de guardar.
                if recalculatesEstimate {
                    Text("Con el interés nuevo, la estimación se recalcula desde el día en que pusiste el saldo.")
                        .titan(.meta)
                        .foregroundStyle(Theme.label2)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityIdentifier("savings-rate-recalc")
                        .transition(.opacity)
                }

                // Un saldo distinto es una base nueva: ya incluye lo que esté por confirmar. Se dice antes de guardar.
                if absorbsPendingTransfers {
                    Text("El saldo que pongas ahora ya incluye estos traspasos.")
                        .titan(.meta)
                        .foregroundStyle(Theme.label2)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityIdentifier("savings-absorbs-pending")
                        .transition(.opacity)
                }

                if let error {
                    Text(error)
                        .titan(.meta)
                        .foregroundStyle(Theme.warning)
                        .fixedSize(horizontal: false, vertical: true)
                        .transition(.opacity)
                }

                if confirmingRemoval {
                    removalConfirmation
                } else {
                    actions
                }
            }
            .animation(motion.fade, value: error)
            .animation(motion.fade, value: confirmingRemoval)
            .animation(motion.fade, value: model.snapshot.savingsToConfirm.count)
            .animation(motion.fade, value: absorbsPendingTransfers)
            .animation(motion.fade, value: recalculatesEstimate)
            .padding(.horizontal, Theme.Space.gutter)
            .padding(.vertical, 16)
            .frame(maxWidth: .infinity, alignment: .topLeading)
        }
        .scrollIndicators(.hidden)
        .scrollBounceBehavior(.basedOnSize)
        .scrollDismissesKeyboard(.interactively)
        .background(Theme.canvas.ignoresSafeArea())
        .overlay {
            if scenePhase != .active {
                Theme.canvas.ignoresSafeArea().accessibilityHidden(true)
            }
        }
        #if DEBUG
        // Con la hoja delante, la sonda de Ajustes queda tapada: la hoja lleva la suya (dicen lo mismo).
        .overlay(alignment: .bottomLeading) { AnimProbeView() }
        #endif
        .onAppear {
            SavingsEditorPresence.shared.appeared()
            load()
        }
        // Llega cuando la hoja ya ha bajado del todo: la fila de Ajustes rueda entonces, a la vista.
        .onDisappear { SavingsEditorPresence.shared.disappeared() }
        // Al sumar un traspaso por confirmar cambia el saldo que se ve: si el campo no se había tocado, sigue a la cifra
        // nueva (guardar sin tocar nada no debe poner una base nueva con la de antes).
        .onChange(of: model.snapshot.savings?.cents) { old, new in
            if let old, let new, balanceText == formatEUR(old) { balanceText = formatEUR(new) }
        }
        // Al cerrarse el ojo mientras se edita, soltar el foco en el acto y sin animación (como los demás importes).
        .onChange(of: preferences.privateMode) { _, on in
            guard on, focused != nil else { return }
            var still = Transaction()
            still.disablesAnimations = true
            withTransaction(still) { focused = nil }
        }
        .sensoryFeedback(Haptics.error, trigger: errorTick)
    }

    /// Guardar, cancelar y, si la cuenta ya está puesta, quitarla.
    private var actions: some View {
        VStack(spacing: 10) {
            Button(action: save) {
                Text("Guardar")
                    .titan(.option)
                    .fontWeight(.semibold)
                    .foregroundStyle(Theme.onTileSelected)
                    .frame(maxWidth: .infinity, minHeight: 50)
                    .background(Theme.tileSelected, in: Capsule())
                    .contentShape(Capsule())
            }
            .buttonStyle(.pressable)
            .accessibilityIdentifier("savings-save")

            Button(action: onClose) {
                Text("Cancelar")
                    .titan(.option)
                    .foregroundStyle(Theme.label)
                    .frame(maxWidth: .infinity, minHeight: 48)
                    .background(Theme.raised, in: Capsule())
                    .contentShape(Capsule())
            }
            .buttonStyle(.pressable)

            if model.state.savings != nil {
                Button {
                    focused = nil
                    confirmingRemoval = true
                } label: {
                    Text("Quitar cuenta remunerada")
                        .titan(.option)
                        .foregroundStyle(Theme.warning)
                        .frame(maxWidth: .infinity, minHeight: 48)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.pressable)
                .accessibilityIdentifier("savings-remove")
            }
        }
    }

    /// La confirmación de quitarla, en la propia hoja.
    private var removalConfirmation: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Se deja de seguir aquí y sale del total. Tus movimientos se quedan.")
                .titan(.callout)
                .foregroundStyle(Theme.label)
                .fixedSize(horizontal: false, vertical: true)
            Button(role: .destructive, action: remove) {
                Text("Quitar")
                    .titan(.option)
                    .fontWeight(.semibold)
                    .foregroundStyle(Theme.canvas)
                    .frame(maxWidth: .infinity, minHeight: 50)
                    .background(Theme.warning, in: Capsule())
                    .contentShape(Capsule())
            }
            .buttonStyle(.pressable)
            .accessibilityIdentifier("savings-remove-confirm")
            Button {
                confirmingRemoval = false
            } label: {
                Text("No quitar")
                    .titan(.option)
                    .foregroundStyle(Theme.label)
                    .frame(maxWidth: .infinity, minHeight: 48)
                    .background(Theme.raised, in: Capsule())
                    .contentShape(Capsule())
            }
            .buttonStyle(.pressable)
        }
        .transition(.opacity)
    }

    /// Hay traspasos por confirmar y el saldo escrito no es el que se ve: guardar pondría una base nueva que ya los incluye.
    private var absorbsPendingTransfers: Bool {
        guard !model.snapshot.savingsToConfirm.isEmpty, let shown = model.snapshot.savings?.cents,
              let typed = parseBalanceInput(balanceText.trimmingCharacters(in: .whitespacesAndNewlines)) else { return false }
        return typed != shown
    }

    /// Se queda la base (mismo saldo que se ve) pero cambia el interés: la estimación se rehace desde el día de la base.
    private var recalculatesEstimate: Bool {
        guard let current = model.snapshot.savings,
              parseBalanceInput(balanceText.trimmingCharacters(in: .whitespacesAndNewlines)) == current.cents else { return false }
        let raw = rateText.trimmingCharacters(in: .whitespacesAndNewlines)
        let typed = raw.isEmpty ? nil : parseAnnualRateInput(raw).flatMap { $0 > 0 ? $0 : nil }
        guard raw.isEmpty || typed != nil else { return false }
        return typed != current.annualRateBasisPoints
    }

    private func answer(_ id: UUID, _ included: Bool) {
        do {
            try model.answerSavingsTransfer(id, alreadyIncluded: included)
            #if DEBUG
            DemoMode.rememberSavingsAnswer(id, alreadyIncluded: included)
            #endif
        } catch {
            self.error = "No se pudo guardar. Inténtalo de nuevo."
            errorTick += 1
        }
    }

    private func remove() {
        do {
            try model.removeSavings()
            onClose()
        } catch {
            confirmingRemoval = false
            self.error = "No se pudo guardar. Inténtalo de nuevo."
            errorTick += 1
        }
    }

    private func field<Content: View>(title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title)
                .titan(.meta)
                .foregroundStyle(Theme.label2)
                .accessibilityHidden(true)
            content()
                .titan(.option)
                .fontWeight(.semibold)
                .padding(.horizontal, 12)
                .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                .background(Theme.fieldFill, in: .rect(cornerRadius: Theme.Radius.field))
        }
    }

    /// El saldo que se ve ahora (base + traspasos + intereses) y el interés guardado: corregir es cambiar lo que haga falta.
    private func load() {
        if let current = model.snapshot.savings {
            balanceText = formatEUR(current.cents)
            rateText = current.annualRateBasisPoints.map { formatAnnualRate($0).replacingOccurrences(of: "\u{00A0}%", with: "") } ?? ""
        }
    }

    private func save() {
        focused = nil
        guard let cents = parseBalanceInput(balanceText.trimmingCharacters(in: .whitespacesAndNewlines)), cents >= 0 else {
            error = "Escribe solo el importe, con coma para los céntimos."
            errorTick += 1
            return
        }
        let rawRate = rateText.trimmingCharacters(in: .whitespacesAndNewlines)
        var rate: Int?
        if !rawRate.isEmpty {
            guard let parsed = parseAnnualRateInput(rawRate) else {
                error = "Escribe solo el interés, con coma para los decimales."
                errorTick += 1
                return
            }
            rate = parsed
        }
        let shown = model.snapshot.savings?.cents
        do {
            try model.setSavings(cents: cents, annualRateBasisPoints: rate, shownCents: shown)
            error = nil
            SavingsEditorPresence.shared.saved(changedBalance: cents != shown)
            onClose()
        } catch {
            self.error = "No se pudo guardar. Inténtalo de nuevo."
            errorTick += 1
        }
    }
}

/// Animaciones (ronda «vídeos»): lo que la fila de la remunerada en Ajustes necesita saber de esta hoja. Mientras la hoja
/// está montada, la fila retiene su cifra; al bajar del todo, rueda a la nueva y, si se guardó un saldo distinto del que
/// se veía, lo confirma una vez con el ✓ trazado. No guarda importes: solo si la hoja está y si el saldo cambió.
@MainActor @Observable final class SavingsEditorPresence {
    static let shared = SavingsEditorPresence()

    /// De `onAppear` a `onDisappear` (que llega cuando la hoja ya ha bajado).
    private(set) var isUp = false
    /// La hoja que se está cerrando guardó un saldo distinto del que se veía (o la puso por primera vez).
    private(set) var savedChangedBalance = false

    func appeared() {
        savedChangedBalance = false
        isUp = true
    }

    func saved(changedBalance: Bool) { savedChangedBalance = changedBalance }

    func disappeared() { isUp = false }
}
