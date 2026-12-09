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
    /// Apuntados que heredaron la duda de su pendiente (desaparecido, con otra clave): siguen por confirmar aunque por sí
    /// solos parezcan posteriores. Por id (`uuidString`); nil = ninguno (no se escribe).
    public var unsureTransferIDs: [String]?
    /// Pendientes por confirmar (o ya respondidos, o de antes de la base) que el banco dejó de dar sin que hubiera llegado
    /// su apuntado: esperan a que llegue (mismo importe, texto de la remunerada, a 3 días o menos) para pasarle su respuesta o
    /// su duda. Como mucho 20 y 10 días. nil = ninguno (no se escribe).
    public var waitingTransfers: [SavingsWaitingTransfer]?
    /// Apuntados que ya recibieron su resultado sin tener un par cierto (ronda 5): no vuelven a ser el apuntado de ningún
    /// pendiente. Solo mientras algún pendiente que sigue pudiera tomarlos por el suyo. nil = ninguno (no se escribe).
    public var settledTransferIDs: [String]?

    public init(baselineCents: Int, baselineAt: Date, annualRateBasisPoints: Int? = nil, coveredThrough: Date? = nil,
                transferAnswers: [String: SavingsTransferAnswer]? = nil, unsureTransferIDs: [String]? = nil,
                waitingTransfers: [SavingsWaitingTransfer]? = nil, settledTransferIDs: [String]? = nil) {
        self.baselineCents = baselineCents
        self.baselineAt = baselineAt
        self.annualRateBasisPoints = annualRateBasisPoints
        self.coveredThrough = coveredThrough
        self.transferAnswers = transferAnswers
        self.unsureTransferIDs = unsureTransferIDs
        self.waitingTransfers = waitingTransfers
        self.settledTransferIDs = settledTransferIDs
    }
}

/// Un pendiente con la remunerada que el banco dejó de dar antes de que llegara su apuntado (`SavingsAccount.waitingTransfers`).
public struct SavingsWaitingTransfer: Codable, Equatable, Sendable {
    public var amountCents: Int
    /// Fecha del pendiente (día de Madrid).
    public var date: Date
    /// Cuándo desapareció: el apuntado tiene que llegar después.
    public var removedAt: Date
    /// La respuesta que pasa al apuntado; nil = la duda («por confirmar»).
    public var answer: SavingsTransferAnswer?

    public init(amountCents: Int, date: Date, removedAt: Date, answer: SavingsTransferAnswer?) {
        self.amountCents = amountCents
        self.date = date
        self.removedAt = removedAt
        self.answer = answer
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
    let rate = min(annualRateBasisPoints, 100_000)
    let firstDay = calendar.startOfDay(for: baselineAt)
    let rawDays = calendar.dateComponents([.day], from: firstDay, to: calendar.startOfDay(for: now)).day ?? 0
    guard rawDays > 0 else { return 0 }
    // Tope de seguridad (100 años) y suma sin desbordamiento ante copias corruptas.
    let days = min(rawDays, 36_500)
    let sorted = flows.sorted { $0.date < $1.date }
    var next = 0
    var principal = baselineCents
    var accrued = 0
    let divisor = 10_000 * 365
    for k in 0..<days {
        guard let dayEnd = calendar.date(byAdding: .day, value: k + 1, to: firstDay) else { break }
        while next < sorted.count, sorted[next].date < dayEnd {
            let (sum, ov) = principal.addingReportingOverflow(sorted[next].cents)
            principal = ov ? (sorted[next].cents >= 0 ? Int.max / 2 : Int.min / 2) : sum
            next += 1
        }
        let positive = max(0, principal)
        let (daily, mulOv) = positive.multipliedReportingOverflow(by: rate)
        if mulOv {
            accrued = Int.max - divisor
            break
        }
        let (total, addOv) = accrued.addingReportingOverflow(daily)
        if addOv || total > Int.max - divisor {
            accrued = Int.max - divisor
            break
        }
        accrued = total
    }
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
/// de un par cierto (`savingsPairing`: el par se juzga junto), el capturado sin confirmar (`unconfirmedCaptureIDs`) y la
/// fila del banco o del extracto de un capturado sin enlazar (mismo importe con signo, a un día de Madrid o menos; uno a
/// uno): el par lo representa el capturado, que trae la hora exacta. Primero se quitan las copias, sobre TODOS los
/// traspasos, y solo después se mira la base (`savingsTransferTiming`): un aviso de antes de la base se lleva su fila.
func savingsTransferCandidates(in state: LedgerState, account: SavingsAccount, now: Date) -> [SavingsTransferCandidate] {
    let candidates = state.movements.filter { isSavingsTransfer($0) && !$0.flaggedNotMine && $0.ownTransfer != false }
    guard !candidates.isEmpty else { return [] }
    // El par CIERTO (`savingsPairing`: un solo pendiente posible para el apuntado y un solo apuntado para el pendiente) es
    // UN traspaso: lo representa el apuntado, y manda el más temprano de los dos (si el pendiente ya estaba en el saldo
    // puesto, su apuntado también; si alguno es dudoso, el par lo es). Sin par cierto nada se junta: cada fila se juzga
    // sola, y al apuntado lo decide `carrySavingsAnswers` cuando se va un pendiente posible (hasta entonces, escondido).
    let pairing = savingsPairing(in: state.movements, answers: account.transferAnswers ?? [:],
                                 doubts: Set(account.unsureTransferIDs ?? []),
                                 settled: Set(account.settledTransferIDs ?? []))
    let pairs = pairing.certain
    var pendingOf: [UUID: Movement] = [:]
    for pair in pairs { pendingOf[pair.booked.id] = pair.pending }
    var skip = Set(pairs.map(\.pending.id))
    // Cierre: el apuntado sin par cierto, sin respuesta, sin duda y sin decidir (`settled`) que aún tiene pendientes
    // posibles en el libro espera escondido: esos pendientes ya cuentan, se preguntan o quedan fuera por sí mismos. Se
    // decide cuando se va uno de ellos (`carrySavingsAnswers`).
    let answered = account.transferAnswers ?? [:]
    for (booked, _) in pairing.pendingOf where pendingOf[booked] == nil && answered[booked.uuidString] == nil {
        skip.insert(booked)
    }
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
    let inheritedDoubt = Set(account.unsureTransferIDs ?? [])
    return candidates.compactMap { m in
        guard !skip.contains(m.id) else { return nil }
        // La duda heredada de su pendiente manda: nunca pasa a «claramente posterior» por haber llegado más tarde.
        var timing = inheritedDoubt.contains(m.id.uuidString) ? .unsure : savingsTransferTiming(m, account)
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

/// A qué resultado lleva un pendiente con la remunerada para el apuntado que lo sustituya (ronda 5).
enum SavingsOutcome: Hashable {
    /// «No, súmalo» del dueño.
    case add
    /// «Sí, ya estaba» del dueño, o de antes de la base.
    case included
    /// Claramente posterior a la base, sin respuesta ni duda.
    case after
    /// Por confirmar.
    case doubt
    /// «No es mío».
    case notMine
    /// El dueño dijo que no es la remunerada (`ownTransfer == false`).
    case notSavings
}

/// Ronda 5. De qué apuntado puede ser cada pendiente con la remunerada. Los candidatos son TODOS los de la ventana de
/// `twinPairs` (`Ledger.twinCandidates`: mismo importe con signo, apuntado visto a la vez o después, de 0 a 5 días después,
/// mismo texto), sigan en el libro o se vayan en esta consulta; la cercanía no cuenta.
/// - Par CIERTO: el apuntado tiene un solo pendiente posible y ese pendiente un solo apuntado posible. Solo ese par cambia
///   en el sitio, se juzga junto y pasa su estado (respuesta, duda, momento, marcas), como siempre.
/// - Si no, nada se deduce de la identidad: ver `Ledger.carrySavingsAnswers`.
struct SavingsPairing {
    /// Los pares ciertos.
    var certain: [(pending: Movement, booked: Movement)] = []
    /// Pendiente → todos los apuntados que podían ser el suyo.
    var bookedOf: [UUID: [Movement]] = [:]
    /// Apuntado → todos los pendientes que podían ser el suyo.
    var pendingOf: [UUID: [Movement]] = [:]
}

/// Ver `SavingsPairing`. Pendientes: todos los traspasos con la remunerada, también los marcados «no es mío» o «no es la
/// remunerada» (su marca es un resultado más). Apuntados: los que aún no han recibido lo suyo. Uno marcado por el dueño
/// como ajeno, uno por confirmar, o uno que ya tomó su resultado sin par cierto (`settled`) no es el apuntado de nadie; uno
/// con respuesta solo lo es del pendiente que lleva esa misma respuesta (el par cierto al que respondió el dueño).
/// `removing`: lo que la consulta va a borrar; los apuntados de ahí no cuentan (los pendientes sí: son los que se van).
func savingsPairing(in movements: [Movement], answers: [String: SavingsTransferAnswer], doubts: Set<String>,
                    settled: Set<String>, removing: Set<UUID> = []) -> SavingsPairing {
    let rows = movements.filter { m in
        guard isSavingsTransfer(m) else { return false }
        if m.bankStatus == .pending { return true }
        return !m.flaggedNotMine && m.ownTransfer != false && !removing.contains(m.id)
    }
    let neutral = ManualBalance(cents: 0, setAt: .distantFuture, origin: .bank)
    let found = Ledger.twinCandidates(rows, bank: .rev, base: neutral)
    var out = SavingsPairing()
    for pair in found.pairs {
        let pending = found.pending[pair.p], booked = found.booked[pair.b]
        let key = booked.id.uuidString
        if settled.contains(key) || doubts.contains(key) { continue }
        if let own = answers[key], answers[pending.id.uuidString] != own { continue }
        out.bookedOf[pending.id, default: []].append(booked)
        out.pendingOf[booked.id, default: []].append(pending)
    }
    for pending in found.pending {
        guard let only = out.bookedOf[pending.id], only.count == 1, out.pendingOf[only[0].id]?.count == 1 else { continue }
        out.certain.append((pending, only[0]))
    }
    return out
}

extension Ledger {
    /// Pone (o corrige) el saldo de la cuenta remunerada: pasa a ser la base nueva, con este momento.
    public mutating func setSavings(balanceCents: Int, annualRateBasisPoints: Int?, now: Date) {
        let rate = annualRateBasisPoints.flatMap { $0 > 0 ? $0 : nil }
        state.savings = SavingsAccount(baselineCents: balanceCents, baselineAt: now, annualRateBasisPoints: rate)
    }

    /// ¿Guardar este saldo en el editor sería una base nueva? Solo si cambia el importe respecto al que se ve ahora (o si
    /// aún no hay remunerada). Una base nueva incluye lo que esté por confirmar: el editor lo dice antes de guardar.
    /// `shownCents`: la cifra que enseñaba la hoja (la de su instantánea). Se compara con ESA, no con la de ahora: pasada la
    /// medianoche la de ahora ya lleva un día más de interés y «Guardar» sin tocar nada no debe poner base nueva.
    public func savingsSaveStartsNewBaseline(balanceCents: Int, now: Date, shownCents: Int? = nil) -> Bool {
        guard state.savings != nil, let shown = shownCents ?? savingsBalance(now: now)?.cents else { return true }
        return shown != balanceCents
    }

    /// Guardar desde el editor. Con el mismo saldo que se ve (solo cambia el interés, o nada) se queda la base, la consulta
    /// que la cubre y las respuestas; con otro saldo, base nueva (`setSavings`). Devuelve si se puso una base nueva.
    @discardableResult
    public mutating func saveSavings(balanceCents: Int, annualRateBasisPoints: Int?, now: Date, shownCents: Int? = nil) -> Bool {
        guard savingsSaveStartsNewBaseline(balanceCents: balanceCents, now: now, shownCents: shownCents) else {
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
        // El par pendiente↔apuntado CIERTO es UN traspaso: la respuesta va con los dos, así sigue al que quede. Sin par
        // cierto solo la lleva la fila a la que respondió el dueño: nada se reparte por identidad.
        let pairing = savingsPairing(in: state.movements, answers: answers, doubts: Set(account.unsureTransferIDs ?? []),
                                     settled: Set(account.settledTransferIDs ?? []))
        answers[id.uuidString] = answer
        for pair in pairing.certain where pair.pending.id == id || pair.booked.id == id {
            answers[pair.pending.id.uuidString] = answer
            answers[pair.booked.id.uuidString] = answer
        }
        account.transferAnswers = answers
        let doubts = (account.unsureTransferIDs ?? []).filter { present.contains($0) && answers[$0] == nil }
        account.unsureTransferIDs = doubts.isEmpty ? nil : doubts
        state.savings = account
    }

    /// La conciliación iba a cambiar EN EL SITIO el pendiente `pending` (que el banco ya no da) por el apuntado `booked`,
    /// que llega con otra clave (el movimiento seguiría siendo el mismo, con su respuesta, su momento y sus marcas). Solo
    /// vale si el par es CIERTO (`savingsPairing`): ningún otro pendiente con la remunerada podía ser el de ese apuntado y
    /// ese pendiente no tiene otro apuntado posible, contando lo que ya está en el libro y lo que trae este lote
    /// (`incoming`, con `booked` dentro). Sin remunerada puesta, o si no son traspasos con ella, siempre vale.
    func savingsFlipIsAmbiguous(pending: Movement, booked: Movement, incoming: [Movement]) -> Bool {
        guard let account = state.savings, isSavingsTransfer(pending), isSavingsTransfer(booked) else { return false }
        let pairing = savingsPairing(in: state.movements + incoming, answers: account.transferAnswers ?? [:],
                                     doubts: Set(account.unsureTransferIDs ?? []),
                                     settled: Set(account.settledTransferIDs ?? []))
        let otherPending = (pairing.pendingOf[booked.id] ?? []).contains { $0.id != pending.id }
        let otherBooked = (pairing.bookedOf[pending.id] ?? []).contains { $0.id != booked.id }
        return otherPending || otherBooked
    }

    /// Tras meter el lote del banco y antes de borrar los pendientes que ya no vienen (`ids`). `added`: las filas que este
    /// lote añadió. Decide qué recibe cada apuntado con la remunerada (ronda 5, `savingsPairing`):
    /// 1. Par CIERTO cuyo pendiente se va: como siempre. Pasa su respuesta, o «ya estaba» si era de antes de la base, o la
    ///    duda (`unsureTransferIDs`), o su marca «no es mío» / «no es la remunerada»; uno claramente posterior no pasa nada.
    /// 2. Sin par cierto (el apuntado tiene dos o más pendientes posibles, o su pendiente dos o más apuntados): nada se
    ///    deduce de la identidad. Un apuntado del que se va un pendiente posible (no antes: mientras todos siguen espera
    ///    escondido, ver `savingsTransferCandidates`) toma un resultado solo
    ///    si TODOS sus pendientes posibles llevan al mismo («No, súmalo» del dueño; «ya estaba», dado o de antes de la base;
    ///    claramente posterior; o la misma marca) y los apuntados del grupo no son más que los pendientes del grupo con ese
    ///    resultado. Si no, queda por confirmar. La nota y la categoría pasan solo si todos sus pendientes las comparten.
    ///    El pendiente que sigue no cambia: cuenta, se pregunta o queda fuera por sí mismo.
    /// 3. Un apuntado decidido así ya recibió lo suyo (`settledTransferIDs`): no vuelve a ser el de ningún pendiente.
    /// 4. Lo que decidía un pendiente que se va y no encontró apuntado espera en `waitingTransfers`.
    /// Las respuestas de los borrados se van.
    mutating func carrySavingsAnswers(removing ids: Set<UUID>, added: Set<UUID> = [], now: Date) {
        guard var account = state.savings else { return }
        let before = account
        let given = account.transferAnswers ?? [:]
        let doubted = Set(account.unsureTransferIDs ?? [])
        var answers = given
        var doubts = doubted
        var settled = Set(account.settledTransferIDs ?? [])
        var waiting = account.waitingTransfers ?? []
        guard !ids.isEmpty || !added.isEmpty || !settled.isEmpty else { return }
        let pairing = savingsPairing(in: state.movements, answers: given, doubts: doubted, settled: settled, removing: ids)
        func outcome(_ pending: Movement) -> SavingsOutcome {
            if pending.flaggedNotMine { return .notMine }
            if pending.ownTransfer == false { return .notSavings }
            if let answer = given[pending.id.uuidString] { return answer == .add ? .add : .included }
            if doubted.contains(pending.id.uuidString) { return .doubt }
            switch savingsTransferTiming(pending, before) {
            case .before: return .included
            case .unsure: return .doubt
            case .after: return .after
            }
        }
        var notMine = Set<UUID>(), notSavings = Set<UUID>()
        var notes: [UUID: String] = [:]
        var categories: [UUID: SpendingCategory] = [:]
        func apply(_ result: SavingsOutcome, to booked: Movement) {
            let key = booked.id.uuidString
            switch result {
            case .add: answers[key] = .add
            case .included: answers[key] = .alreadyIncluded
            case .doubt: doubts.insert(key)
            case .after: break
            case .notMine: notMine.insert(booked.id)
            case .notSavings: notSavings.insert(booked.id)
            }
        }
        let leaving = state.movements.filter { ids.contains($0.id) && $0.bankStatus == .pending && isSavingsTransfer($0) }
        let leavingIDs = Set(leaving.map(\.id))
        var delivered = Set<UUID>()
        // 1. Pares ciertos.
        var inCertainPair = Set<UUID>()
        for pair in pairing.certain {
            inCertainPair.insert(pair.pending.id)
            guard leavingIDs.contains(pair.pending.id) else { continue }
            // Con respuesta propia solo es candidato si es la misma que la del pendiente: ya la tiene.
            if answers[pair.booked.id.uuidString] == nil { apply(outcome(pair.pending), to: pair.booked) }
            delivered.insert(pair.pending.id)
        }
        // 2. Grupos sin par cierto: pendientes y apuntados unidos por ser candidatos unos de otros.
        var visitedPending = Set<UUID>(), visitedBooked = Set<UUID>()
        for first in state.movements where pairing.bookedOf[first.id] != nil && !inCertainPair.contains(first.id)
            && !visitedPending.contains(first.id) {
            var groupPending: [Movement] = [], groupBooked: [Movement] = []
            var queue = [first]
            visitedPending.insert(first.id)
            while let pending = queue.popLast() {
                groupPending.append(pending)
                for booked in pairing.bookedOf[pending.id] ?? [] where !visitedBooked.contains(booked.id) {
                    visitedBooked.insert(booked.id)
                    groupBooked.append(booked)
                    for other in pairing.pendingOf[booked.id] ?? [] where !visitedPending.contains(other.id) {
                        visitedPending.insert(other.id)
                        queue.append(other)
                    }
                }
            }
            var support: [SavingsOutcome: Int] = [:]
            for pending in groupPending { support[outcome(pending), default: 0] += 1 }
            // Se deciden los que aún no tienen nada y de los que se va un pendiente posible. Uno que llega mientras TODOS sus
            // pendientes posibles siguen espera escondido (`savingsTransferCandidates`): ellos ya llevan la cuenta. Se decide
            // siempre el que se queda sin ningún pendiente posible. De los que aún tienen alguno que sigue, como mucho los
            // que falten hasta el número de pendientes del grupo que se van en esta consulta (el más antiguo primero; a
            // igual fecha, por id): cada decidido sustituye a uno que se va, y los demás siguen escondidos.
            let leavingHere = groupPending.filter { leavingIDs.contains($0.id) }.count
            let undecided = groupBooked.filter { booked in
                let key = booked.id.uuidString
                guard answers[key] == nil, !doubts.contains(key) else { return false }
                return (pairing.pendingOf[booked.id] ?? []).contains(where: { leavingIDs.contains($0.id) })
            }
            .sorted { ($0.date, $0.id.uuidString) < ($1.date, $1.id.uuidString) }
            func keepsAPending(_ booked: Movement) -> Bool {
                (pairing.pendingOf[booked.id] ?? []).contains { !leavingIDs.contains($0.id) }
            }
            let orphaned = undecided.filter { !keepsAPending($0) }
            let toDecide = orphaned
                + undecided.filter(keepsAPending).prefix(max(0, leavingHere - orphaned.count))
            for booked in toDecide {
                let candidates = pairing.pendingOf[booked.id] ?? []
                let results = Set(candidates.map(outcome))
                if results.count == 1, let result = results.first, result != .doubt, groupBooked.count <= (support[result] ?? 0) {
                    apply(result, to: booked)
                } else {
                    doubts.insert(booked.id.uuidString)
                }
                settled.insert(booked.id.uuidString)
                if let note = candidates.first?.note, candidates.allSatisfy({ $0.note == note }) { notes[booked.id] = note }
                if let category = candidates.first?.category, candidates.allSatisfy({ $0.category == category }) {
                    categories[booked.id] = category
                }
            }
            // Cada apuntado decidido sustituye a un pendiente que se va: primero a los de «súmalo», para que lo que quede
            // esperando sea lo que después se pregunta. También está servido el que ya tiene su respuesta en un apuntado.
            let carriers = groupPending.filter { pending in
                guard leavingIDs.contains(pending.id) else { return false }
                switch outcome(pending) {
                case .add, .included, .doubt: return true
                case .after, .notMine, .notSavings: return false
                }
            }
            let ordered = carriers.filter { outcome($0) == .add } + carriers.filter { outcome($0) != .add }
            for pending in ordered.prefix(toDecide.count) { delivered.insert(pending.id) }
            for pending in carriers {
                guard let answer = given[pending.id.uuidString] else { continue }
                if (pairing.bookedOf[pending.id] ?? []).contains(where: { given[$0.id.uuidString] == answer }) {
                    delivered.insert(pending.id)
                }
            }
        }
        // Las marcas, la nota y la categoría que pasan al apuntado.
        if !(notMine.isEmpty && notSavings.isEmpty && notes.isEmpty && categories.isEmpty) {
            for i in state.movements.indices {
                let id = state.movements[i].id
                if notMine.contains(id) { state.movements[i].flaggedNotMine = true }
                if notSavings.contains(id) { state.movements[i].ownTransfer = false }
                if let note = notes[id], state.movements[i].note == nil { state.movements[i].note = note }
                if let category = categories[id], state.movements[i].category == nil { state.movements[i].category = category }
            }
        }
        // 4. Lo que no encontró apuntado espera al suyo.
        for pending in leaving where !delivered.contains(pending.id) {
            switch outcome(pending) {
            case .add:
                waiting.append(SavingsWaitingTransfer(amountCents: pending.amountCents, date: pending.date, removedAt: now,
                                                      answer: .add))
            case .included:
                waiting.append(SavingsWaitingTransfer(amountCents: pending.amountCents, date: pending.date, removedAt: now,
                                                      answer: .alreadyIncluded))
            case .doubt:
                waiting.append(SavingsWaitingTransfer(amountCents: pending.amountCents, date: pending.date, removedAt: now,
                                                      answer: nil))
            case .after, .notMine, .notSavings:
                break
            }
        }
        for id in ids {
            answers[id.uuidString] = nil
            doubts.remove(id.uuidString)
            settled.remove(id.uuidString)
        }
        // Un apuntado decidido solo hace falta recordarlo mientras algún pendiente que sigue pudiera tomarlo por el suyo.
        if !settled.isEmpty {
            let staying = state.movements.filter { !ids.contains($0.id) }
            let raw = savingsPairing(in: staying, answers: [:], doubts: [], settled: [])
            settled = settled.filter { key in UUID(uuidString: key).map { raw.pendingOf[$0] != nil } ?? false }
        }
        account.transferAnswers = answers.isEmpty ? nil : answers
        account.unsureTransferIDs = doubts.isEmpty ? nil : doubts.sorted()
        account.settledTransferIDs = settled.isEmpty ? nil : settled.sorted()
        // Primero se quitan los caducados, así el tope de 20 nunca tira uno vigente por culpa de viejos.
        waiting.removeAll { now.timeIntervalSince($0.removedAt) > Self.savingsWaitingDays * 86_400 }
        let kept = waiting.suffix(Self.savingsWaitingLimit)
        account.waitingTransfers = kept.isEmpty ? nil : Array(kept)
        if account != state.savings { state.savings = account }
    }

    /// Tras cada consulta del banco: un apuntado que llega después de que su pendiente desapareciera (mismo importe con
    /// signo, texto de la remunerada, a 3 días de Madrid o menos, visto después de que desapareciera y sin respuesta ni
    /// duda propias) recibe lo que el pendiente decidía. Lo que lleva más de 10 días esperando se olvida.
    /// Ronda 3: aquí el emparejamiento es solo por importe, texto y días, así que nada se decide en silencio: «Sí, ya
    /// estaba» (dado o implícito) llega como DUDA y se vuelve a preguntar; «No, súmalo» y la duda pasan tal cual. Nunca se
    /// empareja un apuntado del que sigue en el libro algún pendiente posible (lo decide `carrySavingsAnswers`), ni uno
    /// visto en la misma consulta en que el pendiente desapareció. Se llama ANTES de borrar los pendientes desaparecidos
    /// de la consulta.
    mutating func settleWaitingSavingsTransfers(now: Date) {
        guard var account = state.savings, let waiting = account.waitingTransfers, !waiting.isEmpty else { return }
        var answers = account.transferAnswers ?? [:]
        var doubts = Set(account.unsureTransferIDs ?? [])
        var left: [SavingsWaitingTransfer] = []
        // Con un pendiente posible todavía en el libro (por la ventana, sin mirar marcas) no se toca aquí.
        let twinned = Set(savingsPairing(in: state.movements, answers: [:], doubts: [], settled: []).pendingOf.keys)
        for item in waiting.sorted(by: { $0.removedAt < $1.removedAt })
        where now.timeIntervalSince(item.removedAt) <= Self.savingsWaitingDays * 86_400 {
            let day = madridCalendar.startOfDay(for: item.date)
            let match = state.movements.filter { m in
                guard m.bank == .rev, m.source.isBankSourced, m.bankStatus == .booked, m.amountCents == item.amountCents,
                      isSavingsTransfer(m), !m.flaggedNotMine, m.ownTransfer != false, !twinned.contains(m.id),
                      let seen = m.importedAt, seen > item.removedAt,
                      answers[m.id.uuidString] == nil, !doubts.contains(m.id.uuidString) else { return false }
                let apart = madridCalendar.dateComponents([.day], from: day, to: madridCalendar.startOfDay(for: m.date)).day
                return apart.map { abs($0) <= 3 } ?? false
            }.min { abs($0.date.timeIntervalSince(item.date)) < abs($1.date.timeIntervalSince(item.date)) }
            guard let match else {
                left.append(item)
                continue
            }
            if item.answer == .add { answers[match.id.uuidString] = .add } else { doubts.insert(match.id.uuidString) }
        }
        account.transferAnswers = answers.isEmpty ? nil : answers
        account.unsureTransferIDs = doubts.isEmpty ? nil : doubts.sorted()
        account.waitingTransfers = left.isEmpty ? nil : left
        if account != state.savings { state.savings = account }
    }

    static let savingsWaitingLimit = 20
    static let savingsWaitingDays: TimeInterval = 10

    /// El movimiento se borró o es «no es mío»: su respuesta se va con él (y sin respuestas el campo no se escribe).
    mutating func forgetSavingsAnswer(for id: UUID) {
        guard var account = state.savings else { return }
        let key = id.uuidString
        if var answers = account.transferAnswers, answers.removeValue(forKey: key) != nil {
            account.transferAnswers = answers.isEmpty ? nil : answers
        }
        if let doubts = account.unsureTransferIDs, doubts.contains(key) {
            let rest = doubts.filter { $0 != key }
            account.unsureTransferIDs = rest.isEmpty ? nil : rest
        }
        if let settled = account.settledTransferIDs, settled.contains(key) {
            let rest = settled.filter { $0 != key }
            account.settledTransferIDs = rest.isEmpty ? nil : rest
        }
        if account != state.savings { state.savings = account }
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
        Self.total(banks: banksTotal(), savings: savingsBalance(now: now))
    }

    /// El mismo total con los saldos de los bancos y la remunerada ya calculados (la instantánea los tiene: así no se
    /// repite el emparejado de los traspasos de la remunerada).
    public static func total(banks: Int?, savings: SavingsBalance?) -> Int? {
        guard let savings = savings?.cents else { return banks }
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
