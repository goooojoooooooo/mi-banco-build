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

    public init(baselineCents: Int, baselineAt: Date, annualRateBasisPoints: Int? = nil, coveredThrough: Date? = nil,
                transferAnswers: [String: SavingsTransferAnswer]? = nil, unsureTransferIDs: [String]? = nil,
                waitingTransfers: [SavingsWaitingTransfer]? = nil) {
        self.baselineCents = baselineCents
        self.baselineAt = baselineAt
        self.annualRateBasisPoints = annualRateBasisPoints
        self.coveredThrough = coveredThrough
        self.transferAnswers = transferAnswers
        self.unsureTransferIDs = unsureTransferIDs
        self.waitingTransfers = waitingTransfers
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
    let inheritedDoubt = Set(account.unsureTransferIDs ?? [])
    return candidates.compactMap { m in
        guard !skip.contains(m.id) else { return nil }
        // La duda heredada de su pendiente manda: nunca pasa a «claramente posterior» por haber llegado más tarde.
        let doubted = inheritedDoubt.contains(m.id.uuidString)
        var timing = doubted ? .unsure : savingsTransferTiming(m, account)
        var answer = answers[m.id.uuidString]
        // Ronda 4: la marca PROPIA del apuntado manda (una duda, o una respuesta que no es la de este pendiente): el
        // pendiente con el que ahora se empareja puede no ser el suyo (uno cancelado que el banco sigue dando), así que solo
        // se esconde; ni su «ya estaba» ni su momento pasan al apuntado. Sin marca propia, el par se juzga junto.
        if let pending = pendingOf[m.id], !doubted, answer == nil || answer == answers[pending.id.uuidString] {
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

/// Lo que decidía un pendiente que el banco deja de dar: una respuesta (la del dueño, `explicit`, o el «ya estaba» de uno
/// de antes de la base) o la duda. Uno claramente posterior no decide nada.
enum SavingsVerdict {
    case answer(SavingsTransferAnswer, explicit: Bool)
    case doubt
}

/// Ronda 4. De qué apuntado es cada pendiente con la remunerada, para saber qué puede pasar de uno a otro.
/// Los candidatos son los de `Ledger.twinCandidates` (mismo importe con signo, apuntado visto a la vez o después, de 0 a 5
/// días después, mismo texto), solo entre traspasos con la remunerada, del más cercano al más lejano.
/// - Par SEGURO: al llegar su turno, ni el pendiente ni el apuntado tienen otro candidato libre IGUAL de cercano (mismos
///   días y segundos) ni vienen de un empate anterior. Es el par de siempre.
/// - EMPATE: dos candidatos igual de cercanos comparten pendiente o apuntado (filas de solo día a mediodía del mismo día).
///   Sus filas quedan sin par seguro, y con ellas las que solo podían emparejarse con una de ellas.
struct SavingsPairing {
    /// Pares seguros: id del pendiente → su apuntado.
    var sure: [UUID: Movement] = [:]
    /// Pendiente sin par seguro → los apuntados libres que podían ser el suyo, del más cercano al más lejano.
    var bookedOf: [UUID: [Movement]] = [:]
    /// Apuntado sin par seguro → los pendientes libres que podían ser el suyo.
    var pendingOf: [UUID: [Movement]] = [:]
    /// Todos los candidatos, seguros o no: id del pendiente → ids de sus apuntados posibles.
    var candidates: [UUID: Set<UUID>] = [:]
}

/// Ver `SavingsPairing`. `removing`: los que la consulta va a borrar; los apuntados de ahí no cuentan (los pendientes sí:
/// son los que se van). Un apuntado con marca propia (respuesta o duda) ya recibió lo suyo: solo sigue siendo candidato del
/// pendiente que lleva esa misma respuesta (el par al que respondió el dueño).
func savingsPairing(in movements: [Movement], answers: [String: SavingsTransferAnswer], doubts: Set<String>,
                    removing: Set<UUID> = []) -> SavingsPairing {
    let rows = movements.filter {
        isSavingsTransfer($0) && !$0.flaggedNotMine && $0.ownTransfer != false
            && ($0.bankStatus == .pending || !removing.contains($0.id))
    }
    let neutral = ManualBalance(cents: 0, setAt: .distantFuture, origin: .bank)
    let found = Ledger.twinCandidates(rows, bank: .rev, base: neutral)
    let pairs = found.pairs.filter { pair in
        let key = found.booked[pair.b].id.uuidString
        if let own = answers[key] { return answers[found.pending[pair.p].id.uuidString] == own }
        return !doubts.contains(key)
    }
    var out = SavingsPairing()
    for pair in pairs { out.candidates[found.pending[pair.p].id, default: []].insert(found.booked[pair.b].id) }
    var usedPending = Set<Int>(), usedBooked = Set<Int>()
    var tiedPending = Set<Int>(), tiedBooked = Set<Int>()
    var start = 0
    while start < pairs.count {
        // Los candidatos igual de cercanos se miran juntos.
        var end = start
        while end < pairs.count, pairs[end].days == pairs[start].days, pairs[end].seconds == pairs[start].seconds { end += 1 }
        let group = pairs[start..<end].filter { !usedPending.contains($0.p) && !usedBooked.contains($0.b) }
        for pair in group where group.contains(where: { ($0.p == pair.p) != ($0.b == pair.b) }) {
            tiedPending.insert(pair.p)
            tiedBooked.insert(pair.b)
        }
        // Lo que solo podía emparejarse con una fila de un empate tampoco es seguro.
        var changed = true
        while changed {
            changed = false
            for pair in group where tiedPending.contains(pair.p) != tiedBooked.contains(pair.b) {
                tiedPending.insert(pair.p)
                tiedBooked.insert(pair.b)
                changed = true
            }
        }
        for pair in group where !tiedPending.contains(pair.p) && !tiedBooked.contains(pair.b) {
            usedPending.insert(pair.p)
            usedBooked.insert(pair.b)
            out.sure[found.pending[pair.p].id] = found.booked[pair.b]
        }
        start = end
    }
    for pair in pairs where !usedPending.contains(pair.p) && !usedBooked.contains(pair.b) {
        out.bookedOf[found.pending[pair.p].id, default: []].append(found.booked[pair.b])
        out.pendingOf[found.booked[pair.b].id, default: []].append(found.pending[pair.p])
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
        // El par pendiente↔apuntado SEGURO es UN traspaso: la respuesta va con los dos, así sigue al que quede. En un empate
        // (ronda 4) solo la lleva la fila a la que respondió el dueño: un desempate nunca reparte respuestas.
        let pairing = savingsPairing(in: state.movements, answers: answers, doubts: Set(account.unsureTransferIDs ?? []))
        answers[id.uuidString] = answer
        for (pendingID, booked) in pairing.sure where pendingID == id || booked.id == id {
            answers[pendingID.uuidString] = answer
            answers[booked.id.uuidString] = answer
        }
        account.transferAnswers = answers
        let doubts = (account.unsureTransferIDs ?? []).filter { present.contains($0) && answers[$0] == nil }
        account.unsureTransferIDs = doubts.isEmpty ? nil : doubts
        state.savings = account
    }

    /// Ronda 4. La conciliación iba a cambiar EN EL SITIO el pendiente `pending` (que el banco ya no da) por el apuntado
    /// `booked`, que llega con otra clave (el movimiento seguiría siendo el mismo, con su respuesta). ¿Hay duda de que sea
    /// el suyo? La hay si otro pendiente con la remunerada, venga o no en esta consulta, también podía ser el de ese apuntado
    /// y el par no es seguro (`savingsPairing`). Sin remunerada puesta, o si no son traspasos con ella, nunca.
    func savingsFlipIsAmbiguous(pending: Movement, booked: Movement) -> Bool {
        guard let account = state.savings, isSavingsTransfer(pending), isSavingsTransfer(booked) else { return false }
        let pairing = savingsPairing(in: state.movements + [booked], answers: account.transferAnswers ?? [:],
                                     doubts: Set(account.unsureTransferIDs ?? []))
        if pairing.sure[pending.id]?.id == booked.id { return false }
        return pairing.candidates.contains { $0.key != pending.id && $0.value.contains(booked.id) }
    }

    /// La sincronización va a borrar estos movimientos (pendientes que el banco ya no da). Lo que decidía cada uno (su
    /// respuesta; «ya estaba» si era de antes de la base; la duda si era dudoso; nada si era claramente posterior) sigue al
    /// traspaso, según `savingsPairing` (ronda 4):
    /// 1. Par SEGURO (sin empate): como siempre. La respuesta o el «ya estaba» pasan al apuntado, y la duda también
    ///    (`unsureTransferIDs`). No se pregunta dos veces ni cuenta tras «Sí, ya estaba».
    /// 2. EMPATE (el apuntado podía ser de más de un pendiente, o el pendiente tener más de un apuntado): nada se decide
    ///    en silencio. Ningún «ya estaba» pasa. Un «No, súmalo» EXPLÍCITO pasa solo si su pendiente tiene un único apuntado
    ///    posible y es el único «súmalo» entre los pendientes que podían ser de ese apuntado. Todo lo demás que un pendiente
    ///    decidía deja por confirmar UN apuntado de los suyos que aún no tuviera marca (se pregunta).
    /// 3. Un pendiente que SIGUE y dejaría fuera a un apuntado («Sí, ya estaba», o de antes de la base) con el que quedará
    ///    emparejado al borrar estos, cuando uno de los que se van también podía ser el suyo: ese apuntado queda por
    ///    confirmar (el que sigue puede ser uno cancelado que el banco aún da).
    /// 4. Lo que no encontró apuntado espera en `waitingTransfers` (ver `settleWaitingSavingsTransfers`).
    /// Las respuestas de los borrados se van.
    mutating func carrySavingsAnswers(removing ids: Set<UUID>, now: Date) {
        guard var account = state.savings, !ids.isEmpty else { return }
        let given = account.transferAnswers ?? [:]
        var answers = given
        var doubts = Set(account.unsureTransferIDs ?? [])
        var waiting = account.waitingTransfers ?? []
        let pairing = savingsPairing(in: state.movements, answers: given, doubts: doubts, removing: ids)
        let leaving = state.movements.filter {
            ids.contains($0.id) && $0.bankStatus == .pending && isSavingsTransfer($0) && !$0.flaggedNotMine
                && $0.ownTransfer != false
        }
        // Lo que decidía cada pendiente que se va. Uno posterior no tiene nada que pasar (su apuntado también lo será).
        var verdicts: [UUID: SavingsVerdict] = [:]
        for m in leaving {
            if let answer = given[m.id.uuidString] {
                verdicts[m.id] = .answer(answer, explicit: true)
            } else if doubts.contains(m.id.uuidString) {
                verdicts[m.id] = .doubt
            } else {
                switch savingsTransferTiming(m, account) {
                case .before: verdicts[m.id] = .answer(.alreadyIncluded, explicit: false)
                case .unsure: verdicts[m.id] = .doubt
                case .after: break
                }
            }
        }
        /// Los pendientes con «No, súmalo» explícito que podían ser de este apuntado.
        func explicitAdds(_ booked: Movement) -> [Movement] {
            (pairing.pendingOf[booked.id] ?? []).filter { given[$0.id.uuidString] == .add }
        }
        var delivered = Set<UUID>()
        // 1. Pares seguros, y el «No, súmalo» explícito cuyo apuntado es claro.
        for m in leaving {
            guard let verdict = verdicts[m.id] else { continue }
            if let booked = pairing.sure[m.id] {
                let key = booked.id.uuidString
                // Con respuesta propia solo es candidato si es la misma que la del pendiente: ya la tiene.
                if answers[key] == nil {
                    switch verdict {
                    case let .answer(answer, _): answers[key] = answer
                    case .doubt: doubts.insert(key)
                    }
                }
                delivered.insert(m.id)
            } else if case .answer(.add, explicit: true) = verdict, let own = pairing.bookedOf[m.id], own.count == 1,
                      explicitAdds(own[0]).count == 1 {
                answers[own[0].id.uuidString] = .add
                delivered.insert(m.id)
            }
        }
        // 2. Empate: lo que decidía el pendiente no pasa; uno de sus apuntados posibles, aún sin marca, queda por confirmar.
        for m in leaving where verdicts[m.id] != nil && !delivered.contains(m.id) {
            let target = (pairing.bookedOf[m.id] ?? []).first { booked in
                let key = booked.id.uuidString
                guard answers[key] == nil, !doubts.contains(key) else { return false }
                // Reservado para el único «No, súmalo» explícito de un pendiente que sigue y cuyo apuntado es claro.
                let adds = explicitAdds(booked)
                return !(adds.count == 1 && adds[0].id != m.id && pairing.bookedOf[adds[0].id]?.count == 1)
            }
            if let target {
                doubts.insert(target.id.uuidString)
                delivered.insert(m.id)
            }
        }
        // 3. Un pendiente que sigue y excluiría a un apuntado que también podía ser de uno de los que se van.
        let neutral = ManualBalance(cents: 0, setAt: .distantFuture, origin: .bank)
        let staying = state.movements.filter { !ids.contains($0.id) }
        for pair in Ledger.twinPairs(staying, bank: .rev, base: neutral) {
            let key = pair.booked.id.uuidString
            guard isSavingsTransfer(pair.pending), isSavingsTransfer(pair.booked), answers[key] == nil, !doubts.contains(key),
                  pairing.sure[pair.pending.id]?.id != pair.booked.id,
                  leaving.contains(where: { pairing.candidates[$0.id]?.contains(pair.booked.id) == true }) else { continue }
            let pendingKey = pair.pending.id.uuidString
            let excludes: Bool
            if let answer = given[pendingKey] {
                excludes = answer == .alreadyIncluded
            } else {
                excludes = !doubts.contains(pendingKey) && savingsTransferTiming(pair.pending, account) == .before
            }
            if excludes { doubts.insert(key) }
        }
        // 4. Lo que no encontró apuntado espera al suyo.
        for m in leaving where !delivered.contains(m.id) {
            guard let verdict = verdicts[m.id] else { continue }
            let answer: SavingsTransferAnswer?
            switch verdict {
            case let .answer(carried, _): answer = carried
            case .doubt: answer = nil
            }
            waiting.append(SavingsWaitingTransfer(amountCents: m.amountCents, date: m.date, removedAt: now, answer: answer))
        }
        for id in ids {
            answers[id.uuidString] = nil
            doubts.remove(id.uuidString)
        }
        account.transferAnswers = answers.isEmpty ? nil : answers
        account.unsureTransferIDs = doubts.isEmpty ? nil : doubts.sorted()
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
    /// empareja un apuntado cuyo pendiente gemelo sigue en el libro (lo decide ese par, que es seguro), ni uno visto en la
    /// misma consulta en que el pendiente desapareció (allí `twinPairs` ya emparejó lo que era seguro). Se llama ANTES de
    /// borrar los pendientes desaparecidos de la consulta.
    mutating func settleWaitingSavingsTransfers(now: Date) {
        guard var account = state.savings, let waiting = account.waitingTransfers, !waiting.isEmpty else { return }
        var answers = account.transferAnswers ?? [:]
        var doubts = Set(account.unsureTransferIDs ?? [])
        var left: [SavingsWaitingTransfer] = []
        let neutral = ManualBalance(cents: 0, setAt: .distantFuture, origin: .bank)
        let twinned = Set(Ledger.twinPairs(state.movements, bank: .rev, base: neutral).map(\.booked.id))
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
