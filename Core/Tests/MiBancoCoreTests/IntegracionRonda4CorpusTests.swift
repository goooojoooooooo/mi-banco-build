import Foundation
import Testing
@testable import MiBancoCore

// Integración, ronda de arreglos 4: el corpus del lector de avisos. Todos los textos citados en las tres re-revisiones y
// en la decisión de la ronda 4, cada uno con su salida:
// - SE APUNTA (sentido, céntimos y comercio),
// - SIN LEER («por revisar»: nunca un movimiento y nunca tirado; con su cifra o, sin cifra, para el banco), o
// - SE IGNORA (sin rastro).
// Dos errores no se aceptan: apuntar un movimiento que no ocurrió (o con otra cifra) y tirar uno real sin rastro. La duda
// queda sin leer.

@Suite struct IntegracionRonda4CorpusTests {
    /// El comercio que se espera de un aviso apuntado.
    enum Merchant: Sendable, Equatable {
        case named(String)
        /// Sin comercio.
        case missing
    }

    enum Outcome: Sendable, Equatable {
        case record(MovementKind, Int, Merchant)
        /// Sin leer, con su cifra (`.unreadable`): queda «por revisar» y no pide nada al banco.
        case unreadable
        /// Sin leer y sin cifra (`.noAmount`): queda «por revisar» y pide a ese banco su estado.
        case noAmount
        case ignore
    }

    struct Notice: Sendable, CustomTestStringConvertible {
        let title: String?
        let body: String
        let outcome: Outcome
        var testDescription: String { (title.map { $0 + " | " } ?? "") + body }
    }

    private static func pay(_ body: String, _ cents: Int, _ merchant: String?, title: String? = nil) -> Notice {
        Notice(title: title, body: body, outcome: .record(.payment, cents, merchant.map { Merchant.named($0) } ?? Merchant.missing))
    }

    private static func income(_ body: String, _ cents: Int, _ merchant: String?, title: String? = nil) -> Notice {
        Notice(title: title, body: body, outcome: .record(.income, cents, merchant.map { Merchant.named($0) } ?? Merchant.missing))
    }

    /// Sin leer con su cifra.
    private static func unread(_ body: String, title: String? = nil) -> Notice {
        Notice(title: title, body: body, outcome: .unreadable)
    }

    /// Sin leer y sin cifra (para el banco).
    private static func unreadWithoutAmount(_ body: String, title: String? = nil) -> Notice {
        Notice(title: title, body: body, outcome: .noAmount)
    }

    private static func ignored(_ body: String, title: String? = nil) -> Notice {
        Notice(title: title, body: body, outcome: .ignore)
    }

    // MARK: Re-revisión 1

    static let firstReview: [Notice] = [
        pay("Has pagado 50 €… gana hasta 100 €", 5_000, nil),
        pay("Gana 50 €. Pago de 20 €", 2_000, nil),
        // «Compra de» se lee igual que un anuncio en imperativo: sin comercio detrás, queda sin leer.
        unread("Hasta 5 % de descuento. Compra de 30 €"),
        unread("Intereses 3,12 € al 2 %"),
        income("Pago de 1.500,00 € de nómina", 150_000, "nómina"),
        unread("Pago de Ana 20,00 €"),
        unread("Anulación del pago de 20 €"),
        ignored("Consigue 10 € en tu primera compra de 20 €"),
        ignored("Gana 5 € con cada pago con tarjeta de 20 € o más"),
        ignored("Haz tu compra de 50 € y gana 5 €"),
        ignored("Gana hasta 100 € en tu compra de un móvil"),
        ignored("Earn €5 when you have spent €50"),
        ignored("Activa el pago con tarjeta en tu móvil"),
        pay("Revolut: Gana 10 € — Pago de 20,00 € a Ana", 2_000, "Ana"),
    ]

    // MARK: Re-revisión 2

    static let secondReview: [Notice] = [
        ignored("Gana 5 € con cada pago con tarjeta de 20 €"),
        pay("Gana 10 € — Pago de 20,00 € a Ana", 2_000, "Ana"),
        pay("Revolut: Gana 10 € – Pago de 20,00 € a Ana", 2_000, "Ana"),
        pay("Pago con tarjeta de 12,50 € en Zara. Sin comisiones en el extranjero", 1_250, "Zara"),
        pay("Compra de 30,00 € en Amazon. Activa Revolut Pay para pagar más rápido", 3_000, "Amazon"),
        pay("Pago de 20,00 € a Ana. Invita a tus amigos y gana 50 €", 2_000, "Ana"),
        income("Pago de intereses de 3,12 € (2,25 % TAE)", 312, nil),
        pay("Has pagado 50 € y gana hasta 100 €", 5_000, nil),
        pay("Pago con tarjeta de 12,50 € en Zara y consigue un 5 % de descuento", 1_250, "Zara"),
        pay("Pago de 20 € a Ana", 2_000, "Ana"),
        income("Pago de 1.500 € de nómina", 150_000, "nómina"),
        income("Pago de nómina 1.500,00 €", 150_000, nil),
        pay("Pago de 12,00 € en Nomina Shop", 1_200, "Nomina Shop"),
        // NB1: pagos reales con una palabra de oferta en el comercio o una oferta unida detrás.
        pay("Pago de 20,00 € a Ana y consigue 5 €", 2_000, "Ana"),
        pay("Pago de 20,00 € con Bizum a Ana y gana 5 €", 2_000, "Ana"),
        pay("Pago de 25,00 € en Gana Fitness", 2_500, "Gana Fitness"),
        pay("Pago de 4,50 € en Cafetería Cuando Quieras", 450, "Cafetería Cuando Quieras"),
        pay("Compra con tarjeta de 12,50 € en Hasta Luego Bar", 1_250, "Hasta Luego Bar"),
        pay("Tu pago de 12,50 € en Get Fit", 1_250, "Get Fit"),
        pay("Paid €4.50 at Get Juice", 450, "Get Juice"),
        unread("€4.50 at Get Juice"),
        pay("Card payment of €12.50 at Win Win Pizza", 1_250, "Win Win Pizza"),
        pay("Payment of €9.99 to Up To Date", 999, nil),
        // NB2: rechazos y códigos con palabras de seguridad.
        unread("Pago de 20 € denegado. Si no reconoces este intento, bloquea la tarjeta"),
        unread("Payment of €20.00 declined. If this wasn't you, freeze your card"),
        unread("Pago de 20 € rechazado por fondos insuficientes. ¿No has sido tú? Llámanos"),
        unread("Hemos rechazado un pago de 20 €. Si no has sido tú llama"),
        unread("Código de verificación para tu compra de 20,00 €. Si no has sido tú, no lo compartas"),
        unread("Your code for €20.00 at Amazon is 123456. If this wasn't you, ignore"),
        // NB3: anuncios con la marca en un encabezado o con una oferta alrededor de una compra.
        ignored("Consigue: 10 € en tu próxima compra de 30 €"),
        ignored("¡Aprovecha! 10 € de descuento en tu próxima compra de 30 €"),
        ignored("Black Friday: 10 € en tu próxima compra de 50 €"),
        ignored("Oferta: 10 € de regalo en compras de 50 €"),
        unread("Compra de 50 € o más y te devolvemos 5 €"),
        ignored("Te devolvemos el 5 % de tus compras de más de 30 €"),
        unread("Tu compra de 50 € te da 5 € de vuelta"),
        // m4: «no autorizados» son palabras de seguridad, así que nunca se ignora.
        unread("Protege tus compras de pagos no autorizados por 2,99 € al mes"),
        unread("Has recibido 5 € de regalo si pagas antes del domingo"),
        unread("Has recibido un cupón de 5 €"),
        unread("Te han regalado 10 €: úsalos en tu próxima compra"),
        unread("Has ganado 10 € de bienvenida"),
        unread("Cashback de 2,00 € abonado"),
        unread("Bono de bienvenida de 10,00 € abonado"),
        unread("Trade Republic: Interés de 3,12 € abonado (2 % anual)"),
        income("Has recibido 2,00 € de cashback", 200, "cashback"),
        // Una frase de «ya pasó» que gobierna una cifra de 0: no cambia el saldo, así que se ignora.
        ignored("Pago con tarjeta: 0 € de comisión en el extranjero"),
        unread("Activa la protección contra pagos sospechosos por 2,99 €"),
        pay("Has pagado 1.234 € en Ikea", 123_400, "Ikea"),
        pay("Has pagado 1.234,50 € en Ikea. Saldo 3.000,00 €", 123_450, "Ikea"),
        income("Reembolso de 12,50 € en Zara. Gana 5 € invitando", 1_250, "Zara"),
        pay("Has pagado 12,50 € en Mercadona — gana hasta 5 € invitando", 1_250, "Mercadona"),
    ]

    // MARK: Re-revisión 3

    static let thirdReview: [Notice] = [
        // R1: el comercio con palabra de oferta en el título o delante de «:» (iba bien en la ronda 2 y se rompió en la 3).
        unread("25,00 €", title: "Gana Fitness"),
        unread("€4.50", title: "Get Juice"),
        unread("25,00 € · Tarjeta ••1234", title: "Gana Fitness"),
        unread("12,50 € con tu tarjeta", title: "Win Win Pizza"),
        unread("Gana Fitness\n-25,00 €", title: "Revolut"),
        pay("Gana Fitness: pago de 25,00 €", 2_500, nil),
        pay("Get Juice: Paid €4.50", 450, nil),
        unread("-€4.50 · Get Juice"),
        unread("Card payment €12.50 Get Juice"),
        pay("Paid €4.50", 450, "Get Juice", title: "Get Juice"),
        // R2: «compra de» + cifra + una oferta en su frase.
        unread("Compra de 30 € y gana 5 €"),
        unread("Compra de 30 € con tu tarjeta y gana 5 €"),
        unread("Compra de 50 € en Zara y llévate 10 €"),
        unread("Compra de 50 € en Zara y consigue 10 € de descuento"),
        pay("Pago de 50 € en Zara y gana 10 €", 5_000, "Zara"),
        pay("Compra de 30 € en Zara. Activa Revolut Pay", 3_000, "Zara"),
        // R3: otra moneda con una cifra en euros de la publicidad.
        unread("Has pagado 12,50 $ en Amazon. Gana 5 € invitando"),
        unread("Paid $10.00 at Amazon. Get €5 when you invite a friend"),
        pay("Has pagado 4,50 £ (5,20 €) en Get Juice", 520, "Get Juice"),
        // R4: fallos y anulaciones.
        unread("Tu pago de 12,50 € en Zara no se ha realizado"),
        unread("Your payment of €12.50 at Zara was not completed"),
        unread("Pago de 12,50 € en Zara cancelado"),
        unread("Pago de 12,50 € en Zara anulado"),
        unread("Payment of €12.50 at Zara reverted"),
        unread("Tu pago de 12,50 € en Zara no ha podido completarse. Si no reconoces este intento llámanos"),
        // R5: verificaciones y claves.
        ignored("Use 123456 to verify your €20.00 payment at Amazon"),
        ignored("Verifica el pago de 20,00 € en Amazon en la app"),
        unread("Tap to verify payment of €20.00 at Amazon"),
        ignored("123456 es tu clave para la compra de 20,00 € en Amazon"),
        ignored("Tu PIN para la compra de 20,00 € en Amazon: 1234"),
        ignored("3D Secure: compra de 20,00 € en Amazon"),
        // m1: el comercio que empieza por un artículo.
        pay("Has pagado 12,00 € en La Primera Taberna", 1_200, "La Primera Taberna"),
        pay("Paid €3.50 at The Gift Shop", 350, "The Gift Shop"),
        pay("Has pagado 12,00 € en El Regalo", 1_200, "El Regalo"),
        pay("Has pagado 12,50 € en la tienda Get Fit", 1_250, "la tienda Get Fit"),
        // m2: quien paga un ingreso, tras « de » / « from ».
        income("Received €20.00 from Get Fit Ltd", 2_000, nil),
        income("Has recibido 20 € de Win Ltd", 2_000, "Win Ltd"),
        income("Has recibido una transferencia de 1.500,00 € de Nómina Gana SL", 150_000, "Nómina Gana SL"),
        income("Reembolso de 12,50 € de Get Juice", 1_250, "Get Juice"),
        // m3 y m4.
        unread("Tu pago de 20 EUR ha sido rechazado. Si no reconoces este intento llámanos"),
        unreadWithoutAmount("Hemos detectado un intento no autorizado en tu cuenta"),
        // m5 y m6.
        unread("Has recibido una oferta: 10 € en Zara"),
        unread("Ingreso de 10 € gratis al invitar a un amigo"),
        unread("Pago de 25,00 € en Gana Fitness, consigue 5 € invitando"),
        unread("Has pagado 12,50 € en Zara (primera compra)"),
        // Lo que ya iba bien.
        pay("Has pagado 25,00 € en Gana Fitness", 2_500, "Gana Fitness"),
        pay("Paid €8.00 at Win Bar", 800, "Win Bar"),
        pay("Paid €20.00 at Bonus Track", 2_000, "Bonus Track"),
        pay("Paid €6.00 at Promo Shop", 600, "Promo Shop"),
        pay("Paid €6.00 at Next", 600, "Next"),
        pay("Pago con tarjeta de 9,00 € en Café Hasta Luego", 900, "Café Hasta Luego"),
        pay("Has pagado 25,00 € en GANA FITNESS", 2_500, "GANA FITNESS"),
        pay("Paid €12.50 at Zara and get 1% cashback", 1_250, "Zara"),
        pay("Has pagado 12,50 €. Recibe un 1 % de cashback", 1_250, "cashback"),
        pay("Has pagado 4,50 € en Zara", 450, "Zara", title: "Gana 5 €"),
        ignored("Te regalamos 5 €"),
        ignored("Consigue: 10 €"),
        ignored("Paga 0 € de comisión"),
        ignored("Obtén 10 € en tu próxima compra"),
        // La única marca va DETRÁS de la cifra: la cifra no está dentro de una oferta, así que no se ignora.
        unread("Revolut Metal 15,99 € al mes"),
        ignored("Black Friday: hasta 50 € de descuento"),
        unread("Has ganado 10 €"),
        unread("You've earned €10"),
        income("Devolución de 12,50 € en Gana Fitness", 1_250, "Gana Fitness"),
        income("Ana te ha enviado 20 € y gana 5 € invitando", 2_000, "Ana"),
        income("Has recibido 20,00 € de Ana. Invita a tus amigos y gana 50 €", 2_000, "Ana"),
        // Una cifra de 0 tras una frase de «ya pasó» (una verificación de tarjeta): nunca un movimiento; se ignora.
        ignored("Has pagado 0,00 € en Zara"),
        ignored("Paid €0.00 at Apple"),
        ignored("You paid €0 in fees this month"),
        ignored("Pago de 0,00 € en Apple (verificación de tarjeta)"),
        pay("Has pagado 20 € en Zara. Si no reconoces este pago, bloquea tu tarjeta", 2_000, "Zara"),
    ]

    // MARK: La decisión de la ronda 4

    static let ruling: [Notice] = [
        unread("Has recibido una oferta: 10 €"),
        unread("Ingreso de 10 € gratis al invitar"),
        pay("Has pagado 25 € en Zara y has ganado 2 €", 2_500, "Zara y has ganado 2 €"),
        pay("Compra de 12,50 € en Mercadona con tu tarjeta", 1_250, "Mercadona con tu tarjeta"),
        ignored("Gana 5 €"),
        // Una oferta escrita justo tras « en »: sigue en duda, nunca un pago.
        unread("Black Friday: 10 € en Zara con cada compra"),
        // Una negación en la frase de la cifra impide apuntarla.
        unread("Si no reconoces este pago de 20,00 €, llama al banco"),
        pay("¿No has sido tú? Pago de 20,00 € en Tienda Sol", 2_000, "Tienda Sol"),
        unread("Operación no reconocida de 20,00 €"),
        ignored("Pago de 20 € denegado"),
        ignored("Tu código es 123456"),
    ]

    // MARK: La salida segura por defecto (casos propios de la ronda 4)

    static let safeDefaults: [Notice] = [
        // Una petición o una palabra de código: el nombre del comercio tras « en » no cuenta; el título puede ser el
        // comercio; y un pago hecho con una petición en otra frase nunca se tira.
        pay("Has pagado 4,20 €", 420, "Code Café", title: "Code Café"),
        pay("Has pagado 12,00 € en Code Café", 1_200, "Code Café"),
        unread("Has pagado 12 € en Zara. Verifica tu saldo en la app"),
        ignored("Compra de 20,00 € en Amazon", title: "Confirma tu compra"),
        ignored("Pago de 20,00 € en Amazon pendiente de verificar"),
        unread("12,50 €", title: "Clave de Sol"),
        pay("Has pagado 12 € en Zara. Usa Revolut Pay", 1_200, "Zara"),
        // Un verbo de «ya pasó» que gobierna una cifra nunca se ignora, aunque vaya tras una oferta.
        unread("Gana 5 € y has pagado 12,50 € en Zara"),
        // Una palabra de oferta que es parte de un nombre no hace de la cifra una oferta: no se tira.
        unread("Get Juice €4.50"),
        unread("Gana Fitness: 25,00 €"),
        unread("Te hemos regalado 5 €"),
        // Tras el comercio, lo que va en minúscula sí se mira.
        unread("Compra de 50 € en Zara con cada pago"),
        unread("Received €10 as a gift"),
        unread("Has pagado 10 € menos gracias a tu cupón"),
        pay("Has pagado 25 € en Zara y has conseguido 2 € de descuento", 2_500, "Zara"),
        // Intentos, anulaciones y negaciones fuera de la frase de la cifra.
        unread("Intento de pago de 20 € en Zara. Si no reconoces este intento llámanos"),
        unread("Pago de 12,50 € en Zara", title: "Pago anulado"),
        unread("No se ha podido completar. Pago de 12,50 € en Zara"),
        // Otra moneda: vale la conversión en euros de la frase del pago, nunca otra cifra.
        pay("Has pagado 4,50 £ (5,20 €) en Zara. Gana 5 € invitando", 520, "Zara"),
        unread("Paid $10.00 at Amazon. Fee €0.50"),
        // La cifra 0: solo cuenta la cifra gobernada. Con una cifra real gobernada se apunta la real; una cifra de 0 que
        // nadie gobierna, o con palabras de seguridad o con otra cifra suelta, queda sin leer.
        pay("Has pagado 12,50 € en Zara. 0,00 € de comisión", 1_250, "Zara"),
        pay("0,00 € de comisión. Has pagado 12,50 € en Zara", 1_250, "Zara"),
        unread("Comisión: 0,00 €"),
        unread("Has pagado 0,00 € en Zara. Si no reconoces este pago, bloquea tu tarjeta"),
        unread("Has pagado 0,00 € en Apple. Comisión de 1,50 €"),
    ]

    // MARK: Ronda 5 (re-revisión 4 y la decisión de la ronda 5)

    static let fifthReview: [Notice] = [
        // N1: una palabra de petición fuera de un marco de petición no es señal.
        pay("Compra con tarjeta en PIN UP por 12,50 €", 1_250, nil),
        pay("Compra con tarjeta en LA CLAVE por 12,50 €", 1_250, nil),
        pay("Compra con tarjeta en ITV VERIFICACIONES por 45,00 €", 4_500, nil),
        pay("PAGO CON TARJETA DE 12,50 EUR EN PIN UP", 1_250, "PIN UP"),
        pay("PAGO CON TARJETA DE 12,50 EUR EN VERIFICACIONES ITV", 1_250, "VERIFICACIONES ITV"),
        pay("Pago con tarjeta en La Clave: 12,50 €", 1_250, nil),
        pay("Pin Up: Pago con tarjeta 12,50 €", 1_250, nil),
        unread("Tarjeta ••1234: 12,50 € en Pin Up"),
        unread("€12.50 at Verified Coffee"),
        unread("Verify Ltd 12,50 €"),
        pay("Compra con PIN de 12,50 € en Zara", 1_250, "Zara"),
        pay("Pago con tarjeta y PIN: 12,50 € en Zara", 1_250, "Zara"),
        pay("Compra de 12,50 € en Zara verificada con 3D Secure", 1_250, "Zara verificada con 3D Secure"),
        pay("Card payment of €12.50 at Zara verified with Face ID", 1_250, "Zara verified with Face ID"),
        unread("Pago verificado de 12,50 € en Zara"),
        pay("Has pagado 12,50 € en Zara con Apple Pay verificado", 1_250, "Zara con Apple Pay verificado"),
        pay("Compra en DRESS CODE por 12,50 €", 1_250, nil),
        pay("Card payment €12.50 Dress Code", 1_250, nil),
        unread("12,50 €", title: "Dress Code"),
        unread("12,50 €", title: "Code Café"),
        unread("12,50 €", title: "Verify Ltd"),
        pay("Has pagado 12,50 €", 1_250, "Verify Ltd", title: "Verify Ltd"),
        pay("Has pagado 12,50 €", 1_250, "Pin Up", title: "Pin Up"),
        unread("Has pagado 12,50 €", title: "Clave de Sol"),
        unread("Clave de Sol 12,50 €"),
        // Marcos de petición: siguen sin ser un movimiento.
        ignored("Aprueba el pago de 20,00 € en Amazon"),
        ignored("Approve payment of €20.00 at Amazon"),
        ignored("Verify your payment of €20.00 at Amazon"),
        ignored("Payment of €20.00 to Amazon", title: "Confirm Payment"),
        ignored("Código: 482913"),
        ignored("Tu código para pagar 20,00 € en Amazon es 482913"),
        unread("Pulsa para confirmar la compra de 20,00 € en Amazon"),
        ignored("Pending verification"),
        // Mayúsculas solo en texto mixto.
        pay("has pagado 12,50 € en mercadona", 1_250, "mercadona"),
        pay("PAGO DE 12,50 EUR EN MERCADONA", 1_250, "MERCADONA"),
        pay("HAS PAGADO 12,50 € EN GET FIT", 1_250, "GET FIT"),
        pay("has pagado 30 € en el black friday outlet", 3_000, "el black friday outlet"),
        pay("Has pagado 30 € en El Black Friday Outlet", 3_000, "El Black Friday Outlet"),
        pay("PAID €5.50 AT POPHAMS BAKERY", 550, "POPHAMS BAKERY"),
        pay("paid €5.50 at pophams bakery", 550, "pophams bakery"),
        pay("HAS PAGADO 12,50 €", 1_250, "MERCADONA", title: "MERCADONA"),
        pay("COMPRA CON TARJETA DE 25,00 EUR EN GANA FITNESS", 2_500, "GANA FITNESS"),
        pay("compra con tarjeta de 25,00 € en gana fitness", 2_500, "gana fitness"),
        income("HAS RECIBIDO 35,00 € DE ANA", 3_500, "ANA"),
        income("has recibido 35,00 € de ana", 3_500, "ana"),
        pay("CARD PAYMENT OF €12.50 AT WIN WIN PIZZA", 1_250, "WIN WIN PIZZA"),
        pay("card payment of €12.50 at win win pizza", 1_250, "win win pizza"),
        ignored("GANA 5 € CON CADA PAGO CON TARJETA DE 20 €"),
        ignored("gana 5 € con cada pago con tarjeta de 20 €"),
        pay("GANA FITNESS: PAGO DE 25,00 €", 2_500, nil),
        // N2: una etiqueta que es solo una marca.
        unread("Consigue: reembolso de 10 € en Zara"),
        unread("Consigue: reembolso de 10 € en Zara al pagar con Revolut"),
        unread("Get: refund of €10 at Zara"),
        unread("Gana: pago de 5 € a tu amigo"),
        unread("Oferta: reembolso de 10 € en Zara"),
        unread("Black Friday: compra de 50 € en Zara"),
        ignored("Gana: 5 € con cada compra"),
        // N4: avisos que no son un movimiento hecho.
        unread("Recordatorio: pago de 9,99 € a Netflix mañana"),
        unread("Upcoming payment of €9.99 to Netflix"),
        unread("Cargo previsto de 9,99 € el 5/12"),
        unread("Tu límite de compra es de 500,00 €"),
        unread("Payment of €20.00 at Zara was unsuccessful"),
        unread("Payment of €20.00 at Zara was refused"),
        unread("Pago de 20 € en Zara sin éxito"),
        unread("Pago con tarjeta de 20,00 € en Zara devuelto"),
        unread("Se cobrará 9,99 € de Netflix el lunes"),
        unread("Tu recibo de 45,00 € vence el viernes"),
        unread("Your payment of €9.99 to Netflix is scheduled for Monday"),
        unread("You will be charged €9.99 for Netflix"),
        unread("Payment of €45.00 is due on Friday"),
        unread("Reminder: payment of €9.99 to Netflix"),
        unread("Your spending limit is €500.00"),
        unread("Card payment of €20.00 at Zara returned"),
        income("Payment of €20.00 at Zara refunded", 2_000, "Zara refunded"),
        unread("Pago de 20,00 € en Zara reembolsado"),
        income("Te han devuelto 5 € de tu pago", 500, "tu pago"),
        pay("Has pagado 5,00 € en Mañana Café", 500, "Mañana Café"),
        pay("Paid €5.00 at Limit Bar", 500, "Limit Bar"),
        unread("Has pagado 12,50 € en Zara. Mañana gana el doble"),
        // Volumen: negación y anulación solo en la frase de la cifra.
        pay("Has pagado 12 € en Zara. Saldo no disponible: 3 €", 1_200, "Zara"),
        pay("Has pagado 12 € en Zara\nSaldo no disponible: 3 €", 1_200, "Zara"),
        pay("Has pagado 12,50 € en Zara. No se aplican comisiones", 1_250, "Zara"),
        pay("Paid €12.50 at Zara. No fees applied", 1_250, "Zara"),
        pay("Paid €12.50 at Zara with card no. 1234", 1_250, "Zara with card no"),
        pay("Paid €12.50 at Zara. Not you? Freeze your card", 1_250, "Zara"),
        pay("Paid €12.50 at Zara. Didn't make this? Freeze your card", 1_250, "Zara"),
        pay("Paid €12.50 at Zara. Don't recognise this payment? Freeze your card", 1_250, "Zara"),
        pay("Paid €12.50 at Zara. If you didn't make this payment, freeze your card", 1_250, "Zara"),
        pay("Has pagado 20 € en Zara. Si no reconoces este pago, cancela tu tarjeta", 2_000, "Zara"),
        pay("Paid €20 at Zara. If this wasn't you, cancel your card", 2_000, "Zara"),
        pay("Has pagado 20 € en Zara. Puedes anular la operación en la app", 2_000, "Zara"),
        pay("Has pagado 20 € en Zara. ¿No has sido tú? Bloquea la tarjeta", 2_000, "Zara"),
        unread("Si no reconoces este pago de 20,00 €, bloquea tu tarjeta"),
        pay("Has pagado 12,50 € en Oferta Total", 1_250, "Oferta Total"),
        // Cero.
        pay("Has pagado 12,50 € en Zara. 0,00 € de comisión. Gana 5 €", 1_250, "Zara"),
        pay("0,00 € de comisión. Has pagado 12,50 € en Zara. Gana 5 €", 1_250, "Zara"),
        unread("Pago con tarjeta en el extranjero: 0,00 € de comisión\nGana Fitness · 25,00 €"),
        // Menores aceptados como están (m-a, m-b, m-c) y miscelánea.
        pay("Pago de 30 € en Zara te da 5 €", 3_000, "Zara te da 5 €"),
        pay("Payment of €30 at Zara earns you €5", 3_000, "Zara earns you €5"),
        pay("Payment of €30 at Zara gets you €5", 3_000, "Zara gets you €5"),
        income("Has recibido 10 € de Regalo", 1_000, "Regalo"),
        income("Reembolso de 5 € en Every Partner Store", 500, "Every Partner Store"),
        pay("Compra de 50 € en Zara Gana 10 €", 5_000, "Zara Gana 10 €"),
        pay("Compra de 50 € en Zara. Gana 10 €", 5_000, "Zara"),
        unread("Compra de 50 € en Zara, gana 10 €"),
        income("Bizum recibido: 20,00 € de Ana. Invita y gana", 2_000, "Ana"),
        income("Transferencia recibida de 1.500,00 € de EMPRESA SL. Consigue 5 €", 150_000, "EMPRESA SL"),
        income("Ana te ha enviado 20,00 €. Invita y gana 5 €", 2_000, "Ana"),
        unread("Pago de 20 € a Ana cancelado"),
        pay("Pago pendiente de 20 € en Zara. Gana 5 €", 2_000, "Zara"),
        unread("Has pagado 10,00 USD en Amazon. Cargo: 9,20 €"),
        unread("Paid $10.00 at Amazon (€9.20). Get €5 when you invite a friend"),
    ]

    static let corpus: [Notice] = firstReview + secondReview + thirdReview + ruling + safeDefaults + fifthReview

    private static let noon = Date(timeIntervalSinceReferenceDate: 1_800_000_000)

    @Test func theCorpusHasNoRepeatedNotice() {
        #expect(Set(Self.corpus.map(\.testDescription)).count == Self.corpus.count)
    }

    @Test(arguments: IntegracionRonda4CorpusTests.corpus)
    func theReaderGivesTheExpectedOutcome(_ notice: Notice) {
        let result = parseNotification(bank: .rev, title: notice.title, subtitle: nil, body: notice.body)
        switch notice.outcome {
        case .record(let kind, let cents, let merchant):
            guard case .movement(let m) = result else {
                Issue.record("debía apuntarse: \(notice.testDescription)")
                return
            }
            #expect(m.kind == kind, "\(notice.testDescription)")
            #expect(m.amountCents == cents, "\(notice.testDescription)")
            switch merchant {
            case .named(let name): #expect(m.merchant == name, "\(notice.testDescription)")
            case .missing: #expect(m.merchant == nil, "\(notice.testDescription)")
            }
        case .unreadable:
            #expect(result == .unreadable, "debía quedar sin leer con su cifra: \(notice.testDescription)")
        case .noAmount:
            #expect(result == .noAmount, "debía quedar sin leer y sin cifra: \(notice.testDescription)")
        case .ignore:
            #expect(result == .ignore, "debía ignorarse: \(notice.testDescription)")
        }
    }

    @Test(arguments: IntegracionRonda4CorpusTests.corpus)
    func theLedgerKeepsTheSameOutcome(_ notice: Notice) {
        var ledger = Ledger()
        let outcome = ledger.ingest(.notification(bank: .rev, title: notice.title, subtitle: nil, body: notice.body), now: Self.noon)
        switch notice.outcome {
        case .record(let kind, let cents, _):
            guard case .stored(let movement) = outcome else {
                Issue.record("debía guardarse un movimiento: \(notice.testDescription)")
                return
            }
            #expect(movement.kind == kind, "\(notice.testDescription)")
            #expect(abs(movement.amountCents) == cents, "\(notice.testDescription)")
            #expect(ledger.state.unread.isEmpty, "\(notice.testDescription)")
        case .unreadable, .noAmount:
            let expected: IngestOutcome = notice.outcome == .noAmount ? .unreadWithoutAmount(bank: .rev) : .unread
            #expect(outcome == expected, "\(notice.testDescription)")
            #expect(ledger.state.unread.count == 1, "\(notice.testDescription)")
            #expect(ledger.state.movements.isEmpty, "\(notice.testDescription)")
        case .ignore:
            #expect(outcome == .ignored, "\(notice.testDescription)")
            #expect(ledger.state.unread.isEmpty, "\(notice.testDescription)")
            #expect(ledger.state.movements.isEmpty, "\(notice.testDescription)")
        }
    }

    // m3: el patrón de importes también lee «EUR» en el texto ya pasado a minúsculas, así que el aviso queda sin leer con
    // su cifra (no como un aviso sin importe, que pide una consulta al banco).
    @Test func aDeclinedNoticeWithSecurityWordingKeepsItsFigure() {
        let text = "Tu pago de 20 EUR ha sido rechazado. Si no reconoces este intento llámanos"
        #expect(parseNotification(bank: .rev, title: nil, subtitle: nil, body: text) == .unreadable)
    }

    // m4: un aviso de seguridad sin cifra queda sin leer para ese banco, nunca tirado.
    @Test func anUnauthorisedAttemptWithoutAFigureIsKeptForTheBank() {
        let text = "Hemos detectado un intento no autorizado en tu cuenta"
        #expect(parseNotification(bank: .rev, title: nil, subtitle: nil, body: text) == .noAmount)
        #expect(textSaysMoneyMoved(text))
        var ledger = Ledger()
        let pass = ledger.passQuickNotice(text, bank: .rev, now: Self.noon)
        #expect(pass.outcome == .unreadWithoutAmount(bank: .rev))
        #expect(ledger.state.unread.count == 1)
    }

    // Un anuncio claro tampoco cuenta como «dinero movido» para los avisos sin banco.
    @Test(arguments: ["Gana 5 €", "Te regalamos 5 €", "Consigue: 10 €", "Obtén 10 € en tu próxima compra"])
    func aClearAdvertisementDoesNotSayMoneyMoved(text: String) {
        #expect(!textSaysMoneyMoved(text), "\(text)")
    }
}
