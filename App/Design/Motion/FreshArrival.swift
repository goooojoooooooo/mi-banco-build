import MiBancoCore
import SwiftUI

/// Animaciones 1 (ronda «vídeos»): la llegada de un movimiento, la misma en Inicio y en la pantalla de un banco. Las
/// piezas que se ven son las de Inicio (`FreshDrop`, la luz que barre, el ✓ de un ingreso, en `MovementRows.swift`) y
/// el fondo `Theme.fresh`; aquí se comparten sus tiempos, la forma de ponerlas y los pasos de la llegada
/// (`FreshArrivalSteps`), que usan las dos pantallas.
enum FreshArrival {
    /// Lo que la fila nueva se queda con su fondo antes de apagarse (s del kit: luego pasan por `motion.seconds`).
    static let hold = 1.6
    /// Lo que dura el fundido del fondo al apagarse (y el de una llegada que caduca sin aterrizar).
    static let fade = 0.3
}

/// Los pasos de una llegada, los mismos en Inicio y en la pantalla de un banco: se anuncia (la fila queda marcada como
/// nueva y empieza la ventana `ArrivalWindow`), aterriza cuando el libro ya tiene el movimiento (la marca se apaga tras
/// `hold` con un fundido de `fade`) y, si no aterriza a tiempo, caduca. El estado vive en la vista que lo usa (sus
/// `@State`); esto no guarda nada propio ni se observa, así que no añade evaluaciones de vista. Cada pantalla pone
/// encima sus propias condiciones (Inicio: el latido de la tarjeta, la búsqueda, el detalle, el abanico).
struct FreshArrivalSteps {
    let model: LedgerModel
    let motion: MotionContext
    @Binding var freshID: UUID?
    @Binding var awaited: Arrival?
    @Binding var announcedAt: Date
    /// Se llama cuando la marca se apaga tras `hold` (no al caducar).
    var faded: @MainActor () -> Void = {}

    /// Marca la llegada como nueva y programa su caducidad (que no depende de que el libro vuelva a cambiar). Quien
    /// llama hace después `land()`, por si el movimiento ya estaba publicado.
    @MainActor func announce(_ arrival: Arrival) {
        freshID = arrival.id
        awaited = arrival
        announcedAt = AppClock.now
        let id = arrival.id
        let window = motion.pause(ArrivalWindow.lifetime)
        Task {
            try? await Task.sleep(for: .seconds(window))
            if awaited?.id == id { expire(id) }
        }
    }

    /// Si la llegada esperada ya está en el libro, aterriza: deja de esperarse, la marca se apaga tras `hold` y se
    /// devuelve la llegada (para lo que cada pantalla haga encima). Fuera de su ventana, caduca. Si no, `nil`.
    @MainActor @discardableResult func land() -> Arrival? {
        guard let arrival = awaited else { return nil }
        guard ArrivalWindow.isOpen(announcedAt: announcedAt, now: AppClock.now, timeMultiplier: motion.timeMultiplier) else {
            expire(arrival.id)
            return nil
        }
        guard model.movement(arrival.id) != nil else { return nil }
        awaited = nil
        let id = arrival.id
        let hold = motion.seconds(FreshArrival.hold)
        let fade = motion.seconds(FreshArrival.fade)
        let faded = faded
        Task {
            try? await Task.sleep(for: .seconds(hold))
            guard freshID == id else { return }
            withAnimation(.easeOut(duration: fade)) { freshID = nil }
            faded()
        }
        return arrival
    }

    /// La llegada caduca sin aterrizar: ni fila nueva ni nada encima; si la fila ya estaba marcada, se apaga en `fade`.
    @MainActor func expire(_ id: UUID) {
        awaited = nil
        if freshID == id {
            withAnimation(.easeOut(duration: motion.seconds(FreshArrival.fade))) { freshID = nil }
        }
    }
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
    /// Montada por la construcción adelantada (`IdleWarmup`): inerte, nunca anuncia ni aterriza llegadas.
    @Environment(\.warmMount) private var warmMount
    @State private var visible = false
    @State private var awaited: Arrival?
    @State private var announcedAt = Date.distantPast

    func body(content: Content) -> some View {
        content
            .onAppear { if !warmMount { visible = true } }
            .onDisappear {
                visible = false
                awaited = nil
                if freshID != nil { freshID = nil }
            }
            .onChange(of: model.arrival) { _, new in
                if !warmMount, let new { announce(new) }
            }
            // El modelo publica el movimiento un instante después de anunciarlo: entonces la fila cae.
            .onChange(of: model.state.movements.count) { _, _ in
                if !warmMount { land() }
            }
    }

    private var steps: FreshArrivalSteps {
        var steps = FreshArrivalSteps(model: model, motion: motion, freshID: $freshID, awaited: $awaited,
                                      announcedAt: $announcedAt)
        #if DEBUG
        steps.faded = { AnimProbe.shared.bankFreshFaded += 1 }
        #endif
        return steps
    }

    private func announce(_ arrival: Arrival) {
        guard arrival.bank == bank, visible, scenePhase == .active, !sheetOpen else { return }
        steps.announce(arrival)
        #if DEBUG
        AnimProbe.shared.bankArrivals += 1
        #endif
        land()
    }

    private func land() {
        steps.land()
    }
}
