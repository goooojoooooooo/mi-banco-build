import Foundation
import UserNotifications
import MiBancoCore

enum AlertPoster {
    static let category = AlertCategoryID.movement

    /// Una vez al arrancar: permiso y categoría (sin acciones) para la vista expandida.
    static func setup() async {
        let center = UNUserNotificationCenter.current()
        center.delegate = ForegroundPresenter.shared
        _ = try? await center.requestAuthorization(options: [.alert, .sound, .badge])
        // C-3: con las previsualizaciones ocultas, las categorías con cifras dicen solo «Nuevo movimiento».
        let openAction = UNNotificationAction(
            identifier: AlertActionID.openMovement,
            title: "Ver movimiento",
            options: [.foreground]
        )
        center.setNotificationCategories([
            UNNotificationCategory(identifier: category, actions: [openAction], intentIdentifiers: [],
                                   hiddenPreviewsBodyPlaceholder: hiddenPreviewsPlaceholder(forCategory: category) ?? "",
                                   options: [.customDismissAction]),
            UNNotificationCategory(identifier: InsightNotifier.category, actions: [], intentIdentifiers: [],
                                   hiddenPreviewsBodyPlaceholder: hiddenPreviewsPlaceholder(forCategory: InsightNotifier.category) ?? "",
                                   options: []),
            UNNotificationCategory(identifier: MorningBriefingNotifier.category, actions: [], intentIdentifiers: [], options: []),
            UNNotificationCategory(identifier: BankReminders.category, actions: [], intentIdentifiers: [], options: []),
            // Unión Nyx + seguridad (M-2): los de Nyx también, con su frase genérica.
            UNNotificationCategory(identifier: NyxNotifier.category, actions: [], intentIdentifiers: [],
                                   hiddenPreviewsBodyPlaceholder: hiddenPreviewsPlaceholder(forCategory: NyxNotifier.category) ?? "",
                                   options: []),
        ])
    }

    /// `balances`: saldo de cada banco con saldo, DESPUÉS del movimiento. `previousBalance`: saldo de este banco antes.
    /// `estimated`: el saldo de este banco es una estimación; el cuerpo dice "Te quedan unos".
    /// `merchantMonth`: compras y gasto de este mes en ese comercio (con este pago). `todaySpentCents`: gastado hoy.
    /// `isTest`: el aviso de «Probar aviso», siempre con el mismo identificador (uno nuevo sustituye al anterior).
    static func post(movement m: Movement, balance: Int?, estimated: Bool, balances: [String: Int], previousBalance: Int?,
                     totalCents: Int? = nil, hasMultipleBalances: Bool? = nil,
                     merchantMonth: MerchantHistory? = nil, todaySpentCents: Int? = nil, isTest: Bool = false,
                     passive: Bool = false) async {
        // Ojo cerrado al componerlo: ni importe ni saldo en el texto plegado ni en `userInfo` (SEC-06).
        let hidden = eyeClosed
        let text = alertText(for: m, balance: balance, estimated: estimated, hidden: hidden)
        let content = UNMutableNotificationContent()
        content.title = text.title
        content.body = text.body
        content.sound = .default
        content.categoryIdentifier = category
        content.threadIdentifier = m.bank.rawValue
        // Pasivo cuando la Live Activity ya alerta de este movimiento: queda en la lista sin segundo sonido ni banner.
        content.interruptionLevel = passive ? .passive : .active
        if passive { content.sound = nil }
        content.userInfo = movementNotificationUserInfo(
            movement: m,
            balances: balances,
            previousBalance: previousBalance,
            estimated: estimated,
            merchantMonth: merchantMonth,
            todaySpentCents: todaySpentCents,
            hidden: hidden,
            totalCents: totalCents,
            hasMultipleBalances: hasMultipleBalances,
            routeKey: AlertRoute.Keys.route,
            routeValue: AlertRoute.Keys.movementRoute,
            movementIDKey: AlertRoute.Keys.movementID
        )
        let id = movementNotificationIdentifier(movementID: m.id, isTest: isTest)
        if isTest {
            // El de la prueba anterior se quita de la lista antes de poner el nuevo: nunca dos iguales.
            UNUserNotificationCenter.current().removeDeliveredNotifications(withIdentifiers: [id])
        }
        await add(content, id: id)
    }

    /// Retira del Centro de Notificaciones los avisos ya entregados que pueden llevar cifras (`MOVEMENT`, `INSIGHT` y `NYX`),
    /// dejando intactos los demás (`BRIEFING`, `BANK_CONSENT`, avisos sin leer).
    static func removeDeliveredSensitiveNotifications() async {
        let center = UNUserNotificationCenter.current()
        let delivered = await center.deliveredNotifications()
        let descriptors = delivered.map {
            DeliveredAlertDescriptor(
                identifier: $0.request.identifier,
                categoryIdentifier: $0.request.content.categoryIdentifier
            )
        }
        // Unión Nyx + seguridad (M-2): la lista de siempre (`sensitiveAlertCategories`) ya lleva los de Nyx.
        let ids = deliveredAlertIdentifiersToRemoveForPrivacy(descriptors)
        guard !ids.isEmpty else { return }
        center.removeDeliveredNotifications(withIdentifiers: ids)
    }

    /// El ojo de la app ahora mismo (la fuente de verdad: el almacén de `AppPreferences`), para componer avisos.
    /// Ronda 1 (I-1): el ojo EFECTIVO de lo que sale de la app: también cerrado mientras este proceso sabe que la pantalla
    /// se graba o se duplica (`ScreenCapture`), sin tocar el ojo guardado. Lo leen los avisos, su carga, los avisos
    /// programados y la Live Activity.
    static var eyeClosed: Bool {
        // N-3: la fuente de verdad de la app (no la copia de la suite). M-4: con la misma lectura que la app.
        AppPreferences.storedPrivateMode || ScreenCapture.isActive
    }

    /// «Tienes avisos de <banco> por revisar»: sin importes ni texto del aviso, sin Live Activity y como mucho uno por
    /// banco y hora (`shouldPostUnreadNotice`); uno nuevo sustituye al anterior del mismo banco.
    static func postUnread(bank: BankID?) async {
        let id = unreadNoticeIdentifier(bank: bank)
        let key = "unreadNoticePostedAt.\(id)"
        let defaults = UserDefaults.standard
        let now = Date()
        guard shouldPostUnreadNotice(lastPosted: defaults.object(forKey: key) as? Date, now: now) else { return }
        defaults.set(now, forKey: key)
        let text = unreadNoticeText(bank: bank)
        let content = UNMutableNotificationContent()
        content.title = text.title
        content.body = text.body
        content.interruptionLevel = .active
        await add(content, id: id)
    }

    // Sin permiso el aviso simplemente no sale: el movimiento ya está guardado.
    private static func add(_ content: UNNotificationContent, id: String) async {
        try? await UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: id, content: content, trigger: nil))
    }
}
