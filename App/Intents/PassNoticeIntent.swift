import AppIntents
import MiBancoCore

/// Acción rápida para la automatización de notificaciones en iOS 27: recibe lo que Atajos pase como «Entrada de atajo»
/// (la notificación convertida a texto) y, si se eligió, el banco. Lee y apunta el aviso en Core
/// (`Ledger.passQuickNotice`) dentro de `IngestRunner`.
struct PassNoticeIntent: AppIntent, LiveActivityIntent {
    static let title: LocalizedStringResource = "Pasar aviso a Onyx"
    static let description = IntentDescription("Registra un aviso bancario en Onyx sin rellenar campos a mano.")
    static let openAppWhenRun = false
    /// C-2: corre con el iPhone bloqueado a propósito: la automatización «Notificación» del dueño la lanza sola, sin él
    /// delante y casi siempre con el iPhone bloqueado. No tiene frase de Siri (nadie la puede decir en voz alta con el
    /// iPhone bloqueado); solo la lanzan los Atajos y las automatizaciones que él creó.
    static let authenticationPolicy: IntentAuthenticationPolicy = .alwaysAllowed

    /// Opcional: si Atajos no puede convertir la entrada a texto (o llega vacía), la acción no falla ni pregunta; queda
    /// apuntado como «vacío» en «Últimos avisos». El identificador (`notification`) no cambia: las automatizaciones
    /// guardadas siguen conectadas.
    @Parameter(title: "Notificación") var notification: String?

    /// «Detectar» por defecto: las automatizaciones guardadas antes de existir este parámetro siguen igual.
    @Parameter(title: "Banco", default: .detect) var bank: NoticeBankOption

    static var parameterSummary: some ParameterSummary {
        Summary("Pasar \(\.$notification) a Onyx. Banco: \(\.$bank)")
    }

    func perform() async throws -> some IntentResult {
        try await IngestRunner.runQuickNotice(notification, bank: bank.bank)
        return .result()
    }
}
