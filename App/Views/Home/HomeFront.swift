import SwiftUI
import MiBancoCore

/// Tirones 2, ronda 2 (regla 10a): lo que Inicio recibe de la raíz y cambia sin que cambie lo que Inicio ENSEÑA.
///
/// - `visible` (Inicio delante: su pestaña y sin bloqueo) se observa: solo lo leen las piezas pequeñas que lo necesitan
///   (los sensores de inclinación, salir del frente, las hápticas de una llegada), nunca el cuerpo de `HomeView` ni el
///   carrusel. Cambiar de pestaña ya no vuelve a evaluar Inicio en los mismos fotogramas en que se construye la otra.
/// - Lo que Inicio hace al tocar (abrir un movimiento, ajustes, mover dinero…) va en cierres que la raíz pone al día al
///   principio de CADA evaluación suya (`update`), sin observarlos: Inicio llama siempre a lo de ahora aunque no se
///   haya vuelto a evaluar (un cierre guardado de una raíz vieja miraba el bloqueo o la escena de entonces y no abría
///   nada; ver `RowActions`).
@MainActor @Observable final class HomeFront {
    var visible = true
    /// El abanico de tarjetas está abierto en `RootView` encima de Inicio: solo lo leen las piezas pequeñas
    /// (`HomeFrontWatch`, accesibilidad del scroll y guardas de llegada), sin reevaluar `HomeView.body`.
    var fanOpen = false

    @ObservationIgnored private(set) var openDetail: (UUID) -> Void = { _ in }
    @ObservationIgnored private(set) var openDetailPlain: (UUID) -> Void = { _ in }
    @ObservationIgnored private(set) var openPosition: (String) -> Void = { _ in }
    @ObservationIgnored private(set) var openMoveMoney: (MoveRequest) -> Void = { _ in }
    @ObservationIgnored private(set) var openBriefing: () -> Void = {}
    @ObservationIgnored private(set) var shareText: (String) -> Void = { _ in }
    @ObservationIgnored private(set) var openSettings: (BankID?) -> Void = { _ in }
    @ObservationIgnored private(set) var openBankSettings: (BankID) -> Void = { _ in }
    @ObservationIgnored private(set) var openInvestmentsSettings: () -> Void = {}
    @ObservationIgnored private(set) var openAccounts: () -> Void = {}
    @ObservationIgnored private(set) var openFan: (WalletFanRequest) -> Void = { _ in }
    /// Fluidez pro (punto 2): cierres para Gasto, Avisos y Ajustes (`.equatable()`), actualizados en cada `RootView.body`.
    @ObservationIgnored private(set) var onMorningRuleChanged: () -> Void = {}
    @ObservationIgnored private(set) var presentSheet: (RootSheet) -> Void = { _ in }
    @ObservationIgnored private(set) var requestImport: (ImportKind) -> Void = { _ in }
    @ObservationIgnored private(set) var importBackup: () -> Void = {}
    @ObservationIgnored private(set) var importTradeRepublic: () -> Void = {}

    func update(openDetail: @escaping (UUID) -> Void, openDetailPlain: @escaping (UUID) -> Void,
                openPosition: @escaping (String) -> Void,
                openMoveMoney: @escaping (MoveRequest) -> Void, openBriefing: @escaping () -> Void,
                shareText: @escaping (String) -> Void, openSettings: @escaping (BankID?) -> Void,
                openBankSettings: @escaping (BankID) -> Void, openInvestmentsSettings: @escaping () -> Void,
                openAccounts: @escaping () -> Void,
                openFan: @escaping (WalletFanRequest) -> Void = { _ in },
                onMorningRuleChanged: @escaping () -> Void = {},
                presentSheet: @escaping (RootSheet) -> Void = { _ in },
                requestImport: @escaping (ImportKind) -> Void = { _ in },
                importBackup: @escaping () -> Void = {},
                importTradeRepublic: @escaping () -> Void = {}) {
        self.openDetail = openDetail
        self.openDetailPlain = openDetailPlain
        self.openPosition = openPosition
        self.openMoveMoney = openMoveMoney
        self.openBriefing = openBriefing
        self.shareText = shareText
        self.openSettings = openSettings
        self.openBankSettings = openBankSettings
        self.openInvestmentsSettings = openInvestmentsSettings
        self.openAccounts = openAccounts
        self.openFan = openFan
        self.onMorningRuleChanged = onMorningRuleChanged
        self.presentSheet = presentSheet
        self.requestImport = requestImport
        self.importBackup = importBackup
        self.importTradeRepublic = importTradeRepublic
    }
}

/// La única pieza de Inicio que lee `HomeFront.visible` y `HomeFront.fanOpen`: avisa cuando Inicio deja de estar
/// delante y cuando los sensores de inclinación deben correr o pararse (`others`: lo demás que piden,
/// `HomeView.tiltOthers`). Vacía.
struct HomeFrontWatch: View {
    let front: HomeFront
    let others: Bool
    let onLeave: () -> Void
    let onTilt: (Bool) -> Void

    var body: some View {
        Color.clear
            .frame(width: 0, height: 0)
            .accessibilityHidden(true)
            .allowsHitTesting(false)
            .onChange(of: front.visible) { _, visible in
                if !visible { onLeave() }
            }
            .onChange(of: front.visible && others && !front.fanOpen, initial: true) { _, runs in onTilt(runs) }
    }
}

/// Oculta el contenido desplazable de Inicio a VoiceOver mientras el abanico está abierto en `RootView`, sin provocar
/// una reevaluación de `HomeView.body` y manteniendo `HomeProbeElement` accesible para las pruebas.
struct HomeFanAccessibility: ViewModifier {
    let front: HomeFront

    func body(content: Content) -> some View {
        content.accessibilityHidden(front.fanOpen)
    }
}

/// Lo que hace el carrusel al abrir el abanico, siempre con el estado vivo de `HomeView` (como `RowActions`,
/// para que un botón del carrusel nunca conserve un cierre de antes del desbloqueo o de otra fase de escena).
@MainActor final class CardActions {
    private(set) var openFan: () -> Void = {}

    func update(openFan: @escaping () -> Void) {
        self.openFan = openFan
    }
}

/// Inicio se vuelve a evaluar solo si cambia algo que enseña o que recibe por valor; `front` es siempre la misma caja
/// (lo que cambia dentro se observa o se pone al día sin evaluar Inicio).
extension HomeView: Equatable {
    nonisolated static func == (a: HomeView, b: HomeView) -> Bool {
        MainActor.assumeIsolated {
            a.model === b.model && a.portfolio === b.portfolio && a.accountBook === b.accountBook && a.front === b.front
                && a.revealToken == b.revealToken && a.zoom == b.zoom && a.detailOpen == b.detailOpen
                && a.selectCardRequest == b.selectCardRequest
        }
    }
}
