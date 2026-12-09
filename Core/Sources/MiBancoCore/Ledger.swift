import Foundation

public struct Movement: Codable, Equatable, Identifiable, Sendable {
    public enum Source: String, Codable, Sendable { case notification, wallet, bank, statement }

    public var id: UUID
    public var bank: BankID
    /// Negativo = pago.
    public var amountCents: Int
    public var merchant: String?
    public var kind: MovementKind
    public var source: Source
    public var date: Date
    /// true cuando ya absorbió el mismo pago visto por la otra fuente (Cartera + aviso).
    public var pairedAcrossSources: Bool
    /// Huella estable del texto de origen (ver `ingestFingerprint`); nunca el texto en sí.
    public var fingerprint: String?
    /// Huella del registro de la otra fuente que se emparejó con este, para reconocer su reentrega.
    public var pairedFingerprint: String?
    /// true = pago en una tienda (señal positiva del aviso o Apple Pay con comercio). Solo entonces se puede
    /// buscar su logo en internet; nunca para personas ("de Carlos", "a Laura").
    public var isShop: Bool
    /// Nota libre del usuario sobre este movimiento (nil = sin nota).
    public var note: String?
    /// true = el usuario dice que este movimiento no es suyo: se excluye de sumas, detecciones y avisos.
    public var flaggedNotMine: Bool
    /// La categoría que el dueño puso a este movimiento (nil = la decide la app).
    public var category: SpendingCategory?
    /// nil = lo decide la app (ver `ownTransferPairs`); true = el dueño dice que es un traspaso entre sus cuentas; false = dice que no.
    public var ownTransfer: Bool?

    // MARK: Datos del banco (Plan 2)
    /// Clave del registro de la API del banco una vez enlazado.
    public var bankRef: String?
    /// Clave de la fila del extracto CSV una vez enlazada.
    public var statementRef: String?
    public var bankStatus: BankStatus?
    /// Solo en los movimientos CREADOS desde un registro del banco o de un extracto.
    public var importedAt: Date?
    /// true = la fecha es un día sin hora (se guarda al mediodía de Madrid).
    public var dayOnly: Bool
    /// Nombre que da el banco cuando se enlazó a un capturado. NUNCA sustituye a `merchant` (de él salen las
    /// categorías, los silenciados y las suscripciones); solo se muestra si el capturado no trae nombre útil.
    public var bankMerchant: String?
    /// true = no es gasto aunque mueva el saldo (compras y ventas de valores de Trade Republic): las sumas de gasto
    /// deben saltárselo.
    public var excludedFromSpending: Bool
    /// Cuándo enlazó el canal del banco a este capturado con su registro (nil = no se sabe o no se enlazó por ahí). El
    /// criterio de saldo lo compara con la consulta de la lectura; `importedAt` no sirve: también decide `isHistorical`.
    public var linkedAt: Date?
    /// Con qué estado llegó la fila del banco la primera vez (nil = no se guardó: se toma el estado actual). Solo una fila
    /// que llegó ya apuntada puede ser el gemelo de un pendiente (R50): la que llegó pendiente y se apuntó con su propia
    /// clave es el mismo pago que ese pendiente, no otro.
    public var firstSeenStatus: BankStatus?
    /// Día en que el banco APUNTÓ el registro enlazado (`booking_date`, a mediodía de Madrid), si lo dio. `date` es el día
    /// del pago, que puede ser anterior: un cierre contabilizado de D mira este día (R54). nil = no se sabe.
    public var bookedDay: Date?
    /// true = alguna fuente sabe que es un pago A UNA PERSONA (aviso de Bizum o de envío, código de comercio de
    /// transferencia del banco, «Transfer»/«To X» del extracto de Revolut). nil = sin señal (los libros de antes no lo
    /// traen). Al enlazar fuentes, un true no se pierde. Ver `isPersonPayment`.
    public var personPayment: Bool?
    /// Código de categoría de comercio ISO 18245 (4 dígitos) que da el banco o el extracto (p. ej. «5812» restaurante,
    /// «5945» juguetería/videojuegos). nil = no llegó (los libros de antes no lo traen y no se escribe si es nil).
    public var merchantCategoryCode: String?
    /// true = el aviso que lo creó decía «pendiente»: si luego llega el aviso del cargo, es el mismo pago (ver `ingest`).
    public var noticePending: Bool?
    /// Huella y hora del aviso del cargo que se fundió con este pendiente (la hora del movimiento NO se mueve: una lectura
    /// de saldo intermedia no debe deshacerse). Solo para reconocer su reentrega y emparejar un pago de Cartera tardío.
    public var settledFingerprint: String?
    public var settledAt: Date?
    /// Solo en un pago de Cartera que absorbió un aviso «pendiente»: la clave del comercio de ESE aviso (Cartera puede llamarlo
    /// distinto o no traer ninguno), para reconocer el aviso del cargo.
    public var pendingMerchantKey: String?

    /// Nombre para mostrar: el capturado, salvo que esté vacío o sea genérico.
    public var displayMerchant: String? { richerMerchant(captured: merchant, bank: bankMerchant) }

    /// Movimiento que ya existía de antes de importarse: no debe avisar ni contar como novedad.
    public var isHistorical: Bool { importedAt.map { date < $0.addingTimeInterval(-48 * 3600) } ?? false }

    public init(id: UUID = UUID(), bank: BankID, amountCents: Int, merchant: String?, kind: MovementKind, source: Source, date: Date,
                pairedAcrossSources: Bool = false, fingerprint: String? = nil, pairedFingerprint: String? = nil,
                isShop: Bool = false, note: String? = nil, flaggedNotMine: Bool = false,
                category: SpendingCategory? = nil, ownTransfer: Bool? = nil,
                bankRef: String? = nil, statementRef: String? = nil, bankStatus: BankStatus? = nil,
                importedAt: Date? = nil, dayOnly: Bool = false, bankMerchant: String? = nil,
                excludedFromSpending: Bool = false, linkedAt: Date? = nil, firstSeenStatus: BankStatus? = nil,
                bookedDay: Date? = nil, personPayment: Bool? = nil, merchantCategoryCode: String? = nil,
                noticePending: Bool? = nil, settledFingerprint: String? = nil, settledAt: Date? = nil,
                pendingMerchantKey: String? = nil) {
        self.id = id
        self.bank = bank
        self.amountCents = amountCents
        self.merchant = merchant
        self.kind = kind
        self.source = source
        self.date = date
        self.pairedAcrossSources = pairedAcrossSources
        self.fingerprint = fingerprint
        self.pairedFingerprint = pairedFingerprint
        self.isShop = isShop
        self.note = note
        self.flaggedNotMine = flaggedNotMine
        self.category = category
        self.ownTransfer = ownTransfer
        self.bankRef = bankRef
        self.statementRef = statementRef
        self.bankStatus = bankStatus
        self.importedAt = importedAt
        self.dayOnly = dayOnly
        self.bankMerchant = bankMerchant
        self.excludedFromSpending = excludedFromSpending
        self.linkedAt = linkedAt
        self.firstSeenStatus = firstSeenStatus
        self.bookedDay = bookedDay
        self.personPayment = personPayment
        self.merchantCategoryCode = merchantCategoryCode
        self.noticePending = noticePending
        self.settledFingerprint = settledFingerprint
        self.settledAt = settledAt
        self.pendingMerchantKey = pendingMerchantKey
    }

    private enum CodingKeys: String, CodingKey {
        case id, bank, amountCents, merchant, kind, source, date, pairedAcrossSources, fingerprint, pairedFingerprint, isShop
        case note, flaggedNotMine, category, ownTransfer
        case bankRef, statementRef, bankStatus, importedAt, dayOnly, bankMerchant, excludedFromSpending, linkedAt
        case firstSeenStatus, bookedDay, personPayment, merchantCategoryCode, noticePending
        case settledFingerprint, settledAt, pendingMerchantKey
    }

    /// Los libros guardados antes de estos campos no los traen: se leen con sus valores por defecto.
    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(UUID.self, forKey: .id)
        bank = try c.decode(BankID.self, forKey: .bank)
        amountCents = try c.decode(Int.self, forKey: .amountCents)
        merchant = try c.decodeIfPresent(String.self, forKey: .merchant)
        kind = try c.decode(MovementKind.self, forKey: .kind)
        source = try c.decode(Source.self, forKey: .source)
        date = try c.decode(Date.self, forKey: .date)
        pairedAcrossSources = try c.decodeIfPresent(Bool.self, forKey: .pairedAcrossSources) ?? false
        fingerprint = try c.decodeIfPresent(String.self, forKey: .fingerprint)
        pairedFingerprint = try c.decodeIfPresent(String.self, forKey: .pairedFingerprint)
        isShop = try c.decodeIfPresent(Bool.self, forKey: .isShop) ?? false
        note = try c.decodeIfPresent(String.self, forKey: .note)
        flaggedNotMine = try c.decodeIfPresent(Bool.self, forKey: .flaggedNotMine) ?? false
        category = try c.decodeIfPresent(SpendingCategory.self, forKey: .category)
        ownTransfer = try c.decodeIfPresent(Bool.self, forKey: .ownTransfer)
        bankRef = try c.decodeIfPresent(String.self, forKey: .bankRef)
        statementRef = try c.decodeIfPresent(String.self, forKey: .statementRef)
        bankStatus = try c.decodeIfPresent(BankStatus.self, forKey: .bankStatus)
        importedAt = try c.decodeIfPresent(Date.self, forKey: .importedAt)
        dayOnly = try c.decodeIfPresent(Bool.self, forKey: .dayOnly) ?? false
        bankMerchant = try c.decodeIfPresent(String.self, forKey: .bankMerchant)
        excludedFromSpending = try c.decodeIfPresent(Bool.self, forKey: .excludedFromSpending) ?? false
        linkedAt = try c.decodeIfPresent(Date.self, forKey: .linkedAt)
        firstSeenStatus = try c.decodeIfPresent(BankStatus.self, forKey: .firstSeenStatus)
        bookedDay = try c.decodeIfPresent(Date.self, forKey: .bookedDay)
        personPayment = try c.decodeIfPresent(Bool.self, forKey: .personPayment)
        merchantCategoryCode = try c.decodeIfPresent(String.self, forKey: .merchantCategoryCode)
        noticePending = try c.decodeIfPresent(Bool.self, forKey: .noticePending)
        settledFingerprint = try c.decodeIfPresent(String.self, forKey: .settledFingerprint)
        settledAt = try c.decodeIfPresent(Date.self, forKey: .settledAt)
        pendingMerchantKey = try c.decodeIfPresent(String.self, forKey: .pendingMerchantKey)
    }
}

/// Estado de un registro del banco: pendiente (retenido) o apuntado.
public enum BankStatus: String, Codable, Sendable { case booked, pending }

/// De dónde salió una lectura de saldo.
public enum BalanceOrigin: String, Codable, Sendable { case manual, notice, bank, statement }

public struct ManualBalance: Codable, Equatable, Sendable {
    public var cents: Int
    public var setAt: Date
    /// De dónde salió la lectura (a mano, aviso, API del banco o extracto).
    public var origin: BalanceOrigin
    /// Cuándo se consultó al banco para obtener esta lectura (puede ser posterior a `setAt`, la hora de referencia del
    /// saldo). nil = no se sabe: se usa `setAt`.
    public var fetchedAt: Date?
    /// true = la lectura es solo de lo contabilizado: los movimientos pendientes del banco siguen sumando encima y el
    /// resultado es siempre estimado.
    public var countsPending: Bool
    /// true = la lectura mezcla cuentas con saldo disponible y cuentas solo contabilizadas: se suma tal cual (sin sumar
    /// pendientes, que duplicarían las cuentas disponibles) pero nunca es exacta.
    public var forcedEstimate: Bool
    /// Inicio (en Madrid) del día D cuando la lectura es el cierre de un día ya pasado (R49): lo de D y antes ya está
    /// dentro; todo lo de un día posterior a D suma encima una vez. nil = lectura normal.
    public var closingDay: Date?
    /// true = el saldo lo comunicó el banco (aviso, API o extracto); false = puesto a mano.
    public var fromBank: Bool { origin != .manual }

    public init(cents: Int, setAt: Date, fromBank: Bool) {
        self.init(cents: cents, setAt: setAt, origin: fromBank ? .notice : .manual)
    }

    public init(cents: Int, setAt: Date, origin: BalanceOrigin, fetchedAt: Date? = nil, countsPending: Bool = false,
                forcedEstimate: Bool = false, closingDay: Date? = nil) {
        self.cents = cents
        self.setAt = setAt
        self.origin = origin
        self.fetchedAt = fetchedAt
        self.countsPending = countsPending
        self.forcedEstimate = forcedEstimate
        self.closingDay = closingDay
    }

    private enum CodingKeys: String, CodingKey { case cents, setAt, origin, fromBank, fetchedAt, countsPending, forcedEstimate
        case closingDay
    }

    /// Los libros anteriores solo traen `fromBank`: true era un aviso.
    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        cents = try c.decode(Int.self, forKey: .cents)
        setAt = try c.decode(Date.self, forKey: .setAt)
        if let origin = try c.decodeIfPresent(BalanceOrigin.self, forKey: .origin) {
            self.origin = origin
        } else {
            origin = (try c.decodeIfPresent(Bool.self, forKey: .fromBank) ?? false) ? .notice : .manual
        }
        fetchedAt = try c.decodeIfPresent(Date.self, forKey: .fetchedAt)
        countsPending = try c.decodeIfPresent(Bool.self, forKey: .countsPending) ?? false
        forcedEstimate = try c.decodeIfPresent(Bool.self, forKey: .forcedEstimate) ?? false
        closingDay = try c.decodeIfPresent(Date.self, forKey: .closingDay)
    }

    public func encode(to encoder: any Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(cents, forKey: .cents)
        try c.encode(setAt, forKey: .setAt)
        try c.encode(origin, forKey: .origin)
        try c.encode(fromBank, forKey: .fromBank)
        try c.encodeIfPresent(fetchedAt, forKey: .fetchedAt)
        if countsPending { try c.encode(true, forKey: .countsPending) }
        if forcedEstimate { try c.encode(true, forKey: .forcedEstimate) }
        try c.encodeIfPresent(closingDay, forKey: .closingDay)
    }
}

public struct UnreadNotice: Codable, Equatable, Identifiable, Sendable {
    public var id: UUID
    /// nil = no se pudo deducir de qué banco es (aviso rápido sin nombre de app): se enseña igualmente al dueño.
    public var bank: BankID?
    public var text: String
    public var date: Date

    public init(id: UUID = UUID(), bank: BankID?, text: String, date: Date) {
        self.id = id
        self.bank = bank
        self.text = text
        self.date = date
    }

    private enum CodingKeys: String, CodingKey { case id, bank, text, date }

    /// C-5: un texto guardado antes de tapar los códigos se tapa al leerlo (los mismos campos de siempre).
    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(UUID.self, forKey: .id)
        bank = try c.decodeIfPresent(BankID.self, forKey: .bank)
        text = maskingVerificationCodes(try c.decode(String.self, forKey: .text))
        date = try c.decode(Date.self, forKey: .date)
    }
}

public struct LedgerState: Codable, Equatable, Sendable {
    public var balances: [BankID: ManualBalance]
    public var movements: [Movement]
    public var unread: [UnreadNotice]
    public var alertSettings: AlertSettings
    /// Comercios silenciados, con la clave de `normalizeMerchant`.
    public var mutedMerchants: Set<String>
    /// Categoría recordada por comercio (clave de `normalizeMerchant`).
    public var categoryOverrides: [String: SpendingCategory]
    public var budgets: Budgets
    /// Suscripciones que el dueño ocultó, con id `"<banco>|<clave del comercio>"`.
    public var dismissedSubscriptions: Set<String>
    // MARK: Datos del banco (Plan 2)
    /// Estado (sin secretos) de la conexión de cada banco.
    public var links: [BankID: BankLinkInfo]
    /// Periodos que cubren los extractos importados, por banco (R38): de la primera fila al último día completo antes de
    /// importarlo. Un día solo está cubierto dentro de uno de ellos; entre dos extractos no hay cobertura.
    public var statementCoverage: [BankID: [DateInterval]]
    /// Primer y último aviso visto por cada guía de Atajos (clave: `GuideTrack.rawValue`).
    public var guideSightings: [String: GuideSighting]
    /// La cuenta remunerada de Revolut que puso el dueño (Plan 12); nil = no hay y no se escribe: los libros de antes se
    /// leen y se vuelven a guardar igual.
    public var savings: SavingsAccount?
    /// Lo último que llegó por «Pasar aviso a Onyx», por banco (`quickNoticeLogKey`): solo la hora y qué se hizo, sin
    /// cifras ni texto. nil = nunca ha llegado nada y no se escribe (los libros de antes se leen igual).
    public var quickNoticeLog: [String: QuickNoticeSighting]?

    public init(balances: [BankID: ManualBalance] = [:], movements: [Movement] = [], unread: [UnreadNotice] = [],
                alertSettings: AlertSettings = AlertSettings(), mutedMerchants: Set<String> = [],
                categoryOverrides: [String: SpendingCategory] = [:], budgets: Budgets = Budgets(),
                dismissedSubscriptions: Set<String> = [],
                links: [BankID: BankLinkInfo] = [:], statementCoverage: [BankID: [DateInterval]] = [:],
                guideSightings: [String: GuideSighting] = [:], savings: SavingsAccount? = nil,
                quickNoticeLog: [String: QuickNoticeSighting]? = nil) {
        self.balances = balances
        self.movements = movements
        self.unread = unread
        self.alertSettings = alertSettings
        self.mutedMerchants = mutedMerchants
        self.categoryOverrides = categoryOverrides
        self.budgets = budgets
        self.dismissedSubscriptions = dismissedSubscriptions
        self.links = links
        self.statementCoverage = statementCoverage
        self.guideSightings = guideSightings
        self.savings = savings
        self.quickNoticeLog = quickNoticeLog
    }

    private enum CodingKeys: String, CodingKey { case balances, movements, unread, alertSettings, mutedMerchants, categoryOverrides, budgets, dismissedSubscriptions
        case links, statementCoverage, guideSightings, savings, quickNoticeLog
    }

    /// Los libros guardados antes de los avisos no traen ajustes ni silenciados: valores por defecto.
    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        balances = try c.decode([BankID: ManualBalance].self, forKey: .balances)
        movements = try c.decode([Movement].self, forKey: .movements)
        unread = try c.decode([UnreadNotice].self, forKey: .unread)
        alertSettings = try c.decodeIfPresent(AlertSettings.self, forKey: .alertSettings) ?? AlertSettings()
        mutedMerchants = try c.decodeIfPresent(Set<String>.self, forKey: .mutedMerchants) ?? []
        categoryOverrides = try c.decodeIfPresent([String: SpendingCategory].self, forKey: .categoryOverrides) ?? [:]
        budgets = try c.decodeIfPresent(Budgets.self, forKey: .budgets) ?? Budgets()
        dismissedSubscriptions = try c.decodeIfPresent(Set<String>.self, forKey: .dismissedSubscriptions) ?? []
        links = try c.decodeIfPresent([BankID: BankLinkInfo].self, forKey: .links) ?? [:]
        statementCoverage = try c.decodeIfPresent([BankID: [DateInterval]].self, forKey: .statementCoverage) ?? [:]
        // Tolerante: un registro ausente o estropeado no impide abrir el libro.
        guideSightings = (try? c.decodeIfPresent([String: GuideSighting].self, forKey: .guideSightings)) ?? [:]
        savings = try c.decodeIfPresent(SavingsAccount.self, forKey: .savings)
        // Tolerante, como el registro de las guías: estropeado o ausente = nada que enseñar.
        quickNoticeLog = (try? c.decodeIfPresent([String: QuickNoticeSighting].self, forKey: .quickNoticeLog)) ?? nil
    }
}

public enum IngestInput: Sendable {
    case notification(bank: BankID, title: String?, subtitle: String?, body: String?)
    /// Aviso rápido cuyo banco no se pudo deducir: se guarda como aviso sin leer, sin tocar ningún saldo ni guía.
    case unattributedNotice(text: String)
    case wallet(bank: BankID, amount: String, merchant: String?)
}

public enum IngestOutcome: Equatable, Sendable {
    case stored(Movement)
    /// Un registro del banco que ya estaba en el libro se completó con este aviso o pago de Cartera.
    case merged(Movement)
    case duplicate
    case ignored
    case unread
    /// Un aviso de dinero de `bank` sin importe: se guardó sin leer (saldo sin tocar). Es el punto de enganche para pedir
    /// a ese banco sus datos al día (`IngestRunner.movementWithoutAmount(bank:)`).
    case unreadWithoutAmount(bank: BankID)
}

/// Calendario de los días en la lógica de `ingest` (que no recibe calendario): gregoriano, Madrid.
let madridCalendar: Calendar = {
    var c = Calendar(identifier: .gregorian)
    c.timeZone = TimeZone(identifier: "Europe/Madrid") ?? .gmt
    return c
}()

extension Movement {
    /// Cerca en el tiempo de `t`: por su hora o, en `settledWithin` segundos, por la del aviso del cargo que se fundió con él.
    /// Con `sameMerchantAs`, esa segunda vía solo vale si el comercio coincide (una clave vacía no coincide con nada);
    /// con nil no se pide comercio.
    func isNear(_ t: Date, within window: TimeInterval, settledWithin: TimeInterval, sameMerchantAs key: String?) -> Bool {
        if abs(date.timeIntervalSince(t)) <= window { return true }
        guard let settledAt, abs(settledAt.timeIntervalSince(t)) <= settledWithin else { return false }
        guard let key else { return true }
        return !key.isEmpty && hasMerchantKey(key)
    }

    /// El comercio del movimiento (o el del aviso pendiente que absorbió) tiene esta clave normalizada.
    func hasMerchantKey(_ key: String) -> Bool {
        normalizeMerchant(merchant ?? "") == key || pendingMerchantKey == key
    }
}

extension Movement.Source {
    /// Vino de la API del banco o de un extracto, no de un aviso ni de Cartera.
    var isBankSourced: Bool { self == .bank || self == .statement }
}

public struct Ledger: Sendable {
    public internal(set) var state: LedgerState

    /// Cartera y aviso del mismo banco con el mismo importe firmado dentro de esta ventana = el mismo pago.
    static let duplicateWindow: TimeInterval = 180
    /// El mismo texto de la misma fuente dentro de esta ventana = una reentrega, no otro pago.
    static let redeliveryWindow: TimeInterval = 60
    /// Cuánto puede tardar el aviso del cargo tras el aviso «pendiente» del mismo pago.
    static let pendingSettleWindow: TimeInterval = 30 * 60
    /// Lo que se guarda, como mucho, del texto de un aviso sin leer.
    static let unreadTextLimit = 500

    public init(state: LedgerState = LedgerState()) {
        self.state = state
    }

    public mutating func setBalance(_ bank: BankID, cents: Int, now: Date) {
        state.balances[bank] = ManualBalance(cents: cents, setAt: now, origin: .manual)
    }

    /// Adopta una lectura de saldo si no hay otra, si la actual es a mano (el banco siempre manda) o si no es más antigua.
    /// `fetchedAt`: cuándo se consultó al banco (la API); los avisos y extractos no lo pasan.
    @discardableResult
    public mutating func adoptBalance(_ bank: BankID, cents: Int, at: Date, origin: BalanceOrigin,
                                      fetchedAt: Date? = nil, countsPending: Bool = false,
                                      forcedEstimate: Bool = false, closingDay: Date? = nil) -> Bool {
        guard Self.isAdoptable(cents: cents, at: at, origin: origin, over: state.balances[bank]) else { return false }
        state.balances[bank] = ManualBalance(cents: cents, setAt: at, origin: origin, fetchedAt: fetchedAt,
                                          countsPending: countsPending, forcedEstimate: forcedEstimate,
                                          closingDay: closingDay)
        return true
    }

    /// El ÚNICO criterio de si una lectura sustituye a la actual: la a mano siempre cede; una del banco/aviso/extracto no
    /// sustituye a otra más nueva ni a la misma lectura del banco repetida (mismo instante e importe).
    public static func isAdoptable(cents: Int, at: Date, origin: BalanceOrigin, over current: ManualBalance?) -> Bool {
        guard let current, current.origin != .manual else { return true }
        if at < current.setAt { return false }
        if at == current.setAt, origin == .bank, current.origin == .bank, cents == current.cents { return false }
        return true
    }

    /// El pendiente del banco más antiguo (la consulta debe llegar hasta él para volver a verlo). Uno de hace más de
    /// `SyncPolicy.pendingReachDays` días está atascado: no ensancha la ventana (R52) y no se tiene en cuenta aquí.
    public func oldestPendingBankRow(_ bank: BankID, now: Date, calendar: Calendar) -> Date? {
        state.movements.filter {
            $0.bank == bank && $0.bankStatus == .pending && $0.bankRef != nil
                && !Self.isStuckPending($0.date, now: now, calendar: calendar)
        }.map(\.date).min()
    }

    /// Un pendiente con fecha de hace más de `SyncPolicy.pendingReachDays` días de Madrid (R52).
    public static func isStuckPending(_ date: Date, now: Date, calendar: Calendar) -> Bool {
        let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: date), to: calendar.startOfDay(for: now)).day ?? 0
        return days > SyncPolicy.pendingReachDays
    }

    public mutating func setLink(_ bank: BankID, _ info: BankLinkInfo?) {
        state.links[bank] = info
    }

    public mutating func removeUnread(id: UUID) {
        state.unread.removeAll { $0.id == id }
    }

    public mutating func deleteMovement(id: UUID) {
        state.movements.removeAll { $0.id == id }
        forgetSavingsAnswer(for: id)
    }

    public mutating func setNote(_ note: String?, for id: UUID) {
        guard let i = state.movements.firstIndex(where: { $0.id == id }) else { return }
        let trimmed = note?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        state.movements[i].note = trimmed.isEmpty ? nil : trimmed
    }

    public mutating func setFlaggedNotMine(_ flagged: Bool, for id: UUID) {
        guard let i = state.movements.firstIndex(where: { $0.id == id }) else { return }
        state.movements[i].flaggedNotMine = flagged
        if flagged { forgetSavingsAnswer(for: id) }
    }

    /// Pone (o quita, con nil) la categoría de un movimiento. Con `applyToMerchant` se recuerda para todo el
    /// comercio y se limpian las categorías sueltas de sus movimientos.
    public mutating func setCategory(_ category: SpendingCategory?, for id: UUID, applyToMerchant: Bool) {
        guard let i = state.movements.firstIndex(where: { $0.id == id }) else { return }
        let key = normalizeMerchant(state.movements[i].merchant ?? "")
        if applyToMerchant, !key.isEmpty {
            state.categoryOverrides[key] = category
            for j in state.movements.indices where normalizeMerchant(state.movements[j].merchant ?? "") == key {
                state.movements[j].category = nil
            }
        } else {
            state.movements[i].category = category
        }
    }

    /// true si la categoría de este pago la eligió el dueño (en el pago o para todo su comercio), no la app.
    public func hasChosenCategory(_ id: UUID) -> Bool {
        guard let m = state.movements.first(where: { $0.id == id }) else { return false }
        if m.category != nil { return true }
        let key = normalizeMerchant(m.merchant ?? "")
        return !key.isEmpty && state.categoryOverrides[key] != nil
    }

    /// true si este pago tiene categoría elegida en él mismo (no solo la de su comercio).
    public func hasOwnCategory(_ id: UUID) -> Bool {
        state.movements.first(where: { $0.id == id })?.category != nil
    }

    /// «Volver a la categoría automática». Si el pago tiene elección propia, quita solo esa (el pago pasa a seguir la
    /// del comercio, si la hay, o la automática; la del comercio NO se toca). Solo si no tiene elección propia y hay una
    /// para todo su comercio, quita esa.
    public mutating func resetCategoryToAutomatic(for id: UUID) {
        guard let i = state.movements.firstIndex(where: { $0.id == id }) else { return }
        if state.movements[i].category != nil {
            state.movements[i].category = nil
            return
        }
        let key = normalizeMerchant(state.movements[i].merchant ?? "")
        if !key.isEmpty { state.categoryOverrides[key] = nil }
    }

    public mutating func setOwnTransfer(_ value: Bool?, for id: UUID) {
        guard let i = state.movements.firstIndex(where: { $0.id == id }) else { return }
        state.movements[i].ownTransfer = value
    }

    /// Presupuesto mensual total; un importe de 0 o menos lo quita.
    public mutating func setMonthlyBudget(_ cents: Int?) {
        state.budgets.monthlyCents = cents.flatMap { $0 > 0 ? $0 : nil }
    }

    /// Presupuesto mensual de una categoría; un importe de 0 o menos lo quita.
    public mutating func setBudget(_ cents: Int?, for category: SpendingCategory) {
        if let cents, cents > 0 { state.budgets.byCategory[category] = cents } else { state.budgets.byCategory[category] = nil }
    }

    /// Sustituye todo el libro por el de una copia. Los campos que dependen de este dispositivo (p. ej. las conexiones
    /// con bancos, ligadas al Llavero) NO se restauran: para excluir uno, añade una línea `restored.x = state.x` aquí.
    public mutating func restore(_ backup: LedgerState) {
        var restored = backup
        // La conexión con cada banco es de este aparato (su sesión vive en el Llavero): nunca sale de una copia. Se queda,
        // pero con el cursor de sincronización REBOBINADO (sin última consulta con éxito y sin historial cargado): la
        // siguiente sincronización vuelve a pedir todo el historial. Si no, lo ocurrido entre la fecha de la copia y el
        // cursor no se pediría nunca, y los capturados de la última semana de la copia se darían por «sin confirmar».
        // Se conservan el consentimiento, el problema, la espera y el registro de consultas (el límite diario sigue).
        restored.links = state.links.mapValues { link in
            var rewound = link
            rewound.lastSuccessAt = nil
            rewound.historyLoaded = false
            return rewound
        }
        // En `guideSightings` se conserva, por cada guía, la fecha más reciente de último aviso (y la más antigua de primero).
        for (key, local) in state.guideSightings {
            if let fromBackup = restored.guideSightings[key] {
                restored.guideSightings[key] = GuideSighting(
                    first: min(local.first, fromBackup.first),
                    last: max(local.last, fromBackup.last)
                )
            } else {
                restored.guideSightings[key] = local
            }
        }
        // El registro de «Pasar aviso a Onyx» es de este iPhone (dice si SU automatización funciona): no sale de una copia.
        restored.quickNoticeLog = state.quickNoticeLog
        state = restored
    }

    public mutating func setSubscriptionDismissed(_ dismissed: Bool, id: String) {
        if dismissed { state.dismissedSubscriptions.insert(id) } else { state.dismissedSubscriptions.remove(id) }
    }

    public mutating func setMuted(_ muted: Bool, merchant: String) {
        let key = normalizeMerchant(merchant)
        guard !key.isEmpty else { return }
        if muted { state.mutedMerchants.insert(key) } else { state.mutedMerchants.remove(key) }
    }

    public func isMuted(merchant: String?) -> Bool {
        guard let merchant else { return false }
        let key = normalizeMerchant(merchant)
        return !key.isEmpty && state.mutedMerchants.contains(key)
    }

    public mutating func updateAlertSettings(_ body: (inout AlertSettings) -> Void) {
        body(&state.alertSettings)
    }

    public mutating func ingest(_ rawInput: IngestInput, now: Date) -> IngestOutcome {
        let input = sanitizeIngestInput(rawInput)
        state.recordGuideSighting(for: input, now: now)
        let bank: BankID
        let parsed: ParsedMovement
        let source: Movement.Source
        switch input {
        case let .unattributedNotice(text):
            // Sin banco no hay saldo ni movimiento que tocar: solo se guarda para que el dueño lo vea.
            return storeUnread(bank: nil, text: text, now: now)
        case let .notification(b, title, subtitle, body):
            bank = b
            source = .notification
            switch parseNotification(bank: b, title: title, subtitle: subtitle, body: body) {
            case .ignore:
                return .ignored
            case .noAmount:
                // Un movimiento sin importe nunca se tira: queda sin leer de ese banco, sin tocar el saldo.
                let text = [title, subtitle, body].compactMap { $0 }.joined(separator: "\n")
                let stored = storeUnread(bank: b, text: text, now: now)
                return stored == .unread ? .unreadWithoutAmount(bank: b) : stored
            case .unreadable:
                return storeUnread(bank: b, text: [title, subtitle, body].compactMap { $0 }.joined(separator: "\n"), now: now)
            case .movement(let m):
                parsed = ParsedMovement(
                    kind: m.kind,
                    amountCents: m.amountCents,
                    merchant: sanitizeMerchant(m.merchant),
                    reportedBalanceCents: m.reportedBalanceCents,
                    merchantIsShop: m.merchantIsShop,
                    personPayment: m.personPayment,
                    isPending: m.isPending
                )
            }
        case let .wallet(b, amount, merchant):
            bank = b
            source = .wallet
            guard let cents = parseAmountToCents(Substring(amount)) else {
                return storeUnread(bank: b, text: amount, now: now)
            }
            guard cents > 0 else { return .ignored }
            let cleanMerchant = sanitizeMerchant(merchant)
            // Apple Pay con comercio: siempre una compra en una tienda.
            parsed = ParsedMovement(kind: .payment, amountCents: cents, merchant: cleanMerchant, merchantIsShop: cleanMerchant != nil)
        }

        let signed = parsed.kind == .payment ? -parsed.amountCents : parsed.amountCents
        let fingerprint = ingestFingerprint(input)
        // También en un duplicado: el saldo que escribe el banco es más fiable que la estimación.
        if let reported = parsed.reportedBalanceCents {
            adoptBalance(bank, cents: reported, at: now, origin: .notice)
        }

        // 1. Reentrega: la misma fuente con el mismo texto normalizado en 60 s.
        let redelivered = state.movements.contains {
            $0.source == source && $0.fingerprint == fingerprint
                && abs($0.date.timeIntervalSince(now)) <= Self.redeliveryWindow
        } || state.movements.contains {
            // La reentrega del aviso del cargo que se fundió con un pendiente.
            $0.settledFingerprint == fingerprint
                && ($0.settledAt.map { abs($0.timeIntervalSince(now)) <= Self.redeliveryWindow } ?? false)
        }
        if redelivered { return .duplicate }

        // 1b. «Pendiente» y luego «cargado» (o al revés) por aviso: mismo banco, importe y comercio en pocos minutos es UN
        // pago. Solo si uno de los dos dice «pendiente»: dos compras iguales ya cargadas son dos compras.
        if source == .notification, let key = parsed.merchant.map(normalizeMerchant), !key.isEmpty {
            let twin = state.movements.firstIndex {
                // Un aviso, o un pago de Cartera que ya absorbió el aviso «pendiente» (en ese orden llegan los tres).
                let eligible = $0.source == .notification
                    || ($0.source == .wallet && $0.pairedAcrossSources && $0.noticePending == true)
                return $0.bank == bank && eligible && $0.amountCents == signed
                    && $0.fingerprint != fingerprint && $0.settledFingerprint != fingerprint
                    && ($0.noticePending == true) != parsed.isPending
                    && $0.hasMerchantKey(key)
                    && abs($0.date.timeIntervalSince(now)) <= Self.pendingSettleWindow
            }
            if let twin {
                if state.movements[twin].noticePending == true {
                    // El cargo se funde con el pendiente SIN mover su hora (una lectura de saldo intermedia no se deshace):
                    // su huella y su hora van aparte, para reconocer su reentrega y a un pago de Cartera tardío.
                    state.movements[twin].noticePending = nil
                    state.movements[twin].settledFingerprint = fingerprint
                    state.movements[twin].settledAt = now
                }
                return .duplicate
            }
        }

        // 2. El mismo pago visto por la otra fuente: cada movimiento se empareja una sola vez.
        let partner = state.movements.firstIndex {
            $0.bank == bank && $0.source != source && !$0.source.isBankSourced && !$0.pairedAcrossSources && $0.amountCents == signed
                && $0.isNear(now, within: Self.duplicateWindow, settledWithin: Self.duplicateWindow,
                             sameMerchantAs: parsed.merchant.map(normalizeMerchant) ?? "")
        }
        if let partner {
            state.movements[partner].pairedAcrossSources = true
            state.movements[partner].pairedFingerprint = fingerprint
            // Un aviso «pendiente» absorbido por Cartera: el cargo que llegue después es este mismo pago.
            if source == .notification && parsed.isPending {
                state.movements[partner].noticePending = true
                // Cartera puede llamar al comercio distinto o no traer ninguno: se guarda el nombre del aviso pendiente.
                let key = parsed.merchant.map(normalizeMerchant) ?? ""
                if !key.isEmpty { state.movements[partner].pendingMerchantKey = key }
            }
            return .duplicate
        }

        // 3. Reentrega de un registro ya emparejado (llegó hasta 180 s después del original; su reentrega, 60 s más).
        let redeliveredPartner = state.movements.contains {
            $0.source != source && !$0.source.isBankSourced && $0.pairedFingerprint == fingerprint
                && $0.isNear(now, within: Self.duplicateWindow + Self.redeliveryWindow, settledWithin: Self.redeliveryWindow,
                             sameMerchantAs: nil)
        }
        if redeliveredPartner { return .duplicate }

        // 4. Un registro del banco (o de un extracto) del mismo pago que aún no se había visto por aviso: se completa
        // en lugar de duplicarlo. Gana el más cercano en el tiempo.
        // Solo filas del MISMO día de Madrid; las del día anterior solo si el aviso llega antes de las 03:00
        // (las fechas del banco suelen venir en UTC o ser el día de autorización).
        let nowDay = madridCalendar.startOfDay(for: now)
        let justAfterMidnight = madridCalendar.component(.hour, from: now) < 3
        let bankMatch = state.movements.indices.filter { i in
            let m = state.movements[i]
            guard m.source.isBankSourced, m.fingerprint == nil, m.bank == bank, m.amountCents == signed else { return false }
            let days = madridCalendar.dateComponents([.day], from: madridCalendar.startOfDay(for: m.date), to: nowDay).day ?? Int.max
            return days == 0 || (days == 1 && justAfterMidnight)
        }.min { abs(state.movements[$0].date.timeIntervalSince(now)) < abs(state.movements[$1].date.timeIntervalSince(now)) }
        if let i = bankMatch {
            state.movements[i].source = source
            state.movements[i].date = now
            state.movements[i].dayOnly = false
            state.movements[i].fingerprint = fingerprint
            // El nombre del banco pasa a su campo propio; `merchant` queda con el del aviso si es útil.
            let bankName = state.movements[i].merchant
            setMerchantKeepingCategory(richerMerchant(captured: parsed.merchant, bank: bankName), at: i)
            state.movements[i].bankMerchant = bankName
            state.movements[i].isShop = state.movements[i].isShop || parsed.merchantIsShop
            if parsed.personPayment { state.movements[i].personPayment = true }
            return .merged(state.movements[i])
        }

        // date == now y balance solo suma date > setAt: no se cuenta dos veces.
        let movement = Movement(bank: bank, amountCents: signed, merchant: parsed.merchant, kind: parsed.kind, source: source,
                                date: now, fingerprint: fingerprint, isShop: parsed.merchantIsShop,
                                personPayment: parsed.personPayment ? true : nil,
                                noticePending: parsed.isPending ? true : nil)
        state.movements.append(movement)
        return .stored(movement)
    }

    /// Cambia el comercio de un movimiento (un renombrado al conciliar, un aviso tardío fusionado). Si la clave del
    /// comercio antiguo tenía una categoría «para todo el comercio» y la nueva no tiene ninguna, la categoría pasa al propio
    /// movimiento para no perderla con el cambio de clave.
    mutating func setMerchantKeepingCategory(_ merchant: String?, at i: Int) {
        let clean = sanitizeMerchant(merchant)
        let oldKey = normalizeMerchant(state.movements[i].merchant ?? "")
        let newKey = normalizeMerchant(clean ?? "")
        if oldKey != newKey, !oldKey.isEmpty, state.movements[i].category == nil,
           let inherited = state.categoryOverrides[oldKey], state.categoryOverrides[newKey] == nil {
            state.movements[i].category = inherited
        }
        state.movements[i].merchant = clean
    }

    /// Un aviso sin leer idéntico dentro de la ventana de reentrega no se guarda dos veces. C-5: un código de un solo uso
    /// nunca se guarda (ni pasa a las copias): sus cifras se tapan antes.
    private mutating func storeUnread(bank: BankID?, text raw: String, now: Date) -> IngestOutcome {
        let text = maskingVerificationCodes(sanitizeNoticeField(raw, maxLength: Self.unreadTextLimit) ?? "")
        let repeated = state.unread.contains {
            $0.bank == bank && $0.text == text && abs($0.date.timeIntervalSince(now)) <= Self.redeliveryWindow
        }
        if repeated { return .duplicate }
        state.unread.append(UnreadNotice(bank: bank, text: text, date: now))
        return .unread
    }

    public func balance(_ bank: BankID) -> (cents: Int, estimated: Bool)? {
        guard let base = state.balances[bank] else { return nil }
        let adding = Self.rowsAddingToReading(state.movements, bank: bank, base: base)
        let later = state.movements.filter { adding.contains($0.id) }
        let exact = base.origin != .manual && later.isEmpty && !base.countsPending && !base.forcedEstimate
        return (base.cents + later.reduce(0) { $0 + $1.amountCents }, !exact)
    }

    /// Los movimientos de `bank` que suman sobre la lectura: el ÚNICO criterio de «Te quedan» (`balance`) y «Te quedaban»
    /// (`balancesAfter`). Calcula las parejas de gemelos una vez y aplica `addsToReading` a cada fila.
    public static func rowsAddingToReading(_ movements: [Movement], bank: BankID, base: ManualBalance) -> Set<UUID> {
        let excluded = twinExclusions(movements, bank: bank, base: base)
        return Set(movements.filter { $0.bank == bank && addsToReading($0, base: base, twinned: excluded) }.map(\.id))
    }

    /// Capturado (o fusionado) enlazado a un registro del banco o a una fila de extracto. Las filas del propio banco o
    /// extracto llevan su clave por definición: no son "enlazadas".
    private static func isLinked(_ m: Movement) -> Bool {
        !m.source.isBankSourced && (m.bankRef != nil || m.statementRef != nil)
    }

    /// ¿Suma esta fila sobre la lectura? Se responde con lo que la lectura YA incluye y si el dinero de la fila ya había
    /// salido de ella (R53, matriz en `BalanceMatrixTests`):
    /// 1. Fuente: una fila del banco nunca suma sobre un saldo puesto a mano; las de extracto solo sobre uno a mano; un
    ///    capturado enlazado a una fila de extracto, nunca sobre un saldo de extracto (`isBalanceEligible`).
    /// 2. Las filas que excluye una pareja de gemelos (`twinned`, de `twinExclusions`) no suman: el pendiente, porque ese
    ///    pago ya cuenta por el apuntado; y, en un cierre disponible de D, el apuntado de un pendiente de D o antes,
    ///    porque lo retenido ya estaba dentro del cierre (R55).
    /// 3. Lectura de solo contabilizado: lo pendiente del banco (fila del banco o capturado enlazado a un pendiente) no
    ///    está dentro, sea cual sea su fecha; suma si es de los últimos 30 días antes de la lectura (una retención
    ///    olvidada no resta para siempre).
    /// 4. Cierre de un día D (`closingDay`): lo de D y antes está dentro; lo de un día de Madrid posterior a D suma una
    ///    vez, sea fila del banco, enlazado (en esta consulta o antes) o capturado suelto. En un cierre CONTABILIZADO lo
    ///    apuntado se mira por el día en que se apuntó (`bookedDay`, R54); en uno disponible o mixto, por el del pago.
    /// 5. Lectura normal: una fila del banco ya está dentro (la consulta la trajo con el saldo).
    /// 6. Lectura normal: un capturado o una fila de extracto suma si su hora es posterior a la lectura, salvo que su
    ///    registro ya se conociera en la CONSULTA de la lectura (`linkedAt ?? importedAt` hasta `fetchedAt ?? setAt`):
    ///    un aviso tardío fusionado en una fila que el banco ya había dado está dentro de ese saldo (R27, R31, R40).
    public static func addsToReading(_ m: Movement, base: ManualBalance, twinned: Set<UUID> = []) -> Bool {
        if m.source == .bank {
            guard base.origin != .manual else { return false }
        } else {
            guard isBalanceEligible(m, origin: base.origin) else { return false }
        }
        if twinned.contains(m.id) { return false }
        let pendingAtBank = m.bankRef != nil && m.bankStatus == .pending
        if pendingAtBank, base.countsPending { return m.date >= base.setAt.addingTimeInterval(-pendingLookback) }
        if let closingDay = base.closingDay { return isAfterClosingDay(closingDate(m, base: base), closingDay) }
        if m.source == .bank { return false }
        guard m.date > base.setAt else { return false }
        if isLinked(m), let known = m.linkedAt ?? m.importedAt, known <= (base.fetchedAt ?? base.setAt) { return false }
        return true
    }

    static let pendingLookback: TimeInterval = 30 * 86_400

    /// El día de Madrid de `date` es posterior al día D del cierre.
    private static func isAfterClosingDay(_ date: Date, _ closingDay: Date) -> Bool {
        madridCalendar.startOfDay(for: date) > madridCalendar.startOfDay(for: closingDay)
    }

    /// El día que se compara con D en un cierre: en uno contabilizado, lo apuntado (fila del banco o capturado enlazado a
    /// un registro apuntado) cuenta el día en que se apuntó, si se sabe (R54); todo lo demás, su fecha.
    private static func closingDate(_ m: Movement, base: ManualBalance) -> Date {
        guard base.countsPending, m.bankRef != nil, m.bankStatus == .booked else { return m.date }
        return m.bookedDay ?? m.date
    }

    /// Las filas que una pareja de gemelos deja sin sumar: cada pendiente emparejado y, en un cierre disponible (o mixto,
    /// que tampoco suma pendientes) del día D, el apuntado cuyo pendiente es de D o antes (lo retenido ya estaba dentro
    /// del cierre y apuntarlo no cambia lo disponible, R55 b).
    static func twinExclusions(_ movements: [Movement], bank: BankID, base: ManualBalance) -> Set<UUID> {
        var out = Set<UUID>()
        for pair in twinPairs(movements, bank: bank, base: base) {
            out.insert(pair.pending.id)
            if let closingDay = base.closingDay, !base.countsPending, !isAfterClosingDay(pair.pending.date, closingDay) {
                out.insert(pair.booked.id)
            }
        }
        return out
    }

    /// Los pendientes emparejados con su apuntado (ver `twinPairs`).
    static func twinnedPending(_ movements: [Movement], bank: BankID, base: ManualBalance) -> Set<UUID> {
        Set(twinPairs(movements, bank: bank, base: base).map(\.pending.id))
    }

    /// Pendientes del banco que ya tienen su pago apuntado: el apuntado ya cuenta (dentro de la lectura o sumando encima),
    /// así que el pendiente no debe sumar otra vez. Gemelo = fila propia del banco, mismo banco e importe con signo, que
    /// (0) llegó YA apuntada (`firstSeenStatus`, R50: la que llegó pendiente y se apuntó con su clave es ese mismo pago),
    /// (1) se vio por primera vez a la vez o después que el pendiente (de un capturado enlazado cuenta `linkedAt ?? importedAt`,
    /// R51) y está contada: vista no después de la consulta de la lectura (está dentro) o, en un cierre, posterior a D (suma
    /// encima, R55 a); una apuntada de D o antes vista DESPUÉS de la consulta no está en ningún sitio, no es gemelo,
    /// (2) tiene fecha de 0 a 5 días DESPUÉS del pendiente (nunca antes), (3) tiene el mismo comercio (texto del
    /// banco si lo hay, sin mayúsculas ni tildes) si los dos lo traen y (4) no es ya el gemelo de otro pendiente: uno a
    /// uno, el más cercano primero.
    static func twinPairs(_ movements: [Movement], bank: BankID, base: ManualBalance) -> [(pending: Movement, booked: Movement)] {
        let (pending, booked, pairs) = twinCandidates(movements, bank: bank, base: base)
        var usedPending = Set<Int>(), usedBooked = Set<Int>()
        var out: [(pending: Movement, booked: Movement)] = []
        for pair in pairs where !usedPending.contains(pair.p) && !usedBooked.contains(pair.b) {
            usedPending.insert(pair.p)
            usedBooked.insert(pair.b)
            out.append((pending[pair.p], booked[pair.b]))
        }
        return out
    }

    /// Un candidato a par de `twinPairs`: índices en `pending` y `booked`, días entre sus fechas y segundos entre ellas.
    struct TwinCandidate {
        let p: Int
        let b: Int
        let days: Int
        let seconds: TimeInterval
    }

    /// Todos los candidatos a par pendiente↔apuntado según los criterios (0) a (3) de `twinPairs`, del más cercano al más
    /// lejano (días y, a igualdad, segundos; el orden entre iguales es el de `movements`). `twinPairs` los toma uno a uno.
    /// La remunerada (`savingsPairing`) mira todos los candidatos de la ventana, no solo el más cercano.
    static func twinCandidates(_ movements: [Movement], bank: BankID, base: ManualBalance)
        -> (pending: [Movement], booked: [Movement], pairs: [TwinCandidate]) {
        let pending = movements.filter { $0.bank == bank && $0.bankStatus == .pending && $0.bankRef != nil }
        guard !pending.isEmpty else { return ([], [], []) }
        let known = base.fetchedAt ?? base.setAt
        let booked = movements.filter {
            guard $0.bank == bank, $0.source == .bank, $0.bankStatus == .booked,
                  ($0.firstSeenStatus ?? .booked) == .booked, let imported = $0.importedAt else { return false }
            if imported <= known { return true }
            guard let closingDay = base.closingDay else { return false }
            return isAfterClosingDay(closingDate($0, base: base), closingDay)
        }
        func name(_ m: Movement) -> String { normalizeMerchant(m.bankMerchant ?? m.merchant ?? "") }
        func firstSeen(_ m: Movement) -> Date? { m.source.isBankSourced ? m.importedAt : (m.linkedAt ?? m.importedAt) }
        var pairs: [TwinCandidate] = []
        for (i, p) in pending.enumerated() {
            let pDay = madridCalendar.startOfDay(for: p.date)
            for (j, b) in booked.enumerated() where b.amountCents == p.amountCents {
                guard let bImported = b.importedAt, bImported >= (firstSeen(p) ?? .distantPast) else { continue }
                let days = madridCalendar.dateComponents([.day], from: pDay, to: madridCalendar.startOfDay(for: b.date)).day ?? -1
                guard days >= 0, days <= 5 else { continue }
                let pn = name(p), bn = name(b)
                if !pn.isEmpty, !bn.isEmpty, pn != bn { continue }
                pairs.append(TwinCandidate(p: i, b: j, days: days, seconds: abs(b.date.timeIntervalSince(p.date))))
            }
        }
        pairs.sort { ($0.days, $0.seconds) < ($1.days, $1.seconds) }
        return (pending, booked, pairs)
    }

    /// Saldo justo después de cada movimiento de `bank` ("Te quedaban"). `movements` va de más nuevo a más antiguo.
    /// Parte de `current` (lo que da `balance`) y resta lo que se suma después de cada fila, con el mismo criterio
    /// (`rowsAddingToReading`); una fila que la lectura ya incluía y cae justo en su hora también tiene saldo. Lo anterior
    /// a la hora de la lectura se desconoce (se para), sea cual sea la clase de lectura: `current` ya incluye los
    /// pendientes viejos, y a las filas con cifra les resta exactamente lo que `balance` sumó después de ellas. Con un
    /// cierre del día D la hora es el final de D: tienen cifra las filas posteriores a D.
    public static func balancesAfter(bank: BankID, current: Int, reading: ManualBalance, movements: [Movement]) -> [UUID: Int] {
        var out: [UUID: Int] = [:]
        var later = 0
        let adding = rowsAddingToReading(movements, bank: bank, base: reading)
        for m in movements where m.bank == bank {
            // Lo anterior a la lectura no tiene cifra (aunque un pendiente viejo cuente en el saldo actual).
            if m.date < reading.setAt { break }
            let adds = adding.contains(m.id)
            guard adds || (m.date == reading.setAt && isBalanceEligible(m, origin: reading.origin)) else { continue }
            out[m.id] = current - later
            later += m.amountCents
        }
        return out
    }

    /// La parte del criterio que no mira la fecha. Un enlazado con hora precisa es elegible: solo cuenta si es
    /// posterior a la lectura (lo exige `addsToReading`). Una fila de solo día nunca tiene hora real, y sobre un
    /// saldo de extracto (con hora de solo día) un capturado enlazado a una fila del extracto ya está en ese saldo.
    public static func isBalanceEligible(_ m: Movement, origin: BalanceOrigin) -> Bool {
        guard m.source != .bank, m.source != .statement || origin == .manual else { return false }
        guard isLinked(m) else { return true }
        if m.dayOnly { return false }
        if m.statementRef != nil && origin == .statement { return false }
        return true
    }

    /// Solo los saldos de los tres bancos. El total que se ENSEÑA (Inicio, Live Activity, asistente, resumen) es
    /// `total(now:)`, que suma también la cuenta remunerada: no uses este para eso.
    public func banksTotal() -> Int? {
        let known = BankID.allCases.compactMap { balance($0)?.cents }
        return known.isEmpty ? nil : known.reduce(0, +)
    }
}

/// Decide en el arranque si abrir la bienvenida y si marcar `onboardingDone` (U56).
/// Solo arranca si la lectura fue bien, el libro está vacío y `onboardingDone` es falso.
public func onboardingDecision(load: Result<LedgerState, Error>, onboardingDone: Bool) -> (startSession: Bool, markDone: Bool) {
    guard !onboardingDone else { return (false, false) }
    switch load {
    case .failure:
        return (false, false)
    case .success(let state):
        let isEmpty = state.balances.isEmpty && state.movements.isEmpty && state.links.isEmpty
        return isEmpty ? (true, false) : (false, true)
    }
}

/// Huella estable (FNV-1a de 64 bits, en hexadecimal) del texto de entrada normalizado:
/// sin mayúsculas ni tildes, con espacios y saltos de línea colapsados.
/// No es criptográfica: solo reconoce el mismo aviso repetido sin guardar su texto.
func ingestFingerprint(_ input: IngestInput) -> String {
    let key: String
    switch input {
    case let .notification(bank, title, subtitle, body):
        key = "\(bank.rawValue)|n|" + normalizedForFingerprint([title, subtitle, body].compactMap { $0 }.joined(separator: " "))
    case let .wallet(bank, amount, merchant):
        key = "\(bank.rawValue)|w|" + normalizedForFingerprint(amount) + "|" + normalizedForFingerprint(merchant ?? "")
    case let .unattributedNotice(text):
        key = "?|u|" + normalizedForFingerprint(text)
    }
    var hash: UInt64 = 0xcbf2_9ce4_8422_2325
    for byte in key.utf8 {
        hash ^= UInt64(byte)
        hash = hash &* 0x0000_0100_0000_01b3
    }
    let hex = String(hash, radix: 16)
    return String(repeating: "0", count: 16 - hex.count) + hex
}

private func normalizedForFingerprint(_ s: String) -> String {
    s.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
        .split(whereSeparator: { $0.isWhitespace })
        .joined(separator: " ")
}
