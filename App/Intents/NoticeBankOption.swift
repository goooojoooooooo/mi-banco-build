import AppIntents
import MiBancoCore

/// «Banco» de «Pasar aviso a Onyx»: «Detectar» (por defecto, Onyx lo deduce del texto) o el banco de la app que avisa.
/// Las automatizaciones guardadas sin este parámetro siguen en «Detectar».
enum NoticeBankOption: String, AppEnum {
    case detect, rev, ima, tr

    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Banco"
    static let caseDisplayRepresentations: [NoticeBankOption: DisplayRepresentation] = [
        .detect: "Detectar", .rev: "Revolut", .ima: "imagin", .tr: "Trade Republic",
    ]

    /// nil = detectar el banco por el texto.
    var bank: BankID? {
        switch self {
        case .detect: nil
        case .rev: .rev
        case .ima: .ima
        case .tr: .tr
        }
    }
}
