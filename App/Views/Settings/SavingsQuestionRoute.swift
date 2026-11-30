import Observation

/// Remunerada 2: el enlace «N traspasos por confirmar» de «Todo» pide a Ajustes que deje al dueño delante de la pregunta
/// (cierra la ficha de banco que hubiera abierta y se desplaza hasta la fila de la remunerada). Solo es un cambio de
/// pestaña más esta petición: ninguna presentación (U55).
@MainActor @Observable
final class SavingsQuestionRoute {
    static let shared = SavingsQuestionRoute()
    /// true hasta que Ajustes lo atiende.
    var pending = false
}
