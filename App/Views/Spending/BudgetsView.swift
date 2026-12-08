import SwiftUI
import MiBancoCore

/// Presupuestos: «Del mes» y una fila por categoría, cada una con su campo de importe (vacío o 0 = sin presupuesto),
/// lo que sueles gastar y, si hay presupuesto, su barra de este mes. Guarda al terminar de escribir (intro, cambiar de campo
/// o salir) y traza un ✓. Los límites y las medias salen del snapshot; esta vista no calcula nada de gasto.
struct BudgetsView: View {
    let model: LedgerModel
    /// Petición opcional desde Nyx («Poner un presupuesto»): desplaza a esa categoría y rellena el importe sugerido.
    var prefill: BudgetPrefillRequest? = nil

    @Environment(AppPreferences.self) private var preferences
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.motion) private var motion
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.scenePhase) private var scenePhase
    @State private var texts: [BudgetScope: String] = [:]
    @State private var dirty: Set<BudgetScope> = []
    @State private var prefilledScope: BudgetScope?
    @State private var appliedPrefillToken: UUID?
    @State private var errors: [BudgetScope: String] = [:]
    @State private var savedFlash: Set<BudgetScope> = []
    @State private var saveTick = 0
    @State private var errorTick = 0
    @FocusState private var focused: BudgetScope?

    private static let invalidText = "Escribe un importe como 120,00"
    private static let saveFailedText = "No se pudo guardar. Inténtalo de nuevo."

    private static let scopes: [BudgetScope] = [.month] + SpendingCategory.allCases.filter { $0 != .sinCategoria }.map { .category($0) }

    var body: some View {
        #if DEBUG
        let _ = PerfProbe.shared.journeyMark("presupuestos")
        #endif
        let snapshot = model.snapshot
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    VStack(spacing: 0) {
                        ForEach(Array(Self.scopes.enumerated()), id: \.element) { i, scope in
                            row(scope, index: i, snapshot: snapshot)
                                .id(scope)
                            if i < Self.scopes.count - 1 {
                                // Desde el texto de la fila (o el borde, en tamaños de accesibilidad) hasta el margen de 16 pt.
                                Rectangle().fill(Theme.separator).frame(height: 0.5)
                                    .padding(.leading, typeSize.isAccessibilitySize ? 16 : 70)
                                    .padding(.trailing, 16)
                            }
                        }
                    }
                    .background(Theme.grouped, in: RoundedRectangle(cornerRadius: Theme.Radius.group, style: .continuous))
                    .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.group, style: .continuous))
                    .padding(.horizontal, 16)
                    .padding(.top, Theme.Space.small)

                    Text("Deja el campo vacío para quitar el límite. Te avisamos al 80 % y cuando te pasas. El aviso llega con los pagos al instante (notificaciones y Wallet); lo que solo entra por una importación o una sincronización cuenta en las barras, pero no avisa.")
                        .titan(.caption)
                        .foregroundStyle(Theme.label3)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.horizontal, 36)
                        .padding(.top, Theme.Space.row)
                        .accessibilityIdentifier("presupuestos.pie")
                }
                .padding(.bottom, Theme.Space.section)
            }
            .scrollIndicators(.hidden)
            .scrollDismissesKeyboard(.interactively)
            .background(Theme.canvas.ignoresSafeArea())
            .navigationTitle("Presupuestos")
            .navigationBarTitleDisplayMode(.large)
            .assemblesOnFirstAppear()
            .onAppear {
                restoreDrafts()
                refreshUntouched()
                applyPrefill(proxy: proxy)
            }
            .onChange(of: prefill?.token) { _, _ in
                applyPrefill(proxy: proxy)
            }
        }
        .onChange(of: model.state.budgets) { _, _ in refreshUntouched() }
        .onChange(of: focused) { old, _ in
            if let old { commit(old) }
        }
        .onChange(of: scenePhase) { _, phase in
            if phase != .active { focused = nil }
        }
        // Al cerrarse el ojo (desde aquí o desde Inicio) un importe en edición suelta el foco en el acto y pasa a máscara, sin
        // animación: nunca queda una cifra a la vista con el ojo cerrado (lote de cierre, ronda 1, I-3). Lo escrito se
        // guarda como al soltar el foco.
        .onChange(of: preferences.privateMode) { _, on in
            guard on, focused != nil else { return }
            var still = Transaction()
            still.disablesAnimations = true
            withTransaction(still) { focused = nil }
        }
        .onChange(of: model.lastAsideSaveFailure) { _, failure in
            guard case .budget(let scope, let draft) = failure?.tag else { return }
            savedFlash.remove(scope)
            texts[scope] = draft
            dirty.insert(scope)
            withAnimation(reduceMotion ? nil : Theme.Motion.quick) { errors[scope] = Self.saveFailedText }
            errorTick += 1
        }
        .onDisappear {
            // N-2: si ya falló al guardar en disco, su borrador queda en `model.budgetDrafts` para `restoreDrafts()`
            // sin reintentar en silencio ni enseñar ✓ al salir.
            for scope in dirty where errors[scope] != Self.saveFailedText { commit(scope) }
        }
        .sensoryFeedback(.success, trigger: saveTick)
        .sensoryFeedback(.error, trigger: errorTick)
    }

    // MARK: - Filas

    private func row(_ scope: BudgetScope, index: Int, snapshot: LedgerSnapshot) -> some View {
        let stacked = typeSize.isAccessibilitySize
        let layout = stacked
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: Theme.Space.small))
            : AnyLayout(HStackLayout(spacing: Theme.Space.row))
        let status = snapshot.budgets.first { $0.scope == scope }
        let barName = "Presupuesto \(scope == .month ? "del mes" : "de \(name(scope))")"
        return VStack(alignment: .leading, spacing: Theme.Space.small) {
            layout {
                HStack(spacing: 14) {
                    Image(systemName: symbol(scope))
                        .font(.system(size: 17, weight: .regular))
                        .foregroundStyle(Theme.label)
                        .frame(width: 40, height: 40)
                        .background(Theme.raised, in: .rect(cornerRadius: Theme.Radius.logoLarge, style: .continuous))
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(name(scope)).titan(.row).foregroundStyle(Theme.label)
                        if let hint = hint(scope, snapshot: snapshot) {
                            Text(preferences.privateMode ? maskingAmounts(hint) : hint)
                                .titan(.meta)
                                .contentTransition(.identity)
                                .privacySensitive()
                                .foregroundStyle(Theme.label3)
                                .fixedSize(horizontal: false, vertical: true)
                                .accessibilityLabel(preferences.privateMode ? maskingAmounts(hint, with: "importe oculto") : hint)
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                let saved = savedFlash.contains(scope)
                AmountField(id: scope, text: binding(scope), focused: $focused, placeholder: "Sin límite",
                            label: barName, identifier: identifier(scope), saved: saved,
                            stacked: stacked, onSubmit: { commit(scope) })
                    // El ✓ entra rápido y se va en 0,3 s. Tirones 2, ronda 2: la curva va aquí, no en un `withAnimation`
                    // aparte al guardar, que era otra pasada entera de esta pantalla en el mismo fotograma.
                    .animation(saved ? Theme.Motion.quick : .easeOut(duration: 0.3), value: saved)
                    .padding(.leading, stacked ? 54 : 0)
            }
            if let error = errors[scope] {
                Text(error).titan(.meta).foregroundStyle(Theme.warning)
                    .transition(.opacity.combined(with: .move(edge: .top)))
            }
            if let status {
                // El porcentaje queda alineado con el texto del campo (que lleva 10 pt de margen dentro).
                BudgetBar(status: status, name: barName, index: index, textTrailingInset: stacked ? 0 : 10)
                    .padding(.leading, stacked ? 0 : 54)
                    .transition(.opacity)
                    .accessibilityIdentifier("\(identifier(scope)).barra")
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .frame(minHeight: 64)
        .animation(reduceMotion ? nil : Theme.Motion.reveal, value: status != nil)
        .motionEntrance(index, rise: 10)
    }

    private func name(_ scope: BudgetScope) -> String {
        switch scope {
        case .month: "Del mes"
        case .category(let c): c.displayName
        }
    }

    private func symbol(_ scope: BudgetScope) -> String {
        switch scope {
        case .month: "calendar"
        case .category(let c): c.symbolName
        }
    }

    private func identifier(_ scope: BudgetScope) -> String {
        switch scope {
        case .month: "presupuestos.mes"
        case .category(let c): "presupuestos.cat.\(c.rawValue)"
        }
    }

    /// «Sueles gastar unos 640 € al mes» (el del mes) o «sueles: 190 €» (categorías); nada sin media.
    private func hint(_ scope: BudgetScope, snapshot: LedgerSnapshot) -> String? {
        switch scope {
        case .month: snapshot.budgetSuggestions["month"].map { "Sueles gastar unos \(formatEURWhole($0)) al mes" }
        case .category(let c): snapshot.budgetSuggestions["cat-\(c.rawValue)"].map { "sueles: \(formatEURWhole($0))" }
        }
    }

    // MARK: - Guardar (como los saldos de Ajustes: un campo sin tocar nunca pisa lo guardado)

    private func limit(_ scope: BudgetScope) -> Int? {
        let budgets = model.state.budgets
        let cents: Int? = switch scope {
        case .month: budgets.monthlyCents
        case .category(let c): budgets.byCategory[c]
        }
        return cents.flatMap { $0 > 0 ? $0 : nil }
    }

    private func binding(_ scope: BudgetScope) -> Binding<String> {
        Binding(get: { texts[scope] ?? "" }, set: { new in
            guard new != (texts[scope] ?? "") else { return }
            texts[scope] = new
            errors[scope] = nil
            dirty.insert(scope)
        })
    }

    /// Tirones 2, ronda 2: solo escribe lo que cambia (al guardar se refrescan los campos sin tocar; reescribir el
    /// mismo texto en todos era otra pasada entera de esta pantalla en el fotograma del guardado).
    private func refresh(_ scope: BudgetScope) {
        let shown = limit(scope).map { formatEUR($0) } ?? ""
        if texts[scope] != shown { texts[scope] = shown }
        if errors[scope] != nil { errors[scope] = nil }
    }

    /// Lo que quedó mal escrito la última vez vuelve a su campo, con su error, sin guardarse.
    private func restoreDrafts() {
        for (scope, text) in model.budgetDrafts {
            texts[scope] = text
            dirty.insert(scope)
            errors[scope] = parseBudgetInput(text) == .invalid ? Self.invalidText : Self.saveFailedText
        }
    }

    private func refreshUntouched() {
        for scope in Self.scopes where !dirty.contains(scope) && focused != scope && prefilledScope != scope { refresh(scope) }
    }

    private func applyPrefill(proxy: ScrollViewProxy) {
        guard let prefill, appliedPrefillToken != prefill.token else { return }
        appliedPrefillToken = prefill.token
        let scope = BudgetScope.category(prefill.category)
        if let suggested = prefill.suggestedCents, suggested > 0 {
            texts[scope] = formatEUR(suggested)
            errors[scope] = nil
            prefilledScope = scope
        }
        Task { @MainActor in
            // Ronda 1 (m-3): tiempos de `\.motion`; con Reducir movimiento, sin recorrido.
            try? await Task.sleep(for: .seconds(motion.pause(0.15)))
            withAnimation(motion.reduce ? nil : motion.animation(.snap)) {
                proxy.scrollTo(scope, anchor: .center)
            }
        }
    }

    private func commit(_ scope: BudgetScope) {
        guard dirty.contains(scope) || prefilledScope == scope else { return refresh(scope) }
        prefilledScope = nil
        let text = (texts[scope] ?? "").trimmingCharacters(in: .whitespaces)
        // Vacío, 0 o un texto sin cifras («€», « €», «,») quita el presupuesto (R32).
        let cents: Int?
        switch parseBudgetInput(text) {
        case .remove:
            cents = nil
        case .set(let value):
            cents = value
        case .invalid:
            withAnimation(reduceMotion ? nil : Theme.Motion.quick) { errors[scope] = Self.invalidText }
            errorTick += 1
            model.budgetDrafts[scope] = text
            return
        }
        // N-2: si hay un fallo de guardado pendiente (o borrador), nunca descartar el reintento frente al valor optimista.
        if cents == limit(scope), errors[scope] == nil, model.budgetDrafts[scope] == nil {
            dirty.remove(scope)
            return refresh(scope)
        }
        model.budgetDrafts[scope] = nil
        FluidityMonitor.shared.begin(.budgetSaved)
        do {
            switch scope {
            case .month: try model.setMonthlyBudget(cents, draft: text)
            case .category(let c): try model.setBudget(cents, for: c, draft: text)
            }
            dirty.remove(scope)
            refresh(scope)
            flashSaved(scope)
        } catch {
            withAnimation(reduceMotion ? nil : Theme.Motion.quick) { errors[scope] = Self.saveFailedText }
            errorTick += 1
            // Lo escrito se queda aunque se salga de la pantalla (se recupera en `restoreDrafts`).
            model.budgetDrafts[scope] = text
        }
    }

    /// ✓ trazado 1,4 s junto al campo.
    private func flashSaved(_ scope: BudgetScope) {
        savedFlash.insert(scope)
        saveTick += 1
        Task {
            try? await Task.sleep(for: .seconds(1.4))
            savedFlash.remove(scope)
        }
    }
}
