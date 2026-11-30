import Foundation
import Testing
@testable import MiBancoCore

private struct Row {
    let title: String
    let instruction: String
    let tap: String
    let help: String
    let part: Int
}

private func steps(_ track: GuideTrack) -> [Row] {
    guideSteps(for: track).map { Row(title: $0.title, instruction: $0.instruction, tap: $0.tapTarget, help: $0.help, part: $0.part) }
}

private let tail = "Si tu pantalla se ve distinta, toca la opción con el nombre más parecido. Si no hay ninguna, no sigas. Puedes borrar la automatización en Atajos y empezar de nuevo cuando quieras."

private func row(_ part: Int, _ title: String, _ instruction: String, _ tap: String, _ help: String) -> Row {
    Row(title: title, instruction: instruction, tap: tap, help: "\(help) \(tail)", part: part)
}

private let helpType = "Si no aparece nada, comprueba que lo has escrito sin errores."
private let helpAction = "Si no aparece, borra lo que has escrito y escríbelo otra vez."
private let list = "No hay que escribir nada: es una lista."
private let atBottom = "Si no está abajo, mira arriba a la derecha."

private func openRows(trigger: String, triggerHelp: String, triggerLine: String) -> [Row] {
    [
        row(1, "Abre Atajos", "Toca el botón de abajo: se abre la app Atajos.", "Abrir Atajos",
            "Si no tienes Atajos, descárgala gratis del App Store: es de Apple."),
        row(1, "Ve a Automatización", "Abajo, toca «Automatización».", "Automatización",
            "Si no ves la barra de abajo, toca la flecha de arriba a la izquierda hasta que aparezca."),
        row(1, "Crea una nueva", "Toca «+» arriba a la derecha.", "+", "Si nunca has creado ninguna, el botón dice «Nueva automatización»."),
        row(1, "Busca «\(trigger)»", "Escribe «\(trigger)» en el buscador.", trigger,
            "El buscador está arriba, con una lupa. Escribe solo esa palabra."),
        row(1, "Elige «\(trigger)»", triggerLine, trigger, triggerHelp),
    ]
}

private let runRows: [Row] = [
    row(2, "Que vaya sola", "Marca «Ejecutar inmediatamente».", "Ejecutar inmediatamente",
        "Si no lo marcas, el iPhone te preguntará cada vez."),
    row(2, "Sin avisos de Atajos", "Apaga «Notificar al ejecutar»: el interruptor debe quedar gris. Si ya está gris, no lo toques.",
        "Notificar al ejecutar", "Así Atajos no te enseña un aviso cada vez que funciona."),
    row(2, "Sigue", "Toca «Siguiente».", "Siguiente", atBottom),
]

private func actionRows(_ action: String) -> [Row] {
    [
        row(3, "Empieza en blanco", "Toca «Nueva automatización en blanco».", "Nueva automatización en blanco",
            "Si ves sugerencias, búscala entre ellas: puede estar arriba o abajo del todo."),
        row(3, "Añade una acción", "Toca «Añadir acción».", "Añadir acción", "Es el botón con un más, en el centro."),
        row(3, "Busca Onyx", "Toca el buscador de arriba.", "Buscar", "La lupa está arriba, debajo del título."),
        row(3, "Escribe Onyx", "Escribe «Onyx» en el buscador.", "Onyx", helpType),
        row(3, "Elige la acción", "Toca «\(action)».", action, helpAction),
        row(4, "Elige el banco", "Toca «Banco».", "Banco", list),
    ]
}

private func fieldRow(_ name: String, _ chip: String, intro: String?) -> Row {
    row(4, "Rellena «\(name)»",
        "\(intro.map { $0 + " " } ?? "")Toca «\(name)». Abajo verás una ficha llamada «\(chip)»: tócala y luego elige «\(name)».", chip,
        "Si solo ves «Entrada de atajo», tócala y busca «\(name)» dentro.")
}

private func bankSteps(_ bank: String, other: String) -> [Row] {
    [
        row(1, "Crea una automatización",
            "Abre «Atajos», ve a «Automatización», toca «+» y elige «Notificación».",
            "Notificación",
            "Usa el botón «Abrir Atajos» de abajo. Si no tienes Atajos, descárgala gratis del App Store: es de Apple. Si nunca has creado ninguna automatización, el botón dice «Nueva automatización»."),
        row(1, "Elige \(bank)",
            "Toca «Aplicación», elige «\(bank)» en la lista y confirma con «OK».",
            bank,
            "Si «\(bank)» no sale, abre la app de \(bank) una vez y vuelve a Atajos. Deja los demás filtros en blanco para no perder ningún pago."),
        row(2, "Que vaya sola",
            "Marca «Ejecutar inmediatamente», apaga «Notificar al ejecutar» si sale y toca «Siguiente».",
            "Ejecutar inmediatamente",
            "Así funciona sola sin preguntarte ni enseñarte un aviso de Atajos cada vez. Si «Notificar al ejecutar» no aparece o ya está gris, sigue sin tocarlo."),
        row(3, "Elige «Pasar aviso a Onyx»",
            "Toca «Nueva automatización en blanco», busca «Onyx» y toca «Pasar aviso a Onyx».",
            "Pasar aviso a Onyx",
            "Si ves sugerencias antes del buscador, toca primero «Nueva automatización en blanco» y luego «Añadir acción». Si no aparece «Pasar aviso a Onyx», comprueba que has escrito «Onyx» sin errores."),
        row(4, "Pasa «Entrada de atajo»",
            "Toca «Notificación» y elige «Entrada de atajo» en la barra que sale abajo.",
            "Entrada de atajo",
            "Es la ficha que lleva el aviso entero. Si no la ves, toca «Notificación» otra vez y desliza la barra hacia un lado."),
        row(4, "Elige \(bank) y guarda",
            "En «Banco», toca «Detectar» y elige «\(bank)». Luego toca «OK» arriba a la derecha para guardar.",
            bank,
            "Haz una automatización para cada banco: para \(other), repite esta guía eligiendo «\(other)». Si prefieres añadir \(other) a esta misma automatización con «+», deja «Banco» en «Detectar»: Onyx intentará saber el banco por el texto del aviso. Si ya tenías una automatización con varios bancos, deja «Banco» en «Detectar» o haz una para cada banco. Para saber si funciona, mira «Últimos avisos» en esta pantalla después del próximo aviso."),
    ]
}

private func applePaySteps(_ bank: String, bankLine: String) -> [Row] {
    openRows(trigger: "Transacción", triggerHelp: "Tiene el icono de Cartera.",
             triggerLine: "Toca «Transacción» en la lista (es la de Cartera).")
        + [
            row(1, "Tu tarjeta de \(bank)", "Marca la tarjeta de «\(bank)».", bank,
                "La reconocerás por el nombre o por los últimos números. Si tienes dos tarjetas de «\(bank)», marca las dos. Si alguna otra aparece marcada, tócala para quitarle la marca. Si no tienes tarjeta de «\(bank)» en Cartera, sáltate esta guía."),
            row(1, "Sigue", "Toca «Siguiente».", "Siguiente", atBottom),
        ]
        + runRows + actionRows("Registrar pago con Cartera")
        + [
            row(4, "Elige \(bank)", bankLine, bank, list),
            fieldRow("Importe", "Transacción", intro: "Aquí eliges de qué parte del pago sale cada dato."),
            fieldRow("Comercio", "Transacción", intro: nil),
            row(4, "Listo",
                "Toca «OK» arriba a la derecha. Para saber si funciona, mira la lista de guías después de tu próximo pago con Apple Pay de \(bank).",
                "OK", "Para otro banco, repite su guía de Apple Pay."),
        ]
}

private let applePayExpected: [(GuideTrack, [Row])] = [
    (.walletImagin, applePaySteps("imagin", bankLine: "Toca «imagin» en la lista.")),
    (.walletRevolut, applePaySteps("Revolut", bankLine: "Toca «Revolut» en la lista: esta automatización es solo de sus tarjetas.")),
    (.walletTradeRepublic, applePaySteps("Trade Republic",
                                         bankLine: "Toca «Trade Republic» en la lista: esta automatización es solo de sus tarjetas.")),
]

private let utc: Calendar = {
    var c = Calendar(identifier: .gregorian)
    c.timeZone = TimeZone(identifier: "UTC")!
    return c
}()

/// Lo que va entre «» en un texto.
private func quoted(_ text: String) -> [String] {
    var out: [String] = []
    var current: String?
    for ch in text {
        if ch == "«" { current = "" } else if ch == "»" {
            if let c = current { out.append(c) }
            current = nil
        } else if current != nil { current?.append(ch) }
    }
    return out
}

/// Cuántas acciones «en la pantalla» pide un texto: se cuentan por la raíz del verbo, con las formas con pronombre
/// («tócala», «márcala», «escríbelo», «elígelo»). «Mira» no es una acción en la pantalla; «no lo toques» tampoco pide nada.
/// Lo que va entre «» es el nombre de algo en la pantalla («Añadir acción»), no un verbo, y «buscador» es un nombre.
private func actionCount(_ text: String) -> Int {
    let stems = ["toc", "tóc", "marc", "márc", "escrib", "escríb", "elig", "elíg", "elij", "puls", "baj", "desliz",
                 "abr", "ábr", "vuelv", "quit", "quít", "apag", "apág", "activ", "actív", "desactiv", "desactív",
                 "busc", "búsc", "selecc", "añad", "añád", "borr", "bórr", "pon", "entr", "éntr", "peg", "pég", "mant",
                 "arrastr", "arrástr", "desplaz", "despláz"]
    let nouns = ["buscador"]
    var unquoted = ""
    var inside = false
    for ch in text {
        if ch == "«" { inside = true } else if ch == "»" { inside = false; unquoted.append(" ") } else if !inside { unquoted.append(ch) }
    }
    let words = unquoted.lowercased().replacingOccurrences(of: "no lo toques", with: "")
        .components(separatedBy: CharacterSet.letters.inverted).filter { !$0.isEmpty }
    return words.filter { word in !nouns.contains { word.hasPrefix($0) } && stems.contains { word.hasPrefix($0) } }.count
}

/// Lo que queda de la instrucción de un paso de datos al quitar su frase permitida (y la explicación del primero).
private func fieldRemainder(_ instruction: String, name: String, chip: String) -> String {
    var rest = instruction
    for intro in ["Aquí eliges de qué parte del aviso sale cada dato.", "Aquí eliges de qué parte del pago sale cada dato."] {
        rest = rest.replacingOccurrences(of: intro, with: "")
    }
    rest = rest.replacingOccurrences(
        of: "Toca «\(name)». Abajo verás una ficha llamada «\(chip)»: tócala y luego elige «\(name)».", with: "")
    return rest.trimmingCharacters(in: .whitespaces)
}

private func sightingState(_ track: GuideTrack, first: Date, last: Date) -> LedgerState {
    LedgerState(guideSightings: [track.rawValue: GuideSighting(first: first, last: last)])
}

private let day: TimeInterval = 86_400
/// Un mediodía UTC, para que contar días no dependa de la hora.
private let t0 = Date(timeIntervalSince1970: 1_800_000_000 - 1_800_000_000.truncatingRemainder(dividingBy: day) + day / 2)

@Suite struct SetupGuideTests {
    private func compare(_ got: [Row], _ expected: [Row]) {
        #expect(got.count == expected.count)
        for (a, b) in zip(got, expected) {
            #expect(a.title == b.title)
            #expect(a.instruction == b.instruction)
            #expect(a.tap == b.tap)
            #expect(a.help == b.help)
            #expect(a.part == b.part)
        }
    }

    @Test func pasosDeLasGuiasDeAvisos() {
        let expectedIllustrations: [GuideIllustration] = [
            .quickTrigger, .appPicker, .quickRun, .quickAction, .quickNoticeInput, .quickDone,
        ]
        for (track, bank, other) in [
            (GuideTrack.revolut, "Revolut", "Trade Republic"),
            (.tradeRepublic, "Trade Republic", "Revolut"),
        ] {
            let full = guideSteps(for: track)
            #expect(full.count == 6)
            #expect(full.map(\.illustration) == expectedIllustrations)
            compare(steps(track), bankSteps(bank, other: other))
        }
    }

    @Test func pasosDeApplePayUnoPorBanco() {
        #expect(GuideTrack.allCases.filter(\.isApplePay).count == 3)
        for (track, expected) in applePayExpected {
            #expect(steps(track).count == 20)
            compare(steps(track), expected)
        }
        #expect(Set(GuideTrack.allCases.flatMap { guideSteps(for: $0).map(\.id) }).count == 6 * 2 + 20 * 3)
    }

    @Test func applePayMarcaLaTarjetaDeSuBanco() {
        for track in GuideTrack.allCases where track.isApplePay {
            let cards = guideSteps(for: track)[5]
            #expect(cards.instruction == "Marca la tarjeta de «\(track.bankName)».")
            #expect(cards.help.contains("Si alguna otra aparece marcada, tócala para quitarle la marca."))
            #expect(!cards.instruction.contains("todas") && !cards.help.contains("todas"))
            #expect(cards.illustration == .walletCards)
            // El paso del banco nombra el banco; el de imagin repite que solo funciona por Apple Pay.
            let pick = guideSteps(for: track)[16]
            #expect(pick.instruction.contains("«\(track.bankName)»"))
            #expect(!pick.instruction.contains("Apple Pay"))
        }
        #expect(GuideTrack.walletImagin.title == "Apple Pay de imagin")
    }

    @Test func cadaPasoUnaSolaAccion() {
        let forbidden = ["y después", "y tócala", "Quita la marca"]
        for track in GuideTrack.allCases {
            for step in guideSteps(for: track) where step.tapTarget != "Abrir Atajos" {
                for text in forbidden { #expect(!step.instruction.contains(text), "\(step.id): \(step.instruction)") }
                // Las guías de Apple Pay (20 pasos) mantienen un solo toque por pantalla; las de avisos rápidos (6 pasos)
                // agrupan cada pantalla en un paso corto con su dibujo.
                guard track.isApplePay else { continue }
                let marks = quoted(step.instruction)
                if step.illustration == .variablePicker {
                    // Los campos: «Importe» … ficha «Transacción» … «Importe», con ese texto y no otro; y después de
                    // quitar su única frase permitida no queda nada.
                    #expect(marks == [step.focus, step.tapTarget, step.focus], "\(step.id): \(step.instruction)")
                    let rest = fieldRemainder(step.instruction, name: step.focus, chip: step.tapTarget)
                    #expect(rest.isEmpty, "\(step.id): \(step.instruction)")
                    #expect(actionCount(rest) == 0, "\(step.id): \(step.instruction)")
                } else {
                    if step.gesture == .search {
                        #expect(marks.isEmpty, "\(step.id)")
                    } else {
                        #expect(marks == [step.tapTarget], "\(step.id): \(step.instruction)")
                    }
                    #expect(actionCount(step.instruction) <= 1, "\(step.id): \(step.instruction)")
                }
            }
        }
        // Los detectores funcionan.
        #expect(Set(quoted("Toca «A» y elige «B».")).count == 2)
        #expect(actionCount("Toca «A» y elige «B».") == 2)
        #expect(actionCount("Abajo, toca «Automatización».") == 1)
        #expect(actionCount("Si ya está gris, no lo toques.") == 0)
        // Casos negativos: dos acciones que la lista de frases prohibidas no veía.
        #expect(actionCount("Toca «Aplicación» y baja hasta el final.") == 2)
        #expect(actionCount("Pulsa el buscador y escribe «Onyx».") == 2)
        #expect(actionCount("Márcala y escríbelo.") == 2)
        // Un toque más otro verbo de pantalla cuenta 2 (también con pronombre); el nombre «buscador» no es un verbo.
        for second in ["busca «Revolut»", "búscala abajo", "selecciona «Revolut»", "añade otra acción", "añádela abajo",
                       "borra lo escrito", "bórralo", "pon «Título»", "entra en «Automatización»", "pega el texto",
                       "pégalo", "mantén el dedo encima", "arrastra la ficha", "arrástrala arriba", "desplaza la lista",
                       "desplázala hacia arriba"] {
            #expect(actionCount("Toca «Aplicación» y \(second).") == 2, "\(second)")
        }
        #expect(actionCount("Toca el buscador de arriba.") == 1)
        #expect(actionCount("Toca «Añadir acción».") == 1)
        let field = "Toca «Título». Abajo verás una ficha llamada «Notificación»: tócala y luego elige «Título»."
        #expect(fieldRemainder(field, name: "Título", chip: "Notificación").isEmpty)
        let extra = fieldRemainder(field + " Después pulsa OK.", name: "Título", chip: "Notificación")
        #expect(!extra.isEmpty && actionCount(extra) == 1)
        // «Mira» no es una acción en la pantalla: la segunda frase de los últimos pasos pasa.
        #expect(actionCount("Toca «OK» arriba a la derecha. Para saber si funciona, mira la lista de guías después del próximo aviso de Revolut.") == 1)
        #expect(actionCount("Toca «OK» arriba a la derecha. Para saber si funciona, mira la lista de guías después de tu próximo pago con Apple Pay de imagin.") == 1)
    }

    @Test func losUltimosPasosNoPrometenNada() {
        for track in GuideTrack.allCases {
            let last = guideSteps(for: track).last!
            if track.isApplePay {
                #expect(last.instruction.hasPrefix("Toca «OK» arriba a la derecha. Para saber si funciona, mira la lista de guías después "), "\(track)")
            } else {
                #expect(last.instruction.hasPrefix("En «Banco», toca «Detectar» y elige «\(track.bankName)»."), "\(track)")
                #expect(last.instruction.hasSuffix("Luego toca «OK» arriba a la derecha para guardar."), "\(track)")
            }
            #expect(!last.instruction.contains("enterar") && !last.help.contains("no pasa nada"))
            #expect(!last.help.contains("estropea"))
        }
    }

    @Test func cadaCampoSeRellenaEnSuPaso() {
        for track in GuideTrack.allCases where track.isApplePay {
            let fields = ["Importe", "Comercio"]
            let chip = "Transacción"
            for (n, name) in fields.enumerated() {
                let step = guideSteps(for: track).first { $0.focus == name }
                #expect(step != nil, "\(track) \(name)")
                guard let step else { continue }
                #expect(step.tapTarget == chip)
                #expect(step.instruction.contains("Toca «\(name)». Abajo verás una ficha llamada «\(chip)»: tócala y luego elige «\(name)»."))
                // Solo el primer campo explica de qué va.
                #expect(step.instruction.hasPrefix("Aquí eliges de qué parte del") == (n == 0))
                #expect(step.help.hasPrefix("Si solo ves «Entrada de atajo», tócala y busca «\(name)» dentro."))
            }
        }
        // En las guías rápidas de avisos se rellena «Notificación» con la ficha «Entrada de atajo» (lo que enseña iOS 27).
        for track in [GuideTrack.revolut, .tradeRepublic] {
            let fieldSteps = guideSteps(for: track).filter { !$0.focus.isEmpty }
            #expect(fieldSteps.count == 1)
            let step = fieldSteps[0]
            #expect(step.focus == "Notificación")
            #expect(step.tapTarget == "Entrada de atajo")
            #expect(step.illustration == .quickNoticeInput)
            #expect(step.instruction.contains("«Notificación»") && step.instruction.contains("«Entrada de atajo»"))
            // Y el último paso elige el banco en «Banco» (una automatización por banco).
            let last = guideSteps(for: track).last!
            #expect(last.instruction.contains("«Banco»") && last.instruction.contains("«\(track.bankName)»"))
            #expect(last.help.contains("deja «Banco» en «Detectar»"))
        }
    }

    @Test func lenguajeSencilloYAyudaCompleta() {
        for track in GuideTrack.allCases {
            for step in guideSteps(for: track) {
                for text in [step.title, step.instruction, step.help] {
                    for banned in ["variable", "propiedad", "mándame", "captura", "avísame", "desarrollador"] {
                        #expect(!text.lowercased().contains(banned), "\(step.id): \(text)")
                    }
                }
                // Toda ayuda termina con la misma línea.
                #expect(step.help.hasSuffix(guideHelpTail), "\(step.id)")
                #expect(!step.place.isEmpty)
            }
        }
        #expect(guideHelpTail == tail)
    }

    @Test func cuatroPartesConNombre() {
        #expect(guideParts == ["Crear la automatización", "Que funcione sola", "Añadir la acción", "Rellenar los datos"])
        for track in GuideTrack.allCases {
            let all = guideSteps(for: track)
            #expect(all.map(\.part) == all.map(\.part).sorted())
            #expect(Set(all.map(\.part)) == [1, 2, 3, 4])
        }
        let revolut = guideSteps(for: .revolut)
        #expect(guideProgressLabel(revolut[0], number: 1, total: revolut.count) == "Parte 1 de 4 · Paso 1 de 6")
        #expect(guideProgressLabel(revolut[2], number: 3, total: revolut.count) == "Parte 2 de 4 · Paso 3 de 6")
        #expect(guideProgressLabel(revolut[3], number: 4, total: revolut.count) == "Parte 3 de 4 · Paso 4 de 6")
        #expect(guideProgressLabel(revolut[4], number: 5, total: revolut.count) == "Parte 4 de 4 · Paso 5 de 6")
    }

    @Test func retomarDondeSeDejo() {
        #expect(guideResumeIndex(saved: nil, total: 6) == nil)
        #expect(guideResumeIndex(saved: GuideSavedStep(step: 0, of: 6), total: 6) == nil)
        #expect(guideResumeIndex(saved: GuideSavedStep(step: -3, of: 6), total: 6) == nil)
        // Guardado con los mismos pasos que hay ahora: se retoma (el paso se cuenta desde 0, como antes).
        #expect(guideResumeIndex(saved: GuideSavedStep(step: 3, of: 6), total: 6) == 3)
        #expect(guideResumeIndex(saved: GuideSavedStep(step: 5, of: 6), total: 6) == 5)
        // Guardado con la guía antigua de 22 pasos: la guía cambió, no se retoma ni se adivina.
        #expect(guideResumeIndex(saved: GuideSavedStep(step: 8, of: 22), total: 6) == nil)
        #expect(guideResumeIndex(saved: GuideSavedStep(step: 8, of: 20), total: 22) == nil)
        #expect(guideResumeIndex(saved: GuideSavedStep(step: 8, of: 22), total: 20) == nil)
        // Fuera de rango: nada.
        #expect(guideResumeIndex(saved: GuideSavedStep(step: 6, of: 6), total: 6) == nil)
        #expect(guideResumeLine(index: 2, total: 6) == "Vas por el paso 3 de 6")
    }

    @Test func loGuardadoSeLeeConTolerancia() {
        #expect(GuideSavedStep(stored: "8/22") == GuideSavedStep(step: 8, of: 22))
        #expect(GuideSavedStep(step: 8, of: 22).stored == "8/22")
        // La forma antigua (un número suelto) y cualquier basura: sin retomar.
        for garbage: Any? in [8, 8.5, "8", "8/", "/22", "a/b", "8/22/3", "0/22", "-1/22", "8/1", Data([1, 2]), nil] {
            #expect(GuideSavedStep(stored: garbage) == nil, "\(String(describing: garbage))")
            #expect(guideResumeIndex(saved: GuideSavedStep(stored: garbage), total: 22) == nil)
        }
    }

    @Test func queGuiaHacer() {
        #expect(guideListAdvice == [
            "Revolut y Trade Republic: 6 pasos en 1 minuto, una automatización para cada banco. Apple Pay es opcional, por si un aviso no llega.",
            "imagin: solo funciona con la guía de Apple Pay.",
        ])
        #expect(GuideTrack.allCases.filter(\.isOptional) == [.walletRevolut, .walletTradeRepublic])
    }

    @Test func labelDelDibujo() {
        let revolut = guideSteps(for: .revolut)
        #expect(revolut[0].spokenLabel == "Dibujo de la pantalla. Toca «Notificación», en la lista de disparadores de Atajos.")
        #expect(revolut[3].spokenLabel == "Dibujo de la pantalla. Toca «Pasar aviso a Onyx», en la lista de acciones de Onyx.")
        let wallet = guideSteps(for: .walletImagin)
        #expect(wallet[1].spokenLabel == "Dibujo de la pantalla. Toca «Automatización», abajo, en el centro.")
        #expect(wallet[3].spokenLabel == "Dibujo de la pantalla. Escribe «Transacción» en el buscador, arriba.")
        #expect(wallet[12].spokenLabel == "Dibujo de la pantalla. Toca el buscador, arriba.")
    }

    @Test func nombresDeLasAcciones() {
        #expect(guideQuickNoticeIntentNames == ["Pasar aviso a Onyx", "Notificación", "Banco"])
        #expect(guideNoticeIntentNames == ["Registrar aviso", "Banco", "Título", "Subtítulo", "Cuerpo"])
        #expect(guideWalletIntentNames == ["Registrar pago con Cartera", "Banco", "Importe", "Comercio"])
        #expect(guideIntentNames == ["Pasar aviso a Onyx", "Notificación", "Banco",
                                     "Registrar pago con Cartera", "Importe", "Comercio"])
        let all = GuideTrack.allCases.flatMap { guideSteps(for: $0).map(\.instruction) }
        for name in guideIntentNames {
            #expect(all.contains { $0.contains("«\(name)»") }, "\(name)")
        }
        #expect(GuideNames.quickNoticeAction == guideQuickNoticeIntentNames[0])
        #expect(GuideNames.notificationField == guideQuickNoticeIntentNames[1])
        #expect(GuideNames.noticeAction == guideNoticeIntentNames[0])
        #expect(GuideNames.walletAction == guideWalletIntentNames[0])
        #expect(GuideNames.bankField == "Banco")
        #expect(GuideNames.bankField == guideQuickNoticeIntentNames[2])
        #expect(GuideNames.detectBank == "Detectar")
    }

    @Test func nombresSinVerificarFijados() {
        #expect(GuideNames.unverified == [
            "Automatización", "Nueva automatización", "Aplicación", "OK", "Ejecutar inmediatamente",
            "Notificar al ejecutar", "Siguiente", "Nueva automatización en blanco", "Añadir acción",
            "Importe", "Comercio",
        ])
        // Lo que nadie ha visto todavía en pantalla: dónde sale la ficha de cada disparador.
        #expect(GuideNames.unverifiedPlaces == ["ficha «Transacción» bajo el campo"])
        // Lo que el dueño ya vio en su móvil no está en la lista (también «Entrada de atajo», bajo «Pasar aviso a Onyx»).
        for confirmed in [GuideNames.shortcutsApp, GuideNames.notificationTrigger, GuideNames.transactionTrigger,
                          GuideNames.walletApp, GuideNames.shortcutInput] {
            #expect(!GuideNames.unverified.contains(confirmed))
        }
        // Cada nombre sin verificar sale de verdad en algún texto de la guía.
        let text = GuideTrack.allCases.flatMap { guideSteps(for: $0).flatMap { [$0.title, $0.instruction, $0.help] } }
        for name in GuideNames.unverified {
            #expect(text.contains { $0.contains(name) }, "\(name)")
        }
        // Los nuestros no están entre los sin verificar: los comprueba CI contra los intents.
        for name in [GuideNames.quickNoticeAction, GuideNames.noticeAction, GuideNames.walletAction, GuideNames.bankField] {
            #expect(!GuideNames.unverified.contains(name))
        }
    }

    @Test func elMismoPagoPorAvisoYPorCarteraEsUnMovimiento() {
        // El aviso del banco y la transacción de Cartera del mismo pago acaban en UN movimiento (ver también
        // LedgerTests: duplicadoDeWalletYAvisoDentroDeLaVentana, carteraYAvisoA90sSonUnMovimiento).
        var ledger = Ledger()
        _ = ledger.ingest(.notification(bank: .rev, title: nil, subtitle: nil, body: "Paid €12.50 at Mercadona"), now: t0)
        #expect(ledger.ingest(.wallet(bank: .rev, amount: "12,50 €", merchant: "Mercadona"), now: t0 + 30) == .duplicate)
        #expect(ledger.state.movements.count == 1)
        var reverse = Ledger()
        _ = reverse.ingest(.wallet(bank: .rev, amount: "12,50 €", merchant: "Mercadona"), now: t0)
        #expect(reverse.ingest(.notification(bank: .rev, title: nil, subtitle: nil, body: "Paid €12.50 at Mercadona"),
                               now: t0 + 30) == .duplicate)
        #expect(reverse.state.movements.count == 1)
    }

    // MARK: Estado

    @Test func sinAvisosEsNotYet() {
        for track in GuideTrack.allCases {
            #expect(guideStatus(track, in: LedgerState(), now: t0, calendar: utc) == .notYet)
        }
    }

    @Test func catorceDiasSinAvisosEsSilencio() {
        let state = sightingState(.revolut, first: t0 - 30 * day, last: t0)
        #expect(guideStatus(.revolut, in: state, now: t0 + 13 * day, calendar: utc) == .working(since: t0 - 30 * day, last: t0))
        #expect(guideStatus(.revolut, in: state, now: t0 + 14 * day, calendar: utc) == .silent(days: 14, last: t0))
        #expect(guideStatus(.revolut, in: state, now: t0 + 15 * day, calendar: utc) == .silent(days: 15, last: t0))
        #expect(guideStatus(.revolut, in: state, now: t0, calendar: utc) == .working(since: t0 - 30 * day, last: t0))
    }

    @Test func lasLineasDeEstado() {
        let state = sightingState(.revolut, first: t0, last: t0)
        let working = guideStatus(.revolut, in: state, now: t0 + day, calendar: utc)
        #expect(guideStatusLine(working, calendar: utc) == "Funciona · Último aviso: \(guideShortDate(t0, calendar: utc))")
        #expect(guideStatusLine(guideStatus(.revolut, in: state, now: t0 + 20 * day, calendar: utc), calendar: utc)
            == "Hace 20 días que no llega ningún aviso. Si has pagado con este banco desde entonces, repasa la guía.")
        #expect(guideStatusLine(.notYet, calendar: utc) == "Aún no ha llegado ningún aviso")
        // Las guías de Apple Pay hablan de pagos.
        let pay = sightingState(.walletRevolut, first: t0, last: t0)
        #expect(guideStatusLine(guideStatus(.walletRevolut, in: pay, now: t0 + day, calendar: utc), applePay: true, calendar: utc)
            == "Funciona · Último pago: \(guideShortDate(t0, calendar: utc))")
        #expect(guideStatusLine(guideStatus(.walletRevolut, in: pay, now: t0 + 20 * day, calendar: utc), applePay: true, calendar: utc)
            == "Hace 20 días que no llega ningún pago con Apple Pay. Si has pagado con Apple Pay de este banco desde entonces, repasa la guía.")
        #expect(guideStatusLine(.notYet, applePay: true, calendar: utc) == "Aún no ha llegado ningún pago con Apple Pay")
        // 1 de enero y 31 de diciembre de 2027.
        #expect(guideShortDate(Date(timeIntervalSince1970: 1_798_800_000), calendar: utc) == "1 ene")
        #expect(guideShortDate(Date(timeIntervalSince1970: 1_830_254_400), calendar: utc) == "31 dic")
    }

    @Test func descartarAvisosNoCambiaElEstado() {
        var ledger = Ledger()
        // Un aviso que no se entiende queda sin leer; al descartarlo, la guía sigue funcionando.
        #expect(ledger.ingest(.notification(bank: .tr, title: nil, subtitle: nil, body: "Paid $5.00 at Starbucks"), now: t0) == .unread)
        let before = guideStatus(.tradeRepublic, in: ledger.state, now: t0 + day, calendar: utc)
        #expect(before == .working(since: t0, last: t0))
        for notice in ledger.state.unread { ledger.removeUnread(id: notice.id) }
        #expect(ledger.state.unread.isEmpty)
        #expect(guideStatus(.tradeRepublic, in: ledger.state, now: t0 + day, calendar: utc) == before)
    }

    @Test func unPagoMarcaSoloSuBanco() {
        var ledger = Ledger()
        _ = ledger.ingest(.wallet(bank: .rev, amount: "12,50 €", merchant: "Mercadona"), now: t0)
        #expect(guideStatus(.walletRevolut, in: ledger.state, now: t0, calendar: utc) == .working(since: t0, last: t0))
        for track in GuideTrack.allCases where track != .walletRevolut {
            #expect(guideStatus(track, in: ledger.state, now: t0, calendar: utc) == .notYet, "\(track)")
        }
        _ = ledger.ingest(.wallet(bank: .ima, amount: "3,00 €", merchant: "Kiosco"), now: t0 + 2 * day)
        #expect(guideStatus(.walletImagin, in: ledger.state, now: t0 + 2 * day, calendar: utc)
            == .working(since: t0 + 2 * day, last: t0 + 2 * day))
        #expect(guideStatus(.walletRevolut, in: ledger.state, now: t0 + 2 * day, calendar: utc)
            == .working(since: t0, last: t0))
        // Los avisos de imagin no marcan ninguna guía: imagin no avisa.
        var other = Ledger()
        _ = other.ingest(.notification(bank: .ima, title: "x", subtitle: nil, body: "y"), now: t0)
        for track in GuideTrack.allCases { #expect(guideStatus(track, in: other.state, now: t0, calendar: utc) == .notYet) }
    }

    @Test func unAtajoAMedioHacerNoMarcaNada() {
        var ledger = Ledger()
        // Todo en blanco (o solo espacios): ni marca ni cambia el estado de la guía.
        _ = ledger.ingest(.notification(bank: .rev, title: nil, subtitle: nil, body: nil), now: t0)
        _ = ledger.ingest(.notification(bank: .rev, title: "", subtitle: " ", body: "\n"), now: t0 + 1)
        _ = ledger.ingest(.notification(bank: .tr, title: "  ", subtitle: nil, body: ""), now: t0 + 2)
        #expect(guideStatus(.revolut, in: ledger.state, now: t0 + 3, calendar: utc) == .notYet)
        #expect(guideStatus(.tradeRepublic, in: ledger.state, now: t0 + 3, calendar: utc) == .notYet)
        #expect(guideStatusLine(guideStatus(.revolut, in: ledger.state, now: t0, calendar: utc), calendar: utc)
            == "Aún no ha llegado ningún aviso")
        // Un pago de Cartera sin importe tampoco toca la fila de Apple Pay.
        _ = ledger.ingest(.wallet(bank: .rev, amount: "", merchant: "Mercadona"), now: t0 + 4)
        _ = ledger.ingest(.wallet(bank: .rev, amount: "  ", merchant: nil), now: t0 + 5)
        #expect(guideStatus(.walletRevolut, in: ledger.state, now: t0 + 6, calendar: utc) == .notYet)
        #expect(ledger.state.guideSightings.isEmpty)
        // El siguiente aviso de verdad sí marca. También uno que no se entiende (G4).
        _ = ledger.ingest(.notification(bank: .rev, title: "Revolut", subtitle: nil, body: "hola"), now: t0 + 7)
        #expect(guideStatus(.revolut, in: ledger.state, now: t0 + 7, calendar: utc) == .working(since: t0 + 7, last: t0 + 7))
        _ = ledger.ingest(.wallet(bank: .rev, amount: "12,50 €", merchant: nil), now: t0 + 8)
        #expect(guideStatus(.walletRevolut, in: ledger.state, now: t0 + 8, calendar: utc) == .working(since: t0 + 8, last: t0 + 8))
    }

    @Test func elRegistroNoSeBorraAlEliminarElMovimiento() {
        var ledger = Ledger()
        guard case .stored(let m) = ledger.ingest(.wallet(bank: .tr, amount: "5,00 €", merchant: "Bar"), now: t0) else {
            Issue.record("no se guardó")
            return
        }
        ledger.deleteMovement(id: m.id)
        #expect(guideStatus(.walletTradeRepublic, in: ledger.state, now: t0, calendar: utc) == .working(since: t0, last: t0))
    }

    @Test func librosAnterioresSeCompletanConSusMovimientos() {
        let old = LedgerState(movements: [
            Movement(bank: .rev, amountCents: -500, merchant: "X", kind: .payment, source: .notification, date: t0),
            Movement(bank: .rev, amountCents: -500, merchant: "X", kind: .payment, source: .notification, date: t0 + day),
        ])
        #expect(guideStatus(.revolut, in: old, now: t0 + 2 * day, calendar: utc) == .working(since: t0, last: t0 + day))
        #expect(guideStatus(.walletRevolut, in: old, now: t0 + 2 * day, calendar: utc) == .notYet)
        #expect(guideStatus(.tradeRepublic, in: old, now: t0 + 2 * day, calendar: utc) == .notYet)
    }

    @Test func elRegistroSeLeeConTolerancia() throws {
        var ledger = Ledger()
        _ = ledger.ingest(.wallet(bank: .rev, amount: "12,50 €", merchant: nil), now: t0)
        let data = try JSONEncoder().encode(ledger.state)
        #expect(try JSONDecoder().decode(LedgerState.self, from: data) == ledger.state)

        var object = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        object["guideSightings"] = "estropeado"
        let broken = try JSONSerialization.data(withJSONObject: object)
        #expect(try JSONDecoder().decode(LedgerState.self, from: broken).guideSightings.isEmpty)

        object.removeValue(forKey: "guideSightings")
        let legacy = try JSONSerialization.data(withJSONObject: object)
        let decoded = try JSONDecoder().decode(LedgerState.self, from: legacy)
        #expect(decoded.guideSightings.isEmpty)
        #expect(decoded.movements.count == 1)
    }
}
