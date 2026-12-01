#if DEBUG
import Foundation

/// Solo DEBUG (Tirones): un libro grande, inventado y determinista, con el volumen de uso real de meses: unos 1.700
/// movimientos en 8 meses entre los tres bancos, con avisos y pagos de Cartera, filas del banco (de solo día, pendientes con
/// su apuntado, con MCC), avisos enlazados a su fila, traspasos entre tus cuentas, traspasos con la cuenta remunerada,
/// Bizums, suscripciones, nómina, intereses y operaciones de valores. Lo usan la demo (`-MiBancoDemoBigLedger`) para medir
/// los tirones del arranque y las pruebas de equivalencia de Core. Mismo `now` = mismo libro, byte a byte.
public enum BigLedgerFixture {
    /// Días de historial (8 meses).
    public static let days = 243

    public static func state(now: Date) -> LedgerState {
        var builder = Builder(now: now)
        builder.build()
        return builder.state
    }

    /// Generador pseudoaleatorio fijo (SplitMix64): siempre la misma secuencia.
    struct Random {
        var seed: UInt64
        mutating func next() -> UInt64 {
            seed &+= 0x9E37_79B9_7F4A_7C15
            var z = seed
            z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
            z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
            return z ^ (z >> 31)
        }
        mutating func int(_ range: ClosedRange<Int>) -> Int {
            range.lowerBound + Int(next() % UInt64(range.upperBound - range.lowerBound + 1))
        }
        mutating func chance(_ percent: Int) -> Bool { int(0...99) < percent }
        mutating func pick<T>(_ items: [T]) -> T { items[int(0...(items.count - 1))] }
    }

    private struct Shop {
        let name: String
        let bankName: String
        let mcc: String?
        let cents: ClosedRange<Int>
    }

    /// Comercios inventados o cadenas conocidas, con el texto con que los da el banco (pasarelas, sufijos, números de
    /// tienda) para que la limpieza del nombre y el directorio trabajen como con datos reales.
    private static let shops: [Shop] = [
        Shop(name: "Mercadona", bankName: "MERCADONA VALENCIA 1234", mcc: "5411", cents: 800...9_500),
        Shop(name: "Carrefour", bankName: "CARREFOUR EXPRESS MADRID", mcc: "5411", cents: 500...6_000),
        Shop(name: "Lidl", bankName: "LIDL SUPERMERCADOS S.A.U.", mcc: nil, cents: 900...5_500),
        Shop(name: "Dia", bankName: "DIA RETAIL ESPANA SA 0456", mcc: "5411", cents: 300...2_500),
        Shop(name: "Amazon", bankName: "AMZN Mktp ES*2K4L91", mcc: "5999", cents: 999...8_900),
        Shop(name: "Zara", bankName: "ZARA ESPANA 2231", mcc: nil, cents: 1_995...7_995),
        Shop(name: "Primark", bankName: "PRIMARK STORES LTD", mcc: "5651", cents: 500...4_000),
        Shop(name: "Repsol", bankName: "REPSOL ESTACION 12", mcc: "5541", cents: 3_000...7_500),
        Shop(name: "Bar Ruta Norte", bankName: "SUMUP *BAR RUTA NORTE", mcc: "5812", cents: 180...2_400),
        Shop(name: "Cafeteria Plaza Luna", bankName: "CAFETERIA PLAZA LUNA SL", mcc: nil, cents: 150...900),
        Shop(name: "Pizzeria Monte Azul", bankName: "PIZZERIA MONTE AZUL", mcc: "5814", cents: 1_200...3_800),
        Shop(name: "Farmacia Lirio", bankName: "FARMACIA LIRIO 24", mcc: "5912", cents: 300...3_000),
        Shop(name: "Taller Gris", bankName: "PAYPAL *TALLERGRIS", mcc: nil, cents: 2_000...12_000),
        Shop(name: "Libreria Faro", bankName: "LIBRERIA FARO S.L.", mcc: nil, cents: 800...3_500),
        Shop(name: "Uber", bankName: "UBER *TRIP HELP.UBER.COM", mcc: "4121", cents: 600...2_600),
        Shop(name: "Cabify", bankName: "CABIFY ESPANA", mcc: nil, cents: 700...2_400),
        Shop(name: "Just Eat", bankName: "JUST EAT SPAIN", mcc: nil, cents: 1_400...3_200),
        Shop(name: "Cine Estrella", bankName: "CINE ESTRELLA 3D", mcc: "7832", cents: 700...1_800),
        Shop(name: "Ferreteria Nogal", bankName: "FERRETERIA NOGAL", mcc: nil, cents: 300...4_500),
        Shop(name: "Tienda Rara 88", bankName: "ZTL*TIENDA RARA 88", mcc: nil, cents: 200...2_000),
        Shop(name: "Horno San Telmo", bankName: "HORNO SAN TELMO", mcc: "5462", cents: 120...800),
        Shop(name: "Decathlon", bankName: "DECATHLON ESPANA 104", mcc: nil, cents: 1_000...9_000),
        Shop(name: "Ikea", bankName: "IKEA IBERICA SA", mcc: nil, cents: 1_500...19_000),
        Shop(name: "Renfe", bankName: "RENFE VIAJEROS", mcc: "4112", cents: 900...6_500),
    ]

    /// Cobros mensuales (suscripciones y recibos): banco, nombre, importe y día del mes.
    private static let monthly: [(bank: BankID, name: String, cents: Int, day: Int)] = [
        (.rev, "Netflix", 1_399, 5), (.rev, "Spotify", 1_099, 12), (.ima, "Movistar", 4_590, 3),
        (.ima, "Iberdrola", 6_230, 20), (.rev, "iCloud", 299, 17), (.ima, "Gimnasio Cumbre", 3_990, 1),
    ]

    private static let people = ["Ana", "Luis", "Marta", "Pablo", "Irene", "Sergio", "Nuria", "Hugo"]

    private struct Builder {
        let now: Date
        let calendar: Calendar
        var random = Random(seed: 0x0D1C_E5EE_D5EE_D001)
        var counter: UInt64 = 0
        var movements: [Movement] = []
        var state = LedgerState()

        init(now: Date) {
            self.now = now
            calendar = madridCalendar
        }

        mutating func id() -> UUID {
            counter += 1
            var bytes = [UInt8](repeating: 0, count: 16)
            var value = counter
            for i in 0..<8 {
                bytes[15 - i] = UInt8(value & 0xFF)
                value >>= 8
            }
            bytes[0] = 0xB1
            bytes[1] = 0x6F
            bytes[6] = 0x40 | (bytes[6] & 0x0F)
            bytes[8] = 0x80 | (bytes[8] & 0x3F)
            return UUID(uuid: (bytes[0], bytes[1], bytes[2], bytes[3], bytes[4], bytes[5], bytes[6], bytes[7],
                               bytes[8], bytes[9], bytes[10], bytes[11], bytes[12], bytes[13], bytes[14], bytes[15]))
        }

        func day(_ daysAgo: Int, hour: Int, minute: Int) -> Date {
            let start = calendar.startOfDay(for: now)
            let base = calendar.date(byAdding: .day, value: -daysAgo, to: start) ?? start
            let date = base.addingTimeInterval(TimeInterval(hour * 3_600 + minute * 60))
            // Nada en el futuro: lo de hoy, como mucho hace un minuto.
            return min(date, now.addingTimeInterval(-60 - TimeInterval(daysAgo)))
        }

        func noon(_ daysAgo: Int) -> Date {
            let start = calendar.startOfDay(for: now)
            let base = calendar.date(byAdding: .day, value: -daysAgo, to: start) ?? start
            return base.addingTimeInterval(12 * 3_600)
        }

        /// Fila propia del banco (Enable Banking): de solo día, a mediodía, vista al día siguiente.
        mutating func bankRow(_ bank: BankID, cents: Int, merchant: String, daysAgo: Int, mcc: String? = nil,
                              pending: Bool = false, person: Bool? = nil, excluded: Bool = false) {
            let date = noon(daysAgo)
            let seen = min(now.addingTimeInterval(-600), date.addingTimeInterval(pending ? 3_600 : 20 * 3_600))
            movements.append(Movement(
                id: id(), bank: bank, amountCents: cents, merchant: merchant, kind: cents < 0 ? .payment : .income,
                source: .bank, date: date, bankRef: "ref-\(bank.rawValue)-\(counter)", bankStatus: pending ? .pending : .booked,
                importedAt: seen, dayOnly: true, bankMerchant: merchant, excludedFromSpending: excluded,
                firstSeenStatus: pending ? .pending : .booked, personPayment: person, merchantCategoryCode: mcc))
        }

        mutating func build() {
            for daysAgo in stride(from: BigLedgerFixture.days, through: 0, by: -1) {
                buildDay(daysAgo)
            }
            buildMonthly()
            buildState()
        }

        mutating func buildDay(_ daysAgo: Int) {
            // Compras del día: 4 a 7, repartidas entre los bancos y sus fuentes.
            let purchases = random.int(4...7)
            for _ in 0..<purchases {
                let shop = random.pick(BigLedgerFixture.shops)
                let cents = -random.int(shop.cents)
                let hour = random.int(8...22), minute = random.int(0...59)
                let roll = random.int(0...99)
                if roll < 30 {
                    // Revolut: aviso enlazado a su fila del banco (un solo movimiento, con hora y MCC).
                    let date = day(daysAgo, hour: hour, minute: minute)
                    movements.append(Movement(
                        id: id(), bank: .rev, amountCents: cents, merchant: shop.name, kind: .payment, source: .notification,
                        date: date, isShop: true, bankRef: "ref-rev-\(counter)", bankStatus: .booked,
                        importedAt: date.addingTimeInterval(4 * 3_600), bankMerchant: shop.bankName,
                        linkedAt: min(now.addingTimeInterval(-300), date.addingTimeInterval(4 * 3_600)),
                        merchantCategoryCode: shop.mcc))
                } else if roll < 50 {
                    // imagin: pago de Cartera sin enlazar (imagin no está conectado en la demo grande).
                    movements.append(Movement(
                        id: id(), bank: .ima, amountCents: cents, merchant: shop.name, kind: .payment, source: .wallet,
                        date: day(daysAgo, hour: hour, minute: minute), isShop: true))
                } else if roll < 80 {
                    // Revolut: solo la fila del banco (el aviso no llegó).
                    bankRow(.rev, cents: cents, merchant: shop.bankName, daysAgo: daysAgo, mcc: shop.mcc)
                } else if roll < 92 {
                    // imagin: aviso sin enlazar.
                    movements.append(Movement(
                        id: id(), bank: .ima, amountCents: cents, merchant: shop.bankName, kind: .payment,
                        source: .notification, date: day(daysAgo, hour: hour, minute: minute), isShop: false))
                } else {
                    // Trade Republic: tarjeta, aviso.
                    movements.append(Movement(
                        id: id(), bank: .tr, amountCents: cents, merchant: shop.name, kind: .payment, source: .notification,
                        date: day(daysAgo, hour: hour, minute: minute), isShop: true))
                }
            }
            // Pendiente del banco con su apuntado unos días después (y uno que sigue pendiente, los últimos días).
            if random.chance(18) {
                let shop = random.pick(BigLedgerFixture.shops)
                let cents = -random.int(shop.cents)
                bankRow(.rev, cents: cents, merchant: shop.bankName, daysAgo: daysAgo, mcc: shop.mcc, pending: true)
                let later = max(0, daysAgo - random.int(1...3))
                if later > 0 { bankRow(.rev, cents: cents, merchant: shop.bankName, daysAgo: later, mcc: shop.mcc) }
            }
            // Bizum a una persona (a veces de vuelta).
            if random.chance(22) {
                let who = random.pick(BigLedgerFixture.people)
                let cents = random.int(5...60) * 100
                let incoming = random.chance(35)
                movements.append(Movement(
                    id: id(), bank: .ima, amountCents: incoming ? cents : -cents,
                    merchant: incoming ? "Bizum de \(who)" : "Bizum a \(who)", kind: incoming ? .income : .payment,
                    source: .notification, date: day(daysAgo, hour: random.int(9...22), minute: random.int(0...59)),
                    personPayment: incoming ? nil : true))
            }
            // Traspaso entre tus cuentas: sale de imagin y entra en Revolut (mismo importe, minutos después).
            if random.chance(9) {
                let cents = random.int(2...30) * 1_000
                let hour = random.int(9...20), minute = random.int(0...40)
                movements.append(Movement(
                    id: id(), bank: .ima, amountCents: -cents, merchant: "Transferencia a Revolut", kind: .payment,
                    source: .notification, date: day(daysAgo, hour: hour, minute: minute)))
                bankRow(.rev, cents: cents, merchant: "Top-Up by *1234", daysAgo: daysAgo)
            }
            // Traspasos con la cuenta remunerada (Revolut): «To EUR Savings» y, de vez en cuando, de vuelta.
            if random.chance(12) {
                let cents = random.int(1...20) * 500
                let back = random.chance(30)
                let date = day(daysAgo, hour: random.int(8...21), minute: random.int(0...59))
                let text = back ? "From EUR Savings" : "To EUR Savings"
                movements.append(Movement(
                    id: id(), bank: .rev, amountCents: back ? cents : -cents, merchant: text, kind: back ? .income : .payment,
                    source: .notification, date: date))
                // Su fila del banco sin enlazar (el mismo dinero: la remunerada no la cuenta dos veces).
                if random.chance(50) {
                    bankRow(.rev, cents: back ? cents : -cents, merchant: text, daysAgo: daysAgo)
                }
            }
            // Trade Republic: plan de inversión (operación de valores, no es gasto) cada lunes.
            let weekday = calendar.component(.weekday, from: noon(daysAgo))
            if weekday == 2 {
                movements.append(Movement(
                    id: id(), bank: .tr, amountCents: -5_000, merchant: "Savings plan execution MSCI World",
                    kind: .payment, source: .statement, date: noon(daysAgo), statementRef: "tr-\(counter)",
                    importedAt: noon(max(0, daysAgo - 1)), dayOnly: true, excludedFromSpending: true))
            }
        }

        mutating func buildMonthly() {
            // Nómina, intereses y cobros mensuales, mes a mes.
            for monthsAgo in 0...8 {
                guard let monthStart = calendar.date(byAdding: .month, value: -monthsAgo,
                                                     to: calendar.dateInterval(of: .month, for: now)?.start ?? now) else { continue }
                func date(_ dayOfMonth: Int, hour: Int) -> Date? {
                    guard let d = calendar.date(byAdding: .day, value: dayOfMonth - 1, to: monthStart) else { return nil }
                    let at = d.addingTimeInterval(TimeInterval(hour * 3_600))
                    let earliest = calendar.date(byAdding: .day, value: -BigLedgerFixture.days, to: now) ?? now
                    return at < now && at > earliest ? at : nil
                }
                if let payday = date(28, hour: 7) {
                    movements.append(Movement(
                        id: id(), bank: .ima, amountCents: 185_000, merchant: "Nomina Empresa Ficticia SL", kind: .income,
                        source: .notification, date: payday))
                }
                if let interest = date(1, hour: 9) {
                    movements.append(Movement(
                        id: id(), bank: .tr, amountCents: random.int(300...900), merchant: "Intereses", kind: .income,
                        source: .notification, date: interest))
                }
                for charge in BigLedgerFixture.monthly {
                    guard let at = date(charge.day, hour: 10) else { continue }
                    movements.append(Movement(
                        id: id(), bank: charge.bank, amountCents: -charge.cents, merchant: charge.name, kind: .payment,
                        source: .notification, date: at, isShop: false))
                }
            }
        }

        mutating func buildState() {
            let sorted = movements.sorted { $0.date != $1.date ? $0.date < $1.date : $0.id.uuidString < $1.id.uuidString }
            let fetched = now.addingTimeInterval(-25 * 60)
            var revLink = BankLinkInfo(connectedAt: now.addingTimeInterval(-200 * 86_400),
                                       consentValidUntil: now.addingTimeInterval(60 * 86_400))
            revLink.lastSuccessAt = fetched
            revLink.lastAttemptAt = fetched
            revLink.historyLoaded = true
            state = LedgerState(
                balances: [
                    .rev: ManualBalance(cents: 41_288, setAt: fetched, origin: .bank, fetchedAt: fetched),
                    .ima: ManualBalance(cents: 230_455, setAt: now.addingTimeInterval(-3 * 86_400), fromBank: false),
                    .tr: ManualBalance(cents: 512_000, setAt: now.addingTimeInterval(-9 * 86_400), fromBank: true),
                ],
                movements: sorted,
                unread: [UnreadNotice(id: id(), bank: .ima, text: "Aviso de prueba que no se pudo leer",
                                      date: now.addingTimeInterval(-5 * 3_600))],
                mutedMerchants: ["horno san telmo"],
                categoryOverrides: ["tienda rara 88": .ocio, "taller gris": .transporte],
                budgets: Budgets(monthlyCents: 150_000, byCategory: [.comerFuera: 20_000, .supermercado: 45_000]),
                dismissedSubscriptions: ["ima|gimnasio cumbre"],
                links: [.rev: revLink],
                statementCoverage: [.tr: [DateInterval(start: now.addingTimeInterval(-240 * 86_400),
                                                       end: now.addingTimeInterval(-10 * 86_400))]],
                savings: SavingsAccount(baselineCents: 600_000, baselineAt: now.addingTimeInterval(-150 * 86_400),
                                        annualRateBasisPoints: 225))
        }
    }
}
#endif
