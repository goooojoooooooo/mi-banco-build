import SwiftUI
import UIKit

/// El alto del aviso ampliado para un ancho dado. Lo usan la extensión (`NotificationViewController`) y, solo en DEBUG,
/// la vista previa de la app que lo comprueba en las pruebas (`-MiBancoDemoExpandedAlert`).
@MainActor
enum AlertSizing {
    /// El alto que pide el contenido de `model` con este ancho, o nil si no hay ancho o la medida no sirve (entonces la
    /// plataforma se queda con la proporción del Info.plist y el contenido se ve igual).
    static func fittedHeight(model: AlertModel, width: CGFloat) -> CGFloat? {
        guard width > 0 else { return nil }
        let probe = UIHostingController(rootView: AlertView(model: model, measuring: true))
        let fitted = probe.sizeThatFits(in: CGSize(width: width, height: .greatestFiniteMagnitude))
        return usable(fitted.height, width: width)
    }

    /// Un alto que se puede pedir: finito, positivo y como mucho cuatro veces el ancho (con el texto más grande el aviso
    /// cabe de sobra). Si no, nil: la plataforma se queda con la proporción del Info.plist y el contenido se ve igual.
    static func usable(_ height: CGFloat, width: CGFloat) -> CGFloat? {
        guard height.isFinite, height > 0, height <= width * 4 else { return nil }
        return ceil(height)
    }
}
