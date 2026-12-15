import SwiftUI
import UIKit
import UserNotifications
import MiBancoCore

/// Contenido de la sección `Avisos al instante`: las guías por pasos (`GuideView`) y el botón de prueba.
struct AlertsGuideRows: View {
    let model: LedgerModel
    @Environment(\.openURL) private var openURL
    @Environment(\.motion) private var motion
    @ScaledMetric(relativeTo: .body) private var buttonHeight: CGFloat = 44
    @State private var testState: TestState = .idle
    @State private var islandState: IslandState = .idle
    @State private var islandResetTask: Task<Void, Never>?
    /// El icono del botón pasa a ✓ un momento y vuelve al avión: el botón se puede usar otra vez.
    @State private var showsCheck = false
    #if DEBUG
    /// Sonda de las pruebas de toque: los avisos de prueba distintos que quedarían en la lista (identificadores
    /// distintos más las alertas propias de la Live Activity, si las hubiera). Debe ser 1 aunque se pruebe varias veces.
    @State private var testNoticeIDs: Set<String> = []
    #endif

    private enum TestState: Equatable { case idle, sending, sent, denied }
    private enum IslandState: Equatable { case idle, starting, active, disabled, failed }

    var body: some View {
        Group {
            GuideView(model: model)

            VStack(alignment: .leading, spacing: Theme.Space.tight) {
                Text("Cuando termines, pruébalo:")
                    .titan(.meta)
                    .foregroundStyle(Theme.label2)
                // Se transforma: cápsula "Probar aviso" → círculo con indicador → ✓ trazado → vuelve.
                Button {
                    Task { await sendTest() }
                } label: {
                    let collapsed = testState == .sending || showsCheck
                    let pillHeight = min(max(buttonHeight, 44), 68)
                    ZStack {
                        if testState == .sending {
                            ProgressView()
                                .tint(.black)
                                .transition(.opacity)
                        } else if showsCheck {
                            DrawnCheck(lineWidth: 2.4, color: .black)
                                .frame(width: 20, height: 20)
                                .transition(.opacity)
                        } else {
                            Label("Probar aviso", systemImage: "paperplane")
                                .labelStyle(.titleAndIcon)
                                .titan(.option)
                                .fontWeight(.semibold)
                                .foregroundStyle(.black)
                                .lineLimit(1)
                                .fixedSize()
                                .transition(.opacity)
                        }
                    }
                    .frame(minWidth: collapsed ? pillHeight : nil, maxWidth: collapsed ? pillHeight : nil, minHeight: pillHeight)
                    .padding(.horizontal, collapsed ? 0 : 20)
                    .padding(.vertical, collapsed ? 0 : 8)
                    .background(.white, in: Capsule())
                    .clipShape(Capsule())
                    .contentShape(Capsule())
                    .animation(motion.calmAnimation(.row), value: collapsed)
                    .animation(motion.fade, value: testState)
                }
                .buttonStyle(.pressable)
                .disabled(testState == .sending || showsCheck)
                .accessibilityLabel(testState == .sending ? "Enviando aviso de prueba" : showsCheck ? "Aviso de prueba enviado" : "Probar aviso")
                .padding(.vertical, Theme.Space.tight)
                #if DEBUG
                .background(alignment: .topLeading) {
                    if DemoMode.exposesTestNoticeProbe {
                        Color.clear
                            .frame(width: 1, height: 1)
                            .accessibilityElement()
                            .accessibilityIdentifier("test-notice-probe")
                            .accessibilityValue("\(testNoticeIDs.count)")
                            .allowsHitTesting(false)
                    }
                }
                #endif

                Button {
                    Task { await toggleIslandTest() }
                } label: {
                    HStack(spacing: 8) {
                        if islandState == .starting {
                            ProgressView()
                                .tint(Theme.label)
                                .controlSize(.small)
                        } else {
                            Image(systemName: islandState == .active ? "xmark.circle" : "rectangle.inset.filled.and.person.filled")
                                .font(.system(size: 15, weight: .semibold))
                                .accessibilityHidden(true)
                        }
                        Text(islandState == .active ? "Quitar Isla Dinámica" : "Probar Isla Dinámica")
                            .titan(.option)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .foregroundStyle(Theme.label)
                    .padding(.horizontal, 18)
                    .padding(.vertical, 8)
                    .frame(minHeight: min(max(buttonHeight, 44), 68))
                    .background(Theme.raised, in: Capsule())
                    .overlay(Capsule().strokeBorder(.white.opacity(0.14), lineWidth: 0.75))
                    .contentShape(Capsule())
                }
                .buttonStyle(.pressable)
                .disabled(islandState == .starting)
                .accessibilityIdentifier("test-live-activity-button")
                .padding(.bottom, Theme.Space.tight)
            }
            .listRowBackground(Theme.grouped)

            switch testState {
            case .sent:
                Label {
                    Text("Aviso de prueba enviado. Mantenlo pulsado para verlo en grande.")
                        .titan(.meta)
                        .foregroundStyle(Theme.label2)
                } icon: {
                    Image(systemName: "checkmark.circle")
                        .foregroundStyle(Theme.label)
                }
                .transition(.opacity)
                .listRowBackground(Theme.grouped)
            case .denied:
                Text("Activa las notificaciones de \(AppIdentity.displayName) en Ajustes del iPhone.")
                    .titan(.meta)
                    .foregroundStyle(Theme.warning)
                    .transition(.opacity)
                    .listRowBackground(Theme.grouped)
                Button {
                    if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
                } label: {
                    Label("Abrir Ajustes del iPhone", systemImage: "gearshape")
                        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                }
                .tint(Theme.label)
                .listRowBackground(Theme.grouped)
            case .idle, .sending:
                EmptyView()
            }

            switch islandState {
            case .active:
                Label {
                    Text("Isla Dinámica activa unos 25 s. Mantén pulsada la isla arriba o bloquea el iPhone para verla.")
                        .titan(.meta)
                        .foregroundStyle(Theme.label2)
                } icon: {
                    Image(systemName: "checkmark.circle")
                        .foregroundStyle(Theme.label)
                }
                .transition(.opacity)
                .listRowBackground(Theme.grouped)
            case .disabled:
                Text("Activa «Actividades en directo» para \(AppIdentity.displayName) en Ajustes del iPhone.")
                    .titan(.meta)
                    .foregroundStyle(Theme.warning)
                    .transition(.opacity)
                    .listRowBackground(Theme.grouped)
                Button {
                    if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
                } label: {
                    Label("Abrir Ajustes del iPhone", systemImage: "gearshape")
                        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                }
                .tint(Theme.label)
                .listRowBackground(Theme.grouped)
            case .failed:
                Text("No se pudo abrir la Isla Dinámica. Comprueba que instalaste \(AppIdentity.displayName) manteniendo las extensiones en SideStore.")
                    .titan(.meta)
                    .foregroundStyle(Theme.warning)
                    .transition(.opacity)
                    .listRowBackground(Theme.grouped)
            case .idle, .starting:
                EmptyView()
            }
        }
        .animation(motion.calmAnimation(.snap), value: testState)
        .animation(motion.calmAnimation(.snap), value: islandState)
        .sensoryFeedback(trigger: testState) { _, new in
            switch new {
            case .sent: SensoryFeedback.success
            case .denied: SensoryFeedback.warning
            default: nil
            }
        }
        .sensoryFeedback(trigger: islandState) { _, new in
            switch new {
            case .active: SensoryFeedback.success
            case .disabled, .failed: SensoryFeedback.warning
            default: nil
            }
        }
        .onDisappear {
            islandResetTask?.cancel()
            islandResetTask = nil
        }
        .onReceive(NotificationCenter.default.publisher(for: .liveActivityDidEnd)) { _ in
            islandResetTask?.cancel()
            islandResetTask = nil
            if islandState == .active { islandState = .idle }
        }
    }

    /// Construye el movimiento y los extras coherentes para las pruebas (sin tocar el libro de movimientos).
    private func makeTestPayload() -> (
        movement: Movement,
        current: Int?,
        estimated: Bool,
        total: Int?,
        balances: [String: Int],
        merchantMonth: MerchantHistory,
        todaySpentCents: Int
    ) {
        let now = Date()
        let movement = Movement(
            bank: .rev, amountCents: Self.testAmountCents, merchant: Self.testMerchant,
            kind: .payment, source: .notification, date: now, isShop: true
        )
        let snapshot = model.snapshot
        var balances: [String: Int] = [:]
        for (bank, info) in snapshot.balances { balances[bank.rawValue] = info.cents }
        let current = snapshot.balances[.rev]?.cents
        let estimated = snapshot.balances[.rev]?.estimated ?? false
        let transfers = spendingExclusions(in: model.state, now: now)
        let realToday = spentToday(in: model.state.movements, now: now, calendar: Calendar.current, notSpending: transfers)
        let extras = TestNotice.sampleExtras(todaySpentCents: realToday)
        return (movement, current, estimated, snapshot.total, balances, extras.merchantMonth, extras.todaySpentCents)
    }

    /// Igual que el camino real, pero sin tocar el libro de movimientos.
    private func sendTest() async {
        testState = .sending
        let center = UNUserNotificationCenter.current()
        var status = await center.notificationSettings().authorizationStatus
        if status == .notDetermined {
            _ = try? await center.requestAuthorization(options: [.alert, .sound, .badge])
            status = await center.notificationSettings().authorizationStatus
        }
        guard status == .authorized || status == .provisional || status == .ephemeral else {
            testState = .denied
            AccessibilityNotification.Announcement("No tienes activadas las notificaciones de \(AppIdentity.displayName).").post()
            return
        }
        let payload = makeTestPayload()
        let multiple = payload.balances.count > 1 || model.snapshot.savings != nil
        // Un céntimo más antes del "pago" de prueba y extras reales/de muestra para que la franja Titanio salga llena.
        // Solo el aviso local (`movementAlertPlan`): la Isla Dinámica tiene su propio botón para no duplicar en bloqueo.
        let plan = movementAlertPlan(isTest: true, activityAlreadyShowing: false)
        await AlertPoster.post(
            movement: payload.movement,
            balance: payload.current,
            estimated: payload.estimated,
            balances: payload.balances,
            previousBalance: payload.current.map { $0 + 1 },
            totalCents: payload.total,
            hasMultipleBalances: multiple,
            merchantMonth: payload.merchantMonth,
            todaySpentCents: payload.todaySpentCents,
            isTest: true,
            passive: plan.localPassive
        )
        #if DEBUG
        testNoticeIDs.insert(movementNotificationIdentifier(movementID: payload.movement.id, isTest: true))
        #endif
        testState = .sent
        showsCheck = true
        AccessibilityNotification.Announcement("Aviso de prueba enviado.").post()
        try? await Task.sleep(for: .seconds(2))
        showsCheck = false
    }

    /// Crea y despliega la Live Activity de prueba en la Isla Dinámica y pantalla bloqueada (solo desde primer plano).
    private func toggleIslandTest() async {
        islandResetTask?.cancel()
        islandResetTask = nil
        if islandState == .active {
            await LiveActivityController.endTest()
            islandState = .idle
            return
        }
        islandState = .starting
        let payload = makeTestPayload()
        let result = await LiveActivityController.showTest(
            movement: payload.movement,
            balance: payload.current,
            estimated: payload.estimated,
            total: payload.total,
            todaySpentCents: payload.todaySpentCents,
            merchantMonth: payload.merchantMonth,
            hasMultipleBalances: payload.balances.count > 1 || model.snapshot.savings != nil
        )
        switch result {
        case .active:
            islandState = .active
            islandResetTask = Task { @MainActor in
                try? await Task.sleep(for: .seconds(LiveActivityController.testDuration))
                guard !Task.isCancelled else { return }
                if islandState == .active { islandState = .idle }
            }
        case .disabled: islandState = .disabled
        case .failed: islandState = .failed
        }
    }

    private static let testMerchant = TestNotice.merchant
    private static let testAmountCents = TestNotice.amountCents
}
