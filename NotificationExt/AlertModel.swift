#if DEBUG || NOTIFICATION_EXTENSION
import Observation
import UserNotifications
import MiBancoCore

/// Lee todo de `userInfo` (ver AlertPoster); no toca el almacén ni el grupo de apps: el ojo viaja en el aviso.
@MainActor @Observable
final class AlertModel {
    var title = ""
    var body = ""
    var bank: BankID?
    var isIncome = false
    var merchant: String?
    /// Tienda, persona o sin saber (`AlertCounterparty`, viaja en el aviso). Un aviso de antes sin la clave: persona si
    /// lo dice `person`, tienda si lo dice `isShop`; si no, sin saber.
    var counterparty: AlertCounterparty = .unnamed
    /// Este mes en ese comercio (con este pago), si se sabe. Con el ojo cerrado no viaja el importe.
    var monthCount: Int?
    var monthCents: Int?
    /// Gastado hoy, si se sabe.
    var todaySpent: Int?
    /// true si hoy hubo gasto (aunque `todaySpent` se omitiera por ojo cerrado).
    var hasTodaySpent = false
    /// Total combinado cuando hay más de un banco con saldo (nil si el ojo estaba cerrado o solo hay un banco).
    var totalCents: Int?
    /// true si hay más de un banco con saldo (también con el ojo cerrado, para pintar la máscara sin cifras).
    var hasMultipleBalances = false
    /// Sube en cada aviso recibido para relanzar el montaje.
    var revision = 0
    /// El ojo de la app estaba cerrado al componer el aviso (lo dice la carga, o no trae cifra): sin importes ni el
    /// nombre del comercio (puede ser una persona).
    var hidden = false

    func receive(_ content: UNNotificationContent) {
        title = content.title
        body = content.body
        let info = content.userInfo
        bank = (info["bank"] as? String).flatMap(BankID.init(rawValue:))
        let rawAmount = info["amountCents"] as? Int
        isIncome = (info["isIncome"] as? Bool) ?? ((rawAmount ?? 0) > 0)
        let name = (info["merchant"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        merchant = name.isEmpty ? nil : name
        if let raw = info[AlertCounterparty.key] as? String, let kind = AlertCounterparty(rawValue: raw) {
            counterparty = kind
        } else if (info["person"] as? Bool) == true {
            counterparty = .person
        } else {
            counterparty = (info["isShop"] as? Bool) == true ? .shop : .unnamed
        }
        monthCount = info["monthCount"] as? Int
        monthCents = info["monthCents"] as? Int
        todaySpent = info["todaySpent"] as? Int
        hasTodaySpent = ((todaySpent ?? 0) > 0) || ((info["hasTodaySpent"] as? Bool) ?? false)
        let balances = info["balances"] as? [String: Int]
        let multiFromBalances = (balances?.count ?? 0) > 1
        hasMultipleBalances = multiFromBalances || ((info["hasMultipleBalances"] as? Bool) ?? false)
        if let explicitTotal = info["totalCents"] as? Int, hasMultipleBalances {
            totalCents = explicitTotal
        } else {
            totalCents = multiFromBalances ? balances?.values.reduce(0, +) : nil
        }
        hidden = SharedPrivacy.masks(payload: info[SharedPrivacy.key], shared: nil) || rawAmount == nil
        revision += 1
    }
}
#endif
