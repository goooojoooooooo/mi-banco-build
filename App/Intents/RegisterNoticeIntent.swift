import AppIntents
import MiBancoCore

struct RegisterNoticeIntent: AppIntent, LiveActivityIntent {
    static let title: LocalizedStringResource = "Registrar aviso"
    static let openAppWhenRun = false
    /// C-2: corre con el iPhone bloqueado a propósito: es la acción de las automatizaciones «Notificación» que el dueño
    /// pudo crear antes de «Pasar aviso a Onyx», y esas corren solas con el iPhone bloqueado. Sin frase de Siri.
    static let authenticationPolicy: IntentAuthenticationPolicy = .alwaysAllowed

    @Parameter(title: "Banco") var bank: BankOption
    @Parameter(title: "Título") var noticeTitle: String?
    @Parameter(title: "Subtítulo") var noticeSubtitle: String?
    @Parameter(title: "Cuerpo") var noticeBody: String?

    func perform() async throws -> some IntentResult {
        let input = sanitizeIngestInput(
            .notification(bank: bank.id, title: noticeTitle, subtitle: noticeSubtitle, body: noticeBody)
        )
        try await IngestRunner.run(input)
        return .result()
    }
}
