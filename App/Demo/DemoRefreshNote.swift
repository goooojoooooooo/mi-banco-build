#if DEBUG
import Foundation
import MiBancoCore

// Saldo 2 ronda 1: estado de demo de la nota de Ajustes › Bancos (solo DEBUG, no existe en Release). Con
// `-MiBancoDemoRefreshNote <variante>`, Revolut se pone al día al abrir y imagin es un banco limitado con consultas
// inventadas a horas fijas, así que el texto (y lo que lee VoiceOver) es siempre el mismo.
extension DemoMode {
    /// `limited`: la próxima hoy; `tomorrow`: mañana; `now`: en cuanto se abra; `full` y `fullSplit`: las 4 gastadas.
    enum RefreshNoteDemo: String { case limited, tomorrow, now, full, fullSplit }

    static var refreshNoteDemo: RefreshNoteDemo? {
        guard isActive else { return nil }
        return value(after: "-MiBancoDemoRefreshNote").flatMap(RefreshNoteDemo.init(rawValue:))
    }

    /// La nota que enseña Ajustes para `bank` en este estado de demo, calculada por Core con un reloj fijo.
    static func refreshNote(for bank: BankID, demo: RefreshNoteDemo) -> String? {
        let local = Calendar.autoupdatingCurrent
        func at(_ hour: Int, _ minute: Int = 0, day: Int = 20) -> Date {
            local.date(from: DateComponents(year: 2026, month: 11, day: day, hour: hour, minute: minute)) ?? Date()
        }
        var link = BankLinkInfo(connectedAt: at(9, day: 1), consentValidUntil: at(10, day: 19).addingTimeInterval(180 * 86_400))
        let entries: [(Date, QuotaKind)]
        let now: Date
        switch demo {
        case .limited:
            entries = [(at(7, 30), .firstOpen), (at(12, 30), .open)]
            now = at(14)
        case .full:
            entries = [(at(8), .firstOpen), (at(12), .open), (at(16), .open), (at(17), .manual)]
            now = at(18)
        case .tomorrow:
            entries = [(at(8), .firstOpen), (at(12), .open), (at(16), .open)]
            now = at(18)
        case .now:
            entries = []
            link.lastSuccessAt = at(20, day: 19)
            link.historyLoaded = true
            now = at(9)
        case .fullSplit:
            entries = [(at(9), .manual), (at(10), .firstOpen), (at(14), .open), (at(18, 30), .open)]
            now = at(19)
        }
        for (t, kind) in entries { link = link.recordingAttempt(at: t, kind: kind).recordingSuccess(at: t) }
        let mode: BankOpenRefreshMode = switch bank {
        case .rev: .onOpen
        case .ima: .dailyQuota
        default: .unknown
        }
        return bankOpenRefreshNote(link: link, mode: mode, now: now, calendar: local)
    }
}
#endif
