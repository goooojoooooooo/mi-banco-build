import Foundation
import MiBancoCore

/// Un movimiento o un aviso sin leer, tal como los lista Inicio.
enum LedgerItem: Identifiable, Equatable, Sendable {
    case movement(Movement), unread(UnreadNotice)

    var id: UUID {
        switch self {
        case .movement(let m): return m.id
        case .unread(let n): return n.id
        }
    }
    /// nil = aviso sin leer del que no se supo el banco (solo sale en la vista de todos los bancos).
    var bank: BankID? {
        switch self {
        case .movement(let m): return m.bank
        case .unread(let n): return n.bank
        }
    }
    var date: Date {
        switch self {
        case .movement(let m): return m.date
        case .unread(let n): return n.date
        }
    }
}

/// Una fila de la lista con sus textos ya redactados (el cuerpo de la vista no formatea nada).
struct ListRow: Identifiable, Equatable, Sendable {
    let item: LedgerItem
    /// Posición en su lista (0 = la más reciente): ordena la entrada escalonada.
    let order: Int
    let title: String
    let subtitle: String
    /// Capturado (aviso o Cartera) sin confirmar por el banco tras el margen de cobertura (Plan 2, tarea 11).
    var unconfirmed = false
    var id: UUID { item.id }
}

/// "Hoy", "Ayer", "Martes, 17 nov" y sus filas.
struct DaySection: Identifiable, Equatable, Sendable {
    /// Inicio del día.
    let id: Date
    let title: String
    var rows: [ListRow]
}

/// Una pieza de la lista plana que pinta Inicio: cabecera de día o fila. Una vista por elemento,
/// para que la pila perezosa saque la identidad de los ids sin evaluar cada fila.
struct ListEntry: Identifiable, Equatable, Sendable {
    enum Kind: Equatable, Sendable {
        case header(title: String, isFirst: Bool)
        /// `isLast`: última fila de su día (sin separador debajo).
        case row(ListRow, isLast: Bool)
    }
    /// Lleva el prefijo de su lista ("all-", "rev-"…): al cambiar de tarjeta, las filas son vistas nuevas y entran escalonadas.
    let id: String
    let kind: Kind
    /// Orden de su fila (la cabecera, el de la primera fila de su día): ordena la entrada escalonada.
    let order: Int

    static func flatten(_ sections: [DaySection], prefix: String) -> [ListEntry] {
        var out: [ListEntry] = []
        for (i, section) in sections.enumerated() {
            out.append(ListEntry(id: "\(prefix)-d\(Int(section.id.timeIntervalSince1970))",
                                 kind: .header(title: section.title, isFirst: i == 0),
                                 order: section.rows.first?.order ?? 0))
            for (j, row) in section.rows.enumerated() {
                out.append(ListEntry(id: "\(prefix)-\(row.id.uuidString)", kind: .row(row, isLast: j == section.rows.count - 1),
                                     order: row.order))
            }
        }
        return out
    }
}

/// Lo que se sabe del saldo de un banco.
struct BalanceInfo: Equatable, Sendable {
    let cents: Int
    /// false = lo dijo el banco en su último aviso y no ha habido movimientos después.
    let estimated: Bool
    /// Cuándo se fijó la base (aviso del banco, conexión, extracto o corrección a mano).
    let setAt: Date
    let fromBank: Bool
    let origin: BalanceOrigin

    init(cents: Int, estimated: Bool, setAt: Date, fromBank: Bool, origin: BalanceOrigin = .manual) {
        self.cents = cents
        self.estimated = estimated
        self.setAt = setAt
        self.fromBank = fromBank
        self.origin = origin
    }
}

/// Un comercio silenciado: su clave normalizada (lo que guarda Core) y cómo se llama.
struct MutedMerchant: Identifiable, Equatable, Sendable {
    let key: String
    let name: String
    /// Lo que se le pasa a Core para dejar de silenciarlo: el nombre con que llegó (se normaliza a `key`).
    let raw: String
    var id: String { key }
}

/// "Este mes 412,30 €, 85,70 € menos que en octubre". Sin datos del mes anterior, solo la primera parte.
struct PaceLine: Equatable, Sendable {
    let thisMonthCents: Int
    /// Este mes menos el anterior a estas alturas (negativo = gastas menos). nil sin mes anterior.
    let differenceCents: Int?
    let previousMonthName: String
}

/// Valores derivados de `state`, calculados una sola vez por cambio de estado (o de día):
/// las vistas solo leen; nada se ordena, filtra ni formatea en un `body`.
struct LedgerSnapshot: Equatable, Sendable {
    static let maxRows = 60

    var balances: [BankID: BalanceInfo] = [:]
    /// La cuenta remunerada de Revolut (base + traspasos + intereses estimados); nil si el dueño no la ha puesto.
    var savings: SavingsBalance?
    /// Remunerada 2: traspasos con la remunerada por confirmar (no están en `savings` ni en `total` hasta que el dueño responde).
    var savingsToConfirm: [Movement] = []
    /// Los saldos de los bancos más la cuenta remunerada.
    var total: Int?
    /// Lista de cada tarjeta, agrupada por día, recortada a `maxRows` y ya aplanada.
    var entries: [AccountCard: [ListEntry]] = [:]
    var weeks: [AccountCard: WeekSpend] = [:]
    /// Gasto de este mes (pagos tuyos) por tarjeta: la cara trasera de cada tarjeta.
    var monthSpent: [AccountCard: Int] = [:]
    var pace: PaceLine?
    var insights: [Insight] = []
    /// Ids de los avisos de atención (ámbar) del feed: la insignia de la pestaña Avisos cuenta los no vistos.
    var warningInsightIDs: [String] = []
    /// Nombre a mostrar de cada comercio (clave de `normalizeMerchant` -> el nombre más reciente con que llegó).
    var merchantNames: [String: String] = [:]
    /// Comercios silenciados, por nombre a mostrar, ya ordenados (pantalla "Comercios silenciados").
    var mutedList: [MutedMerchant] = []
    /// Lo que pide la configuración de avisos (interruptores de Avisos).
    var alertSettings = AlertSettings()
    /// Todos los movimientos, del más reciente al más antiguo: lo que recorre la búsqueda.
    var searchIndex: [Movement] = []
    /// Dominio del directorio de comercios por movimiento (su logo va en la app).
    var logoDomains: [UUID: String] = [:]
    /// Saldo del banco justo después de cada movimiento, cuando se puede calcular ("Te quedaban").
    var balanceAfter: [UUID: Int] = [:]
    /// Historial por comercio (clave de `normalizeMerchant`) y sus últimos pagos (más reciente primero, máx. 4).
    var histories: [String: MerchantHistory] = [:]
    var recentPayments: [String: [Movement]] = [:]
    var mutedMerchants: Set<String> = []
    var hasItems = false
    /// Pestaña Gasto: inicio de cada mes (del más antiguo al actual, máx. 13) y su página.
    var spendingMonths: [Date] = []
    var spendingPages: [Date: SpendingPage] = [:]
    /// Presupuestos del mes en curso, medias de 3 meses (clave "month" o "cat-<raw>"), movimientos por categoría y mes
    /// (clave "<año>-<mes>|<raw>"), traspasos y las filas finales de Gasto.
    var budgets: [BudgetStatus] = []
    var budgetSuggestions: [String: Int] = [:]
    var categoryEntries: [String: [ListEntry]] = [:]
    var categoryHeaders: [String: CategoryHeader] = [:]
    var transferEntries: [ListEntry] = []
    var spendingLinks = SpendingLinkTexts()
    /// Suscripciones activas y ocultas, y lo que cuestan al mes y al año.
    var subscriptions: [SubscriptionRow] = []
    var hiddenSubscriptions: [SubscriptionRow] = []
    var subscriptionsMonthlyCents = 0
    var subscriptionsYearlyCents = 0
    /// Categoría de cada pago (la del movimiento, la recordada del comercio o la que deduce la app); los ingresos no tienen.
    /// Se calcula una sola vez por reconstrucción: la hoja y las listas solo leen.
    var categories: [UUID: SpendingCategory] = [:]
    /// Claves de las suscripciones activas con que se calculó `categories` (Tirones 2: las usa `patchedForEdit`).
    var subscriptionKeys: Set<String> = []
    /// Lo que no suma como gasto con que se calcularon las sumas (Tirones 2: lo usa `patchedForEdit` para los presupuestos).
    var notSpending: Set<UUID> = []
    /// Ids de los traspasos entre tus cuentas (pares detectados y marcados a mano), calculados una sola vez.
    var ownTransfers: Set<UUID> = []
    /// Capturados sin confirmar por el banco tras el margen de cobertura (Plan 2, tarea 11).
    /// Las líneas de estado de cada banco se calculan en vivo al dibujar (U45).
    var unconfirmed: Set<UUID> = []
    /// Día en que se calculó; al cambiar de día hay que recalcular aunque el estado no cambie.
    var day = Date.distantPast

    init() {}

    /// Tirones 2, ronda 2: lo que enseña Inicio (sus tarjetas, el abanico, la lista, «Gastado en 7 días», la búsqueda)
    /// es igual en las dos. Si se añade a Inicio algo que lea otro campo, va aquí también.
    func sameForHome(as other: LedgerSnapshot) -> Bool {
        total == other.total && balances == other.balances && savings == other.savings
            && savingsToConfirm == other.savingsToConfirm && monthSpent == other.monthSpent && pace == other.pace
            && weeks == other.weeks && ownTransfers == other.ownTransfers && logoDomains == other.logoDomains
            && day == other.day && entries == other.entries && searchIndex == other.searchIndex
    }

    /// Fluidez pro (punto 2): lo que enseña la raíz de la pestaña Gasto es igual en las dos instantáneas.
    func sameForSpending(as other: LedgerSnapshot) -> Bool {
        spendingMonths == other.spendingMonths && spendingPages == other.spendingPages
            && budgets == other.budgets && spendingLinks == other.spendingLinks
    }

    init(state: LedgerState, now: Date = Date(), calendar: Calendar = .current, cachedASPSPs: [EBASPSP]? = nil) {
        day = calendar.startOfDay(for: now)
        let ledger = Ledger(state: state)
        for bank in BankID.allCases {
            if let b = ledger.balance(bank), let base = state.balances[bank] {
                balances[bank] = BalanceInfo(cents: b.cents, estimated: b.estimated, setAt: base.setAt, fromBank: base.fromBank,
                                             origin: base.origin)
            }
        }
        savings = ledger.savingsBalance(now: now)
        savingsToConfirm = ledger.savingsTransfersToConfirm(now: now)
        // Lo mismo que `ledger.total(now:)`, con la remunerada ya calculada.
        total = Ledger.total(banks: ledger.banksTotal(), savings: savings)
        let unconfirmedSet = unconfirmedCaptureIDs(in: state, now: now)
        unconfirmed = unconfirmedSet
        // Lo que no suma como gasto (traspasos entre tus cuentas, capturados sin confirmar y capturados con pareja probable
        // en una fila del banco) se calcula una sola vez por reconstrucción y se pasa a todas las sumas.
        // `transfers` (solo los traspasos) sirve únicamente para la lista «Traspasos entre tus cuentas» y su cuenta.
        let transfers = ownTransferIDs(in: state.movements)
        let notSpending = spendingExclusions(in: state, now: now, ownTransfers: transfers)
        mutedMerchants = state.mutedMerchants
        ownTransfers = transfers
        self.notSpending = notSpending

        let byDate = state.movements.sorted { $0.date > $1.date }
        searchIndex = byDate
        for m in byDate {
            if let domain = m.logoDomain { logoDomains[m.id] = domain }
        }

        // Listas por tarjeta.
        let items = (byDate.map { LedgerItem.movement($0) } + state.unread.map { LedgerItem.unread($0) })
            .sorted { $0.date > $1.date }
        hasItems = !items.isEmpty
        for card in AccountCard.bankCards {
            let mine = card.bank.map { bank in items.filter { $0.bank == bank } } ?? items
            let grouped = Self.sections(for: Array(mine.prefix(Self.maxRows)), showsBank: card == .all, now: now, calendar: calendar,
                                       ownTransfers: transfers, unconfirmed: unconfirmedSet)
            entries[card] = ListEntry.flatten(grouped, prefix: card.rawValue)
            weeks[card] = WeekSpend(movements: state.movements, bank: card.bank, now: now, calendar: calendar, notSpending: notSpending)
        }

        // Gasto del mes por tarjeta.
        let monthStart = calendar.dateInterval(of: .month, for: now)?.start ?? now
        var spent: [AccountCard: Int] = [:]
        for m in spendingMovements(in: state.movements, notSpending: notSpending) where m.date >= monthStart && movementCounts(m, upTo: now, calendar: calendar) {
            spent[.all, default: 0] += abs(m.amountCents)
            spent[AccountCard(bank: m.bank), default: 0] += abs(m.amountCents)
        }
        monthSpent = spent

        let previousMonth = calendar.date(byAdding: .day, value: -1, to: monthStart) ?? monthStart
        let monthName = previousMonth.formatted(Date.FormatStyle(locale: Locale(identifier: "es_ES")).month(.wide))
        let corePace = spendingPace(movements: state.movements, now: now, calendar: calendar, notSpending: notSpending)
        if let p = corePace {
            pace = PaceLine(thisMonthCents: p.thisMonthCents, differenceCents: p.differenceCents, previousMonthName: monthName)
        } else if let month = spent[.all] {
            pace = PaceLine(thisMonthCents: month, differenceCents: nil, previousMonthName: monthName)
        }

        // "Te quedaban": saldo actual menos lo que pasó después de cada movimiento, banco a banco. Solo para
        // movimientos desde la base del saldo (`setAt`; el del propio aviso que trajo el saldo cae justo en `setAt`
        // y el saldo del banco ya lo incluye), que son los que `Ledger.balance` tiene en cuenta;
        // de los anteriores no se sabe y no se enseña nada.
        for bank in BankID.allCases {
            guard let current = balances[bank]?.cents, let reading = state.balances[bank] else { continue }
            // Mismo criterio que `Ledger.balance` (un solo sitio en Core: `addsToReading`): lo que el saldo no suma
            // (registros del banco, ya enlazados, extractos sobre un saldo del banco) no cambia la cuenta ni enseña
            // "Te quedaban". El movimiento que cae justo en la base ya está dentro de la lectura.
            balanceAfter.merge(
                Ledger.balancesAfter(bank: bank, current: current, reading: reading, movements: byDate)) { _, new in new }
        }

        // Historial por comercio.
        var payments: [String: [Movement]] = [:]
        var names: [String: String] = [:]
        for m in byDate {
            guard let merchant = m.merchant else { continue }
            let key = normalizeMerchant(merchant)
            guard !key.isEmpty else { continue }
            names[key] = names[key] ?? merchant
            if m.kind == .payment && !m.flaggedNotMine && (payments[key]?.count ?? 0) < 4 {
                payments[key, default: []].append(m)
            }
        }
        recentPayments = payments
        merchantNames = names
        // Una sola pasada para todos los comercios (antes: una pasada completa por comercio).
        let all = merchantHistories(in: state.movements, now: now, calendar: calendar, notSpending: notSpending)
        let empty = MerchantHistory(countThisMonth: 0, totalThisMonthCents: 0, countAllTime: 0, firstDate: nil)
        for key in names.keys {
            histories[key] = all[key] ?? empty
        }
        alertSettings = state.alertSettings
        mutedList = state.mutedMerchants
            .map { MutedMerchant(key: $0, name: names[$0] ?? $0.capitalized, raw: names[$0] ?? $0) }
            .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }

        insights = MiBancoCore.insights(for: state, now: now, calendar: calendar, notSpending: notSpending)
        warningInsightIDs = insights.filter { $0.severity == .warning }.map(\.id)

        // Pestaña Gasto: todas las páginas aquí, nunca en un `body`.
        // Las suscripciones activas se detectan una sola vez y sirven a todas las pantallas de Gasto.
        // Las ocultas salen de la misma detección: no se repite.
        let detected = detectSubscriptions(in: state.movements, now: now, calendar: calendar, notSpending: notSpending)
        let dismissed = state.dismissedSubscriptions
        let subscriptions = detected.filter { !dismissed.contains("\($0.bank.rawValue)|\($0.id)") }
        let hiddenDetected = detected.filter { dismissed.contains("\($0.bank.rawValue)|\($0.id)") }
        // Categoría de cada pago (la hoja y las listas solo leen): las claves de las suscripciones activas son las de
        // esta misma detección, no se recalculan por movimiento.
        let activeKeys = Set(subscriptions.map(\.id))
        subscriptionKeys = activeKeys
        for m in state.movements {
            if let category = categoryOf(m, in: state, subscriptionKeys: activeKeys) { categories[m.id] = category }
        }
        let built = Self.spendingPages(state: state, now: now, calendar: calendar, notSpending: notSpending,
                                       subscriptions: subscriptions, pace: corePace)
        spendingMonths = built.months
        spendingPages = built.pages
        let extras = Self.budgetExtras(state: state, now: now, calendar: calendar, notSpending: notSpending, transfers: transfers,
                                       subscriptions: subscriptions, months: built.months, pages: built.pages)
        budgets = extras.budgets
        budgetSuggestions = extras.suggestions
        categoryEntries = extras.categoryEntries
        categoryHeaders = extras.categoryHeaders
        transferEntries = extras.transferEntries
        spendingLinks = extras.links
        let subs = Self.subscriptionExtras(state: state, now: now, calendar: calendar,
                                           subscriptions: subscriptions, hidden: hiddenDetected)
        self.subscriptions = subs.subscriptions
        hiddenSubscriptions = subs.hidden
        subscriptionsMonthlyCents = subs.monthlyCents
        subscriptionsYearlyCents = subs.yearlyCents
        spendingLinks.subscriptions = subs.summary
    }

    func list(for card: AccountCard) -> [ListEntry] { entries[card] ?? [] }

    /// Tirones 2 (punto 4): lo que se VE de un cambio del dueño, en el acto y en el hilo principal, mientras la instantánea
    /// entera se rehace aparte (`LedgerModel.publishEdit`). Lo que enseñan la hoja del movimiento, las filas y los
    /// interruptores: la categoría de los pagos tocados (y de los de su comercio, si cambió la del comercio), los traspasos
    /// entre tus cuentas, las filas de las listas de Inicio y de la búsqueda (nota, «No es mío», borrado), los comercios
    /// silenciados, los ajustes de avisos, qué suscripciones se ocultan, los saldos (con la remunerada, el total y «Te
    /// quedaban») y el estado de los presupuestos cuando cambia un tope o una categoría. Lo que depende de muchos pagos a la
    /// vez (las páginas de Gasto, la semana, las sumas por comercio, y los presupuestos cuando un pago deja de sumar) llega
    /// con la instantánea entera, un instante después. Todo con el trabajo justo: solo los pagos tocados, los traspasos de
    /// su mismo importe (un traspaso solo se empareja con otro del mismo importe) y las listas donde salen.
    /// `claims`: lo que esta versión adelantada da por bueno (la demo lo compara con la instantánea entera al llegar).
    func patchedForEdit(from old: LedgerState, to new: LedgerState, now: Date,
                        calendar: Calendar = .current) -> (snapshot: LedgerSnapshot, claims: Set<String>) {
        var out = self
        var claims: Set<String> = ["saldos", "total", "teQuedaban", "traspasos", "listas", "busqueda", "categorias",
                                   "avisos", "silenciados", "suscripciones"]
        if new.alertSettings != old.alertSettings { out.alertSettings = new.alertSettings }
        if new.mutedMerchants != old.mutedMerchants {
            out.mutedMerchants = new.mutedMerchants
            out.mutedList = new.mutedMerchants
                .map { MutedMerchant(key: $0, name: merchantNames[$0] ?? $0.capitalized, raw: merchantNames[$0] ?? $0) }
                .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
        }
        if new.dismissedSubscriptions != old.dismissedSubscriptions {
            // La fila va de una lista a la otra en el acto (`id` es la clave que guarda `dismissedSubscriptions`); las
            // cuentas del mes y del año llegan con la instantánea entera.
            let all = subscriptions + hiddenSubscriptions
            out.subscriptions = all.filter { !new.dismissedSubscriptions.contains($0.id) }
            out.hiddenSubscriptions = all.filter { new.dismissedSubscriptions.contains($0.id) }
        }
        let movementsChanged = new.movements != old.movements
        let unreadChanged = new.unread != old.unread
        let overridesChanged = new.categoryOverrides != old.categoryOverrides

        // Los pagos tocados: los que cambian (o se van, o llegan) y los de los comercios cuya categoría recordada cambia.
        var touched: [(old: Movement?, new: Movement?)] = []
        let sameShape = old.movements.count == new.movements.count
            && zip(old.movements, new.movements).allSatisfy { $0.id == $1.id }
        if movementsChanged {
            if sameShape {
                for (a, b) in zip(old.movements, new.movements) where a != b { touched.append((a, b)) }
            } else {
                let before = Dictionary(old.movements.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
                let after = Set(new.movements.map(\.id))
                for m in new.movements where before[m.id] != m { touched.append((before[m.id], m)) }
                for m in old.movements where !after.contains(m.id) { touched.append((m, nil)) }
            }
        }
        if overridesChanged {
            let merchants = Set(new.categoryOverrides.keys).union(old.categoryOverrides.keys)
                .filter { new.categoryOverrides[$0] != old.categoryOverrides[$0] }
            let already = Set(touched.compactMap { $0.new?.id })
            for m in new.movements where !already.contains(m.id) && merchants.contains(normalizeMerchant(m.merchant ?? "")) {
                touched.append((m, m))
            }
        }
        // ¿Cambia algo más que la nota, la categoría, el traspaso o «No es mío»? Entonces pueden cambiar los saldos y las
        // fechas (el orden de las listas).
        func moneyFields(_ m: Movement?) -> Movement? {
            guard var m else { return nil }
            m.note = nil
            m.category = nil
            m.ownTransfer = nil
            m.flaggedNotMine = false
            return m
        }
        let reshaped = !sameShape || touched.contains { $0.old?.date != $0.new?.date }
        let moneyTouched = !sameShape || touched.contains { moneyFields($0.old) != moneyFields($0.new) }
        // B-2/M-2: cambiar `ownTransfer` o `flaggedNotMine` en un traspaso de la remunerada afecta a `savings`/`total`.
        let savingsTouched = touched.contains { pair in
            (pair.old.map(isSavingsTransfer) ?? false) || (pair.new.map(isSavingsTransfer) ?? false)
        }
        // ¿Puede cambiar quién es traspaso? Todo salvo la nota y la categoría.
        let transfersTouched = !sameShape || touched.contains { pair in
            var x = pair.old, y = pair.new
            x?.note = nil
            x?.category = nil
            y?.note = nil
            y?.category = nil
            return x != y
        }
        for pair in touched {
            guard let m = pair.new else { out.categories[pair.old!.id] = nil; continue }
            out.categories[m.id] = categoryOf(m, in: new, subscriptionKeys: subscriptionKeys)
        }

        // Traspasos: un pago solo se empareja con un ingreso del MISMO importe; se rehacen solo esos importes.
        if transfersTouched {
            let amounts = Set(touched.flatMap { [$0.old, $0.new].compactMap { $0.map { abs($0.amountCents) } } })
            let stale = Set(old.movements.lazy.filter { amounts.contains(abs($0.amountCents)) }.map(\.id))
            let bucket = new.movements.filter { amounts.contains(abs($0.amountCents)) }
            out.ownTransfers = ownTransfers.subtracting(stale).union(ownTransferIDs(in: bucket))
        }

        // Las listas (recortadas a `maxRows`) y la búsqueda.
        if movementsChanged || unreadChanged {
            if reshaped {
                out.searchIndex = new.movements.sorted { $0.date > $1.date }
            } else {
                for pair in touched {
                    guard let m = pair.new, let i = out.searchIndex.firstIndex(where: { $0.id == m.id }) else { continue }
                    out.searchIndex[i] = m
                }
            }
            out.hasItems = !new.movements.isEmpty || !new.unread.isEmpty
            // Qué filas pueden verse distinto: las tocadas y las que entran o salen de los traspasos.
            let affected = Set(touched.compactMap { $0.new?.id ?? $0.old?.id })
                .union(out.ownTransfers.symmetricDifference(ownTransfers))
            for card in AccountCard.bankCards {
                let shown = (entries[card] ?? []).contains { entry in
                    if case .row(let row, _) = entry.kind { return affected.contains(row.id) }
                    return false
                }
                guard reshaped || unreadChanged || shown else { continue }
                let grouped = Self.sections(for: Self.topItems(for: card.bank, byDate: out.searchIndex, unread: new.unread),
                                            showsBank: card == .all, now: now, calendar: calendar,
                                            ownTransfers: out.ownTransfers, unconfirmed: unconfirmed)
                out.entries[card] = ListEntry.flatten(grouped, prefix: card.rawValue)
            }
        }

        // Un saldo puesto a mano, la remunerada o un pago que cuenta distinto: las cifras de la cabecera y de cada banco y
        // «Te quedaban», como en `init`.
        if new.balances != old.balances || new.savings != old.savings || moneyTouched || savingsTouched {
            let ledger = Ledger(state: new)
            var balances: [BankID: BalanceInfo] = [:]
            for bank in BankID.allCases {
                if let b = ledger.balance(bank), let base = new.balances[bank] {
                    balances[bank] = BalanceInfo(cents: b.cents, estimated: b.estimated, setAt: base.setAt,
                                                 fromBank: base.fromBank, origin: base.origin)
                }
            }
            out.balances = balances
            out.savings = ledger.savingsBalance(now: now)
            out.savingsToConfirm = ledger.savingsTransfersToConfirm(now: now)
            out.total = Ledger.total(banks: ledger.banksTotal(), savings: out.savings)
            var after: [UUID: Int] = [:]
            for bank in BankID.allCases {
                guard let current = balances[bank]?.cents, let reading = new.balances[bank] else { continue }
                after.merge(Ledger.balancesAfter(bank: bank, current: current, reading: reading,
                                                 movements: out.searchIndex)) { _, n in n }
            }
            out.balanceAfter = after
        }
        // Los presupuestos: un tope nuevo o un pago que cambia de categoría (lo que no suma como gasto es el mismo). Si un
        // pago deja de sumar (traspaso, «No es mío», borrado), llegan con la instantánea entera.
        if new.budgets != old.budgets || ((movementsChanged || overridesChanged) && !transfersTouched) {
            out.budgets = budgetStatuses(in: new, month: spendingMonths.last ?? now, now: now, calendar: calendar,
                                         notSpending: notSpending, subscriptionKeys: subscriptionKeys)
            claims.insert("presupuestos")
        }
        return (out, claims)
    }

    /// Las primeras `maxRows` entradas de una lista (pagos ya ordenados por fecha y avisos sin leer), en el mismo orden que
    /// `init` (a igual fecha, el pago antes que el aviso), sin ordenar el libro entero otra vez.
    private static func topItems(for bank: BankID?, byDate: [Movement], unread: [UnreadNotice]) -> [LedgerItem] {
        let notices = unread.filter { bank == nil || $0.bank == bank }.sorted { $0.date > $1.date }
        var out: [LedgerItem] = []
        var next = 0
        for m in byDate where bank == nil || m.bank == bank {
            while next < notices.count, notices[next].date > m.date, out.count < maxRows {
                out.append(.unread(notices[next]))
                next += 1
            }
            guard out.count < maxRows else { break }
            out.append(.movement(m))
            guard out.count < maxRows else { break }
        }
        while out.count < maxRows, next < notices.count {
            out.append(.unread(notices[next]))
            next += 1
        }
        return out
    }

    #if DEBUG
    /// Tirones 2 (punto 4, solo en la demo): qué de lo que `patchedForEdit` da por bueno (`claims`) no coincide con la
    /// instantánea entera del mismo cambio (vacío = todo igual). La sonda de recorridos lo publica (`parche=`).
    func patchDifferences(from built: LedgerSnapshot, claims: Set<String>) -> [String] {
        var out: [String] = []
        func check(_ name: String, _ same: Bool) { if claims.contains(name) && !same { out.append(name) } }
        check("categorias", categories == built.categories)
        check("traspasos", ownTransfers == built.ownTransfers)
        check("listas", entries == built.entries && hasItems == built.hasItems)
        check("busqueda", searchIndex == built.searchIndex)
        check("saldos", balances == built.balances && savings == built.savings && savingsToConfirm == built.savingsToConfirm)
        check("total", total == built.total)
        check("teQuedaban", balanceAfter == built.balanceAfter)
        check("presupuestos", budgets == built.budgets)
        check("silenciados", mutedList == built.mutedList && mutedMerchants == built.mutedMerchants)
        check("avisos", alertSettings == built.alertSettings)
        check("suscripciones", subscriptions.map(\.id) == built.subscriptions.map(\.id)
            && hiddenSubscriptions.map(\.id) == built.hiddenSubscriptions.map(\.id))
        return out
    }
    #endif

    func isMuted(_ merchant: String?) -> Bool {
        guard let merchant else { return false }
        let key = normalizeMerchant(merchant)
        return !key.isEmpty && mutedMerchants.contains(key)
    }

    // MARK: - Agrupar por día

    /// `items` ya ordenados del más reciente al más antiguo. `ownTransfers` (los traspasos solos, sin valor por defecto:
    /// toda lista lo pasa) pone «Traspaso» en vez de la hora.
    static func sections(for items: [LedgerItem], showsBank: Bool, now: Date, calendar: Calendar,
                         ownTransfers: Set<UUID>, unconfirmed: Set<UUID> = []) -> [DaySection] {
        var out: [DaySection] = []
        for (order, item) in items.enumerated() {
            let day = calendar.startOfDay(for: item.date)
            let isUnconfirmed: Bool = {
                if case .movement(let m) = item { return unconfirmed.contains(m.id) }
                return false
            }()
            let row = ListRow(
                item: item,
                order: order,
                title: title(of: item),
                subtitle: subtitle(of: item, showsBank: showsBank, ownTransfers: ownTransfers),
                unconfirmed: isUnconfirmed
            )
            if out.last?.id == day {
                out[out.count - 1].rows.append(row)
            } else {
                out.append(DaySection(id: day, title: dayTitle(day, now: now, calendar: calendar), rows: [row]))
            }
        }
        return out
    }

    static func title(of item: LedgerItem) -> String {
        switch item {
        case .movement(let m): m.displayTitle
        case .unread: "No se pudo leer este aviso"
        }
    }

    /// Todo: "Revolut · 18:47". Un banco: "18:47". La nota, si la hay, sustituye a la hora; un traspaso entre tus
    /// cuentas pone "Traspaso" en su lugar (la nota tiene prioridad); una fila de solo día (`dayOnly`) no muestra hora;
    /// `bankStatus == .pending` añade " · Pendiente".
    private static func subtitle(of item: LedgerItem, showsBank: Bool, ownTransfers: Set<UUID>) -> String {
        switch item {
        case .movement(let m):
            let detail: String
            if let note = m.note {
                detail = note
            } else if ownTransfers.contains(m.id) {
                detail = "Traspaso"
            } else if m.dayOnly {
                detail = ""
            } else {
                detail = m.date.formatted(timeStyle)
            }
            var parts: [String] = []
            if showsBank { parts.append(m.bank.displayName) }
            if !detail.isEmpty { parts.append(detail) }
            if m.bankStatus == .pending { parts.append("Pendiente") }
            return parts.joined(separator: " · ")
        case .unread(let n):
            return showsBank ? "\(n.bank?.displayName ?? "Banco sin identificar") · \(n.text)" : n.text
        }
    }

    /// "Hoy", "Ayer", "Martes, 17 nov" (con año si no es este).
    static func dayTitle(_ day: Date, now: Date, calendar: Calendar) -> String {
        if calendar.isDate(day, inSameDayAs: now) { return "Hoy" }
        if let yesterday = calendar.date(byAdding: .day, value: -1, to: now), calendar.isDate(day, inSameDayAs: yesterday) {
            return "Ayer"
        }
        let weekday = day.formatted(Date.FormatStyle(locale: spanish).weekday(.wide))
        let month = day.formatted(Date.FormatStyle(locale: spanish).month(.abbreviated)).replacing(".", with: "")
        var text = "\(weekday.prefix(1).uppercased())\(weekday.dropFirst()), \(calendar.component(.day, from: day)) \(month)"
        if calendar.component(.year, from: day) != calendar.component(.year, from: now) {
            text += " \(calendar.component(.year, from: day))"
        }
        return text
    }

    static let spanish = Locale(identifier: "es_ES")
    static let timeStyle = Date.FormatStyle(locale: spanish).hour(.twoDigits(amPM: .omitted)).minute(.twoDigits)
}

extension Movement {
    /// Comercio más rico disponible (aviso o banco), o "Pago"/"Ingreso" si no se conoce.
    var displayTitle: String { displayMerchant ?? (kind == .payment ? "Pago" : "Ingreso") }
}
