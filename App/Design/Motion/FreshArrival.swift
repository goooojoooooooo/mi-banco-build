import MiBancoCore
import SwiftUI

/// Animaciones 1 (ronda «vídeos»): la llegada de un movimiento, la misma en Inicio y en la pantalla de un banco. Las
/// piezas que se ven son las de Inicio (`FreshDrop`, la luz que barre, el ✓ de un ingreso, en `MovementRows.swift`) y
/// el fondo `Theme.fresh`; aquí solo se comparten sus tiempos y la forma de ponerlas, para que haya una sola
/// implementación con dos sitios que la usan.
enum FreshArrival {
    /// Lo que la fila nueva se queda con su fondo antes de apagarse (s del kit: luego pasan por `motion.seconds`).
    static let hold = 1.6
    /// Lo que dura el fundido del fondo al apagarse (y el de una llegada que caduca sin aterrizar).
    static let fade = 0.3
}

extension View {
    /// El fondo de una fila recién llegada: se apaga con la animación de quien deja de marcarla como nueva.
    func freshArrivalBackground(_ isFresh: Bool) -> some View {
        background(Theme.fresh.opacity(isFresh ? 1 : 0))
    }

    /// La caída de una fila recién llegada (ver `FreshDrop`). Solo actúa si la fila se monta ya marcada como nueva.
    func freshArrivalDrop(_ isFresh: Bool) -> some View {
        modifier(FreshDrop(isFresh: isFresh))
    }

    /// El ✓ verde junto al importe de un ingreso recién llegado (ver `IncomeArrivalCheck`).
    func freshArrivalIncomeCheck(_ active: Bool) -> some View {
        modifier(IncomeArrivalCheck(active: active))
    }

    /// La pantalla de un banco: marca como nueva (`freshID`) la fila de un movimiento que llega a ESE banco mientras la
    /// pantalla está a la vista, con los mismos pasos que Inicio (se anuncia, aterriza cuando el libro lo publica y se
    /// apaga a los 1,6 s; si no aterriza a tiempo, caduca). Nada al montarse, al desplazar ni al editar: solo una llegada
    /// del modelo (`LedgerModel.arrival`, que solo cambia con un aviso o un pago de Cartera).
    func bankFreshArrival(model: LedgerModel, bank: BankID, freshID: Binding<UUID?>) -> some View {
        modifier(BankFreshArrival(model: model, bank: bank, freshID: freshID))
    }
}

private struct BankFreshArrival: ViewModifier {
    let model: LedgerModel
    let bank: BankID
    @Binding var freshID: UUID?

    @Environment(\.motion) private var motion
    @Environment(\.scenePhase) private var scenePhase
    /// Una hoja de `RootView` encima tapa la pantalla: lo que llegue entonces no se ve llegar.
    @Environment(\.singleSheetOpen) private var sheetOpen
    @State private var visible = false
    @State private var awaited: Arrival?
    @State private var announcedAt = Date.distantPast

    func body(content: Content) -> some View {
        content
            .onAppear { visible = true }
            .onDisappear {
                visible = false
                awaited = nil
                if freshID != nil { freshID = nil }
            }
            .onChange(of: model.arrival) { _, new in
                if let new { announce(new) }
            }
            // El modelo publica el movimiento un instante después de anunciarlo: entonces la fila cae.
            .onChange(of: model.state.movements.count) { _, _ in land() }
    }

    private func announce(_ arrival: Arrival) {
        guard arrival.bank == bank, visible, scenePhase == .active, !sheetOpen else { return }
        awaited = arrival
        announcedAt = AppClock.now
        freshID = arrival.id
        #if DEBUG
        AnimProbe.shared.bankArrivals += 1
        #endif
        let id = arrival.id
        let window = motion.pause(ArrivalWindow.lifetime)
        Task {
            try? await Task.sleep(for: .seconds(window))
            if awaited?.id == id { expire(id) }
        }
        land()
    }

    private func land() {
        guard let arrival = awaited else { return }
        guard ArrivalWindow.isOpen(announcedAt: announcedAt, now: AppClock.now, timeMultiplier: motion.timeMultiplier) else {
            expire(arrival.id)
            return
        }
        guard model.movement(arrival.id) != nil else { return }
        awaited = nil
        let id = arrival.id
        let hold = motion.seconds(FreshArrival.hold)
        let fade = motion.seconds(FreshArrival.fade)
        Task {
            try? await Task.sleep(for: .seconds(hold))
            guard freshID == id else { return }
            withAnimation(.easeOut(duration: fade)) { freshID = nil }
            #if DEBUG
            AnimProbe.shared.bankFreshFaded += 1
            #endif
        }
    }

    private func expire(_ id: UUID) {
        awaited = nil
        if freshID == id {
            withAnimation(.easeOut(duration: motion.seconds(FreshArrival.fade))) { freshID = nil }
        }
    }
}
