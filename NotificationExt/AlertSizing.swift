import SwiftUI
import UIKit

/// El alto del aviso ampliado para un ancho dado. Lo usan la extensión (`NotificationViewController`) y, solo en DEBUG,
/// la vista previa de la app que lo comprueba en las pruebas (`-MiBancoDemoExpandedAlert`).
@MainActor
enum AlertSizing {
    /// El alto que pide el contenido de `model` con este ancho, o nil si no hay ancho.
    static func fittedHeight(model: AlertModel, width: CGFloat) -> CGFloat? {
        guard width > 0 else { return nil }
        let probe = UIHostingController(rootView: AlertView(model: model, measuring: true))
        let fitted = probe.sizeThatFits(in: CGSize(width: width, height: .greatestFiniteMagnitude))
        guard fitted.height > 0 else { return nil }
        return ceil(fitted.height)
    }
}
