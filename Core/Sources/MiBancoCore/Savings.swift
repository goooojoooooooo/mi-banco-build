import Foundation

/// La cuenta remunerada de Revolut (Plan 12). Enable Banking solo da las cuentas de pago, así que el dueño pone su saldo
/// una vez (y, si quiere, el interés anual que le enseña Revolut) y desde ahí la app lo sigue: cada traspaso de la cuenta
/// de Revolut a la remunerada suma y cada uno de vuelta resta. Con interés, se suma una estimación día a día. Corregir el
/// saldo es poner una base nueva (importe y momento): lo de después cuenta desde ahí.
public struct SavingsAccount: Codable, Equatable, Sendable {
    /// Saldo que puso el dueño (base).
    public var baselineCents: Int
    /// Cuándo lo puso: los traspasos de antes ya están dentro.
    public var baselineAt: Date
    /// Interés anual en puntos básicos (200 = 2,00 %). nil = sin interés (no se escribe).
    public var annualRateBasisPoints: Int?
    /// Hora de la consulta de Revolut que siguió a poner la base (`Ledger.noteSavingsRefresh`): las filas de solo día del
    /// día de la base que llegaron en ella o antes ya estaban dentro del saldo que puso el dueño. nil = no hubo esa consulta
    /// (no se escribe).
    public var coveredThrough: Date?
    /// Lo que respondió el dueño a «¿Este traspaso de hoy ya estaba en el saldo que pusiste?», por el id del movimiento
    /// (`uuidString`). Solo para los traspasos por confirmar; nil = ninguna respuesta (no se escribe).
    public var transferAnswers: [String: SavingsTransferAnswer]?

    public init(baselineCents: Int, baselineAt: Date, annualRateBasisPoints: Int? = nil, coveredThrough: Date? = nil,
                transferAnswers: [String: SavingsTransferAnswer]? = nil) {
        self.baselineCents = baselineCents
        self.baselineAt = baselineAt
        self.annualRateBasisPoints = annualRateBasisPoints
        self.coveredThrough = coveredThrough
        self.transferAnswers = transferAnswers
    }
}

/// Respuesta del dueño a un traspaso por confirmar: «Sí, ya estaba» (nunca cuenta) o «No, súmalo» (cuenta).
public enum SavingsTransferAnswer: String, Codable, Equatable, Sendable {
    case alreadyIncluded, add
}

/// Lo que vale ahora la cuenta remunerada: base + traspasos + intereses. Siempre es una estimación.
public struct SavingsBalance: Equatable, Sendable {
    public let cents: Int
    /// Traspasos netos desde la base (positivo = entró dinero en la remunerada).
    public let transfersCents: Int
    /// Intereses estimados desde la base.
    public let interestCents: Int
    public let annualRateBasisPoints: Int?
    public let baselineAt: Date
}

/// Un cambio del saldo de la remunerada: cuándo y cuánto (positivo = entra).
public struct SavingsFlow: Equatable, Sendable {
    public let date: Date
    public let cents: Int

    public init(date: Date, cents: Int) {
        self.date = date
        self.cents = cents
    }
}

/// Palabras (sin mayúsculas ni tildes) de un traspaso con la cuenta remunerada: «To EUR Savings», «From EUR Savings»,
/// «A cuenta remunerada», «Ahorros». Más estrecha que `ownAccountWords`: los bolsillos y huchas sin interés («pocket»,
/// «vault», «hucha») son otras cuentas y no mueven este saldo.
private let savingsWords: Set<String> = ["savings", "ahorro", "ahorros", "remunerada"]

private func mentionsSavings(_ text: String?) -> Bool {
    guard let text else { return false }
    return foldedWords(text).contains { savingsWords.contains($0) }
}

/// true si el movimiento es un traspaso entre la cuenta de Revolut y su cuenta remunerada (por el texto del aviso, del
/// banco o del extracto). Nunca una compra en tienda.
public func isSavingsTransfer(_ m: Movement) -> Bool {
    m.bank == .rev && !m.isShop && (mentionsSavings(m.merchant) || mentionsSavings(m.bankMerchant))
}

/// Interés simple estimado, día a día: por cada día de `calendar` ya TERMINADO desde el día de la base (el de la base
/// incluido), el saldo al final de ese día (base + flujos de hasta ese día, nunca negativo) × interés anual / 365. No se
/// capitaliza: los intereses no generan intereses. Se suma en enteros y se redondea una vez al céntimo (mitad hacia arriba).
public func savingsInterestCents(baselineCents: Int, baselineAt: Date, flows: [SavingsFlow], annualRateBasisPoints: Int,
                                 now: Date, calendar: Calendar) -> Int {
    guard annualRateBasisPoints > 0 else { return 0 }
    let firstDay = calendar.startOfDay(for: baselineAt)
    let days = calendar.dateComponents([.day], from: firstDay, to: calendar.startOfDay(for: now)).day ?? 0
    guard days > 0 else { return 0 }
    let sorted = flows.sorted { $0.date < $1.date }
    var next = 0
    var principal = baselineCents
    var accrued = 0
    for k in 0..<days {
        guard let dayEnd = calendar.date(byAdding: .day, value: k + 1, to: firstDay) else { break }
        while next < sorted.count, sorted[next].date < dayEnd {
            principal += sorted[next].cents
            next += 1
        }
        accrued += max(0, principal) * annualRateBasisPoints
    }
    let divisor = 10_000 * 365
    return (accrued + divisor / 2) / divisor
}

/// Si un traspaso ya estaba en el saldo que puso el dueño: antes (dentro), después (suma) o no se sabe (por confirmar).
enum SavingsTransferTiming: Equatable, Sendable {
    case before, after, unsure
}

/// Un traspaso con la remunerada, ya sin duplicados, con su momento respecto a la base y la respuesta del dueño, si la hay.
struct SavingsTransferCandidate {
    let movement: Movement
    let timing: SavingsTransferTiming
    let answer: SavingsTransferAnswer?

    /// Mueve el saldo. La respuesta del dueño manda: «Sí, ya estaba» no cuenta nunca (aunque su apuntado llegue al día
    /// siguiente) y «No, súmalo» cuenta salvo que el traspaso sea anterior a la base. Sin respuesta, solo lo posterior.
    var counts: Bool {
        switch answer {
        case .alreadyIncluded: false
        case .add: timing != .before
        case nil: timing == .after
        }
    }
    /// Falta la respuesta del dueño.
    var awaitsAnswer: Bool { timing == .unsure && answer == nil }
}

/// Los traspasos con la remunerada, ya sin duplicados: los del libro tal como quedan tras fusionar las fuentes (un aviso
/// enlazado con su registro es UN movimiento; lo borrado ya no está), sin los «no es mío» ni los que el dueño dice que no
/// son la remunerada (`ownTransfer == false`), y sin las copias que la app ya reconoce como el mismo dinero: el pendiente
/// que tiene su apuntado (`twinPairs`: el par se juzga junto), el capturado sin confirmar (`unconfirmedCaptureIDs`) y la
/// fila del banco o del extracto de un capturado sin enlazar (mismo importe con signo, a un día de Madrid o menos; uno a
/// uno): el par lo representa el capturado, que trae la hora exacta. Primero se quitan las copias, sobre TODOS los
/// traspasos, y solo después se mira la base (`savingsTransferTiming`): un aviso de antes de la base se lleva su fila.
func savingsTransferCandidates(in state: LedgerState, account: SavingsAccount, now: Date) -> [SavingsTransferCandidate] {
    let candidates = state.movements.filter { isSavingsTransfer($0) && !$0.flaggedNotMine && $0.ownTransfer != false }
    guard !candidates.isEmpty else { return [] }
    // Lectura neutra: todo apuntado del banco cuenta como visto, así cada pendiente con su apuntado se empareja. El par es UN
    // traspaso: lo representa el apuntado, y manda el más temprano de los dos (si el pendiente ya estaba en el saldo
    // puesto, su apuntado también; si alguno es dudoso, el par lo es).
    let neutral = ManualBalance(cents: 0, setAt: .distantFuture, origin: .bank)
    let pairs = Ledger.twinPairs(state.movements, bank: .rev, base: neutral)
    var pendingOf: [UUID: Movement] = [:]
    for pair in pairs { pendingOf[pair.booked.id] = pair.pending }
    var skip = Set(pairs.map(\.pending.id))
    skip.formUnion(unconfirmedCaptureIDs(in: state, now: now))
    let rows = candidates.filter { $0.source.isBankSourced && !skip.contains($0.id) }
    var usedRows = Set<UUID>()
    let captures = candidates
        .filter { !$0.source.isBankSourced && $0.bankRef == nil && $0.statementRef == nil && !skip.contains($0.id) }
        .sorted { $0.date < $1.date }
    for capture in captures {
        let day = madridCalendar.startOfDay(for: capture.date)
        let twin = rows.filter { row in
            guard !usedRows.contains(row.id), row.amountCents == capture.amountCents else { return false }
            let apart = madridCalendar.dateComponents([.day], from: day, to: madridCalendar.startOfDay(for: row.date)).day ?? Int.max
            return abs(apart) <= 1
        }.min { abs($0.date.timeIntervalSince(capture.date)) < abs($1.date.timeIntervalSince(capture.date)) }
        if let twin {
            usedRows.insert(twin.id)
            skip.insert(twin.id)
        }
    }
    let answers = account.transferAnswers ?? [:]
    return candidates.compactMap { m in
        guard !skip.contains(m.id) else { return nil }
        var timing = savingsTransferTiming(m, account)
        var answer = answers[m.id.uuidString]
        if let pending = pendingOf[m.id] {
            let pendingTiming = savingsTransferTiming(pending, account)
            if pendingTiming == .before || timing == .before {
                timing = .before
            } else if pendingTiming == .unsure {
                timing = .unsure
            }
            answer = answer ?? answers[pending.id.uuidString]
        }
        return SavingsTransferCandidate(movement: m, timing: timing, answer: answer)
    }
}

/// Los movimientos que mueven la remunerada: los posteriores a la base y los dudosos a los que el dueño dijo «No, súmalo».
public func countedSavingsTransfers(in state: LedgerState, account: SavingsAccount, now: Date) -> [Movement] {
    savingsTransferCandidates(in: state, account: account, now: now).filter(\.counts).map(\.movement)
}

/// ¿Ya estaba este traspaso en el saldo que puso el dueño? Nunca se pierde uno en silencio ni se infla sin preguntar.
/// - Con hora (aviso, Cartera, extracto, o fila del banco enlazada a un aviso): su hora real frente a la de la base.
/// - Fila de solo día (Enable Banking, a mediodía de Madrid): por días de Madrid. Un día anterior al de la base ya estaba
///   dentro; uno posterior, no. Del MISMO día: vista por primera vez (`importedAt`, o `linkedAt` de un capturado) antes de
///   la base o en la consulta de Revolut que siguió a ponerla (`coveredThrough`), ya estaba dentro; vista después de esa
///   consulta, suma. Sin esa consulta (no se hizo, se negó o falló) y vista después de la base no se sabe: por confirmar.
func savingsTransferTiming(_ m: Movement, _ account: SavingsAccount) -> SavingsTransferTiming {
    guard m.dayOnly else { return m.date > account.baselineAt ? .after : .before }
    let day = madridCalendar.startOfDay(for: m.date)
    let baseDay = madridCalendar.startOfDay(for: account.baselineAt)
    if day != baseDay { return day > baseDay ? .after : .before }
    let firstSeen = m.source.isBankSourced ? m.importedAt : (m.linkedAt ?? m.importedAt)
    guard let firstSeen else { return .unsure }
    if firstSeen <= account.baselineAt { return .before }
    guard let covered = account.coveredThrough else { return .unsure }
    if firstSeen > covered { return .after }
    // Lo que trajo esa consulta ya estaba dentro solo si acabó enseguida (60 s): una más tardía (el reintento tras los
    // 120 s entre consultas) pudo traer un traspaso hecho después de poner el saldo. Se pregunta.
    return covered.timeIntervalSince(account.baselineAt) > savingsQuickSyncWindow ? .unsure : .before
}

/// Cuánto puede tardar la consulta de después de guardar para que lo que traiga se tome por «ya estaba».
let savingsQuickSyncWindow: TimeInterval = 60

/// Los ids de los traspasos que esperan la respuesta del dueño (no mueven la remunerada todavía).
func savingsTransferIDsAwaitingAnswer(in state: LedgerState, now: Date) -> Set<UUID> {
    guard let account = state.savings else { return [] }
    return Set(savingsTransferCandidates(in: state, account: account, now: now).filter(\.awaitsAnswer).map(\.movement.id))
}

extension Ledger {
    /// Pone (o corrige) el saldo de la cuenta remunerada: pasa a ser la base nueva, con este momento.
    public mutating func setSavings(balanceCents: Int, annualRateBasisPoints: Int?, now: Date) {
        let rate = annualRateBasisPoints.flatMap { $0 > 0 ? $0 : nil }
        state.savings = SavingsAccount(baselineCents: balanceCents, baselineAt: now, annualRateBasisPoints: rate)
    }

    /// ¿Guardar este saldo en el editor sería una base nueva? Solo si cambia el importe respecto al que se ve ahora (o si
    /// aún no hay remunerada). Una base nueva incluye lo que esté por confirmar: el editor lo dice antes de guardar.
    public func savingsSaveStartsNewBaseline(balanceCents: Int, now: Date) -> Bool {
        guard state.savings != nil, let shown = savingsBalance(now: now) else { return true }
        return shown.cents != balanceCents
    }

    /// Guardar desde el editor. Con el mismo saldo que se ve (solo cambia el interés, o nada) se queda la base, la consulta
    /// que la cubre y las respuestas; con otro saldo, base nueva (`setSavings`). Devuelve si se puso una base nueva.
    @discardableResult
    public mutating func saveSavings(balanceCents: Int, annualRateBasisPoints: Int?, now: Date) -> Bool {
        guard savingsSaveStartsNewBaseline(balanceCents: balanceCents, now: now) else {
            let rate = annualRateBasisPoints.flatMap { $0 > 0 ? $0 : nil }
            if state.savings?.annualRateBasisPoints != rate { state.savings?.annualRateBasisPoints = rate }
            return false
        }
        setSavings(balanceCents: balanceCents, annualRateBasisPoints: annualRateBasisPoints, now: now)
        return true
    }

    /// Deja de seguir la cuenta remunerada: el libro queda como si nunca se hubiera puesto.
    public mutating func removeSavings() {
        state.savings = nil
    }

    /// La consulta de Revolut que se pide al guardar la base terminó bien a la hora `syncedAt`: lo que trajo ya estaba en el
    /// saldo que puso el dueño. Solo vale la primera, y solo si llega en los 15 minutos siguientes a la base (otra consulta
    /// más tarde podría traer traspasos hechos después de la base).
    public mutating func noteSavingsRefresh(syncedAt: Date) {
        guard var account = state.savings, account.coveredThrough == nil, syncedAt >= account.baselineAt,
              syncedAt.timeIntervalSince(account.baselineAt) <= Self.savingsRefreshWindow else { return }
        account.coveredThrough = syncedAt
        state.savings = account
    }

    static let savingsRefreshWindow: TimeInterval = 15 * 60

    /// Traspasos del día de la base que no se sabe si ya estaban en el saldo que puso el dueño y a los que aún no ha
    /// respondido. No mueven el saldo (ni el total) hasta que responda. Del más antiguo al más nuevo.
    public func savingsTransfersToConfirm(now: Date) -> [Movement] {
        guard let account = state.savings else { return [] }
        return savingsTransferCandidates(in: state, account: account, now: now)
            .filter(\.awaitsAnswer).map(\.movement).sorted { $0.date < $1.date }
    }

    /// Respuesta del dueño a un traspaso por confirmar: `alreadyIncluded` = «Sí, ya estaba» (nunca cuenta); si no, «No,
    /// súmalo» (cuenta). Vale para esta base: poner otra empieza de cero.
    public mutating func answerSavingsTransfer(id: UUID, alreadyIncluded: Bool) {
        guard var account = state.savings else { return }
        let answer: SavingsTransferAnswer = alreadyIncluded ? .alreadyIncluded : .add
        // Las de movimientos que ya no están en el libro se van.
        let present = Set(state.movements.map(\.id.uuidString))
        var answers = (account.transferAnswers ?? [:]).filter { present.contains($0.key) }
        answers[id.uuidString] = answer
        // El par pendiente↔apuntado es UN traspaso: la respuesta va con los dos, así sigue al que quede.
        let neutral = ManualBalance(cents: 0, setAt: .distantFuture, origin: .bank)
        for pair in Ledger.twinPairs(state.movements, bank: .rev, base: neutral)
        where pair.pending.id == id || pair.booked.id == id {
            answers[pair.pending.id.uuidString] = answer
            answers[pair.booked.id.uuidString] = answer
        }
        account.transferAnswers = answers
        state.savings = account
    }

    /// La sincronización va a borrar estos movimientos (pendientes que el banco ya no da). Si uno tenía su apuntado con
    /// otra clave, lo que decidía pasa al apuntado: su respuesta, o «ya estaba» si era de antes de la base. Así el
    /// traspaso no se pregunta dos veces ni cuenta tras «Sí, ya estaba». Las respuestas de los borrados se van.
    mutating func carrySavingsAnswers(removing ids: Set<UUID>) {
        guard var account = state.savings, !ids.isEmpty else { return }
        var answers = account.transferAnswers ?? [:]
        let neutral = ManualBalance(cents: 0, setAt: .distantFuture, origin: .bank)
        for pair in Ledger.twinPairs(state.movements, bank: .rev, base: neutral)
        where ids.contains(pair.pending.id) && !ids.contains(pair.booked.id) && isSavingsTransfer(pair.booked) {
            let carried = answers[pair.pending.id.uuidString]
                ?? (savingsTransferTiming(pair.pending, account) == .before ? .alreadyIncluded : nil)
            if let carried, answers[pair.booked.id.uuidString] == nil { answers[pair.booked.id.uuidString] = carried }
        }
        for id in ids { answers[id.uuidString] = nil }
        account.transferAnswers = answers.isEmpty ? nil : answers
        if account != state.savings { state.savings = account }
    }

    /// El movimiento se borró o es «no es mío»: su respuesta se va con él (y sin respuestas el campo no se escribe).
    mutating func forgetSavingsAnswer(for id: UUID) {
        guard var account = state.savings, var answers = account.transferAnswers,
              answers.removeValue(forKey: id.uuidString) != nil else { return }
        account.transferAnswers = answers.isEmpty ? nil : answers
        state.savings = account
    }

    /// Lo que vale ahora la cuenta remunerada; nil si el dueño no la ha puesto.
    public func savingsBalance(now: Date) -> SavingsBalance? {
        guard let account = state.savings else { return nil }
        // Un traspaso que SALE de la cuenta de Revolut (pago) ENTRA en la remunerada, y al revés.
        let flows = countedSavingsTransfers(in: state, account: account, now: now)
            .map { SavingsFlow(date: $0.date, cents: -$0.amountCents) }
        let transfers = flows.reduce(0) { $0 + $1.cents }
        let interest = account.annualRateBasisPoints.map {
            savingsInterestCents(baselineCents: account.baselineCents, baselineAt: account.baselineAt, flows: flows,
                                 annualRateBasisPoints: $0, now: now, calendar: madridCalendar)
        } ?? 0
        return SavingsBalance(cents: account.baselineCents + transfers + interest, transfersCents: transfers,
                              interestCents: interest, annualRateBasisPoints: account.annualRateBasisPoints,
                              baselineAt: account.baselineAt)
    }

    /// EL total (la única fuente para Inicio, la Live Activity, el asistente y el resumen): los saldos de los bancos
    /// (`banksTotal()`) más la cuenta remunerada, si la hay. Con solo la remunerada puesta, es ella.
    public func total(now: Date) -> Int? {
        let banks = banksTotal()
        guard let savings = savingsBalance(now: now)?.cents else { return banks }
        return (banks ?? 0) + savings
    }
}

/// Texto de un campo de interés anual -> puntos básicos («2,00» = 200), o nil si no se entiende, pasa del 100 % o lleva
/// «€». Acepta el «%» y 0, 1 o 2 decimales tras `,` o `.`, como los saldos.
public func parseAnnualRateInput(_ text: String) -> Int? {
    guard !text.contains("€") else { return nil }
    let clean = text.filter { $0 != "%" }
    guard let bp = parseBalanceInput(clean), (0...10_000).contains(bp) else { return nil }
    return bp
}

/// «2,00 %» (con espacio fino de no separación, como `formatPercentTenths`).
public func formatAnnualRate(_ basisPoints: Int) -> String {
    let m = basisPoints.magnitude
    let frac = m % 100
    return "\(basisPoints < 0 ? "-" : "")\(m / 100),\(frac < 10 ? "0" : "")\(frac)\u{00A0}%"
}

/// La pregunta de un traspaso por confirmar, que dice de cuál habla: su importe y su día («de hoy» o «del 10 de
/// noviembre»). Con el ojo cerrado, sin ninguna cifra: ni importe ni fecha.
public func savingsConfirmQuestion(_ transfer: Movement, baselineAt: Date, now: Date, hidden: Bool) -> String {
    let today = madridCalendar.isDate(baselineAt, inSameDayAs: now)
    if hidden {
        return today ? "¿El traspaso de hoy ya estaba en el saldo que pusiste?"
            : "¿El traspaso del día en que pusiste el saldo ya estaba en él?"
    }
    let amount = formatEUR(abs(transfer.amountCents))
    let parts = madridCalendar.dateComponents([.day, .month], from: baselineAt)
    let months = ["enero", "febrero", "marzo", "abril", "mayo", "junio", "julio", "agosto", "septiembre", "octubre",
                  "noviembre", "diciembre"]
    let day = today ? "de hoy" : "del \(parts.day ?? 1) de \(months[max(0, min(11, (parts.month ?? 1) - 1))])"
    return "¿El traspaso de \(amount) \(day) ya estaba en el saldo que pusiste?"
}

/// Hacia dónde va un traspaso por confirmar, visto desde la remunerada (el importe va aparte, con su máscara).
public func savingsConfirmDirection(_ m: Movement) -> String {
    m.amountCents < 0 ? "Entra en la remunerada" : "Sale de la remunerada"
}

/// Estado de la fila de la cuenta remunerada: «estimado · 2,00 % anual». Con el ojo cerrado, sin ninguna cifra
/// (tampoco la del interés): «estimado · •,•• % anual».
public func savingsStatusText(annualRateBasisPoints: Int?, hidden: Bool) -> String {
    guard let rate = annualRateBasisPoints, rate > 0 else { return "estimado" }
    return "estimado · \(hidden ? "•,••\u{00A0}%" : formatAnnualRate(rate)) anual"
}
