import Foundation

// Lo último que llegó por «Pasar aviso a Onyx», por banco y «sin identificar», para que el dueño vea en Ajustes que la
// automatización funciona. Solo la hora y lo que hizo Onyx con el aviso: nunca importes, comercios ni el texto.

/// Qué hizo Onyx con un aviso recibido por «Pasar aviso a Onyx».
public enum QuickNoticeResult: String, Codable, Equatable, Sendable {
    /// Se apuntó un movimiento (o completó uno del banco).
    case recorded
    /// Era un aviso que ya estaba apuntado (el mismo, entregado otra vez).
    case alreadyRecorded
    /// No era un movimiento (código, aprobación, sin importe…).
    case ignored
    /// Tenía importe pero no se entendió: queda en los avisos sin leer.
    case unread
    /// No se supo de qué banco era: queda en los avisos sin leer, sin tocar ningún saldo.
    case unidentified
    /// Llegó sin texto.
    case empty
    /// Decía que se movió dinero pero sin importe: queda en los avisos sin leer de ese banco.
    case noAmount
}

/// El último aviso de una línea del registro: cuándo y qué se hizo con él.
public struct QuickNoticeSighting: Codable, Equatable, Sendable {
    public var date: Date
    public var result: QuickNoticeResult

    public init(date: Date, result: QuickNoticeResult) {
        self.date = date
        self.result = result
    }
}

/// La clave de la línea del registro: el banco (`BankID.rawValue`) o `none` si no se supo.
public func quickNoticeLogKey(_ bank: BankID?) -> String { bank?.rawValue ?? "none" }

/// Lo que devuelve `Ledger.passQuickNotice`: la entrada que se apuntó (si la hubo), su resultado en el libro y lo que
/// queda en el registro.
public struct QuickNoticePass: Sendable {
    public let input: IngestInput?
    public let outcome: IngestOutcome?
    public let result: QuickNoticeResult
}

extension Ledger {
    /// Todo lo que hace «Pasar aviso a Onyx» con el libro: lee el texto (con el banco fijado, si lo hay), lo apunta y
    /// deja en el registro cuándo llegó y qué se hizo. Un texto vacío solo queda en el registro.
    public mutating func passQuickNotice(_ raw: String?, bank: BankID?, now: Date) -> QuickNoticePass {
        let pass: QuickNoticePass
        let key: String
        switch quickNoticeDecision(raw, bank: bank) {
        case .empty:
            pass = QuickNoticePass(input: nil, outcome: nil, result: .empty)
            key = quickNoticeLogKey(bank)
        case .ignoredWithoutBank:
            pass = QuickNoticePass(input: nil, outcome: nil, result: .ignored)
            key = quickNoticeLogKey(nil)
        case .input(let input):
            let outcome = ingest(input, now: now)
            switch input {
            case .notification(let b, _, _, _):
                key = quickNoticeLogKey(b)
                pass = QuickNoticePass(input: input, outcome: outcome, result: Self.quickNoticeResult(outcome))
            case .unattributedNotice, .wallet:
                key = quickNoticeLogKey(nil)
                pass = QuickNoticePass(input: input, outcome: outcome, result: .unidentified)
            }
        }
        var log = state.quickNoticeLog ?? [:]
        log[key] = QuickNoticeSighting(date: now, result: pass.result)
        state.quickNoticeLog = log
        return pass
    }

    private static func quickNoticeResult(_ outcome: IngestOutcome) -> QuickNoticeResult {
        switch outcome {
        case .stored, .merged: .recorded
        case .duplicate: .alreadyRecorded
        case .ignored: .ignored
        case .unread: .unread
        case .unreadWithoutAmount: .noAmount
        }
    }
}

/// Una línea de «Últimos avisos» en Ajustes.
public struct QuickNoticeLogRow: Equatable, Sendable, Identifiable {
    public let id: String
    public let title: String
    public let detail: String
}

/// Lo que se dice de cada resultado, en minúscula (va detrás de la hora).
public func quickNoticeResultText(_ result: QuickNoticeResult) -> String {
    switch result {
    case .recorded: "apuntado"
    case .alreadyRecorded: "apuntado (ya lo tenía)"
    case .ignored: "ignorado: no era un movimiento"
    case .unread: "sin entender: guardado para revisarlo"
    case .unidentified: "sin identificar"
    case .empty: "vacío"
    case .noAmount: "sin importe: guardado para revisarlo"
    }
}

/// Las cuatro líneas de «Últimos avisos»: Revolut, imagin, Trade Republic y «Sin identificar».
public func quickNoticeLogRows(_ state: LedgerState, calendar: Calendar = .current) -> [QuickNoticeLogRow] {
    let lines: [(BankID?, String)] = [(.rev, BankID.rev.displayName), (.ima, BankID.ima.displayName),
                                       (.tr, BankID.tr.displayName), (nil, "Sin identificar")]
    return lines.map { bank, title in
        let key = quickNoticeLogKey(bank)
        guard let seen = state.quickNoticeLog?[key] else {
            return QuickNoticeLogRow(id: key, title: title, detail: "Aún no ha llegado ningún aviso")
        }
        let time = calendar.dateComponents([.hour, .minute], from: seen.date)
        func two(_ n: Int?) -> String { let v = n ?? 0; return v < 10 ? "0\(v)" : "\(v)" }
        let when = "\(guideShortDate(seen.date, calendar: calendar)), \(two(time.hour)):\(two(time.minute))"
        return QuickNoticeLogRow(id: key, title: title,
                                 detail: "Último aviso: \(when) · \(quickNoticeResultText(seen.result))")
    }
}
