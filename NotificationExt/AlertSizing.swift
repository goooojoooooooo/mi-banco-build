#if DEBUG || NOTIFICATION_EXTENSION
import SwiftUI
import UIKit

/// El alto del aviso ampliado para un ancho dado. Lo usan la extensión (`NotificationViewController`) y, solo en DEBUG,
/// la vista previa de la app que lo comprueba en las pruebas (`-MiBancoDemoExpandedAlert`).
@MainActor
enum AlertSizing {
    /// Lo que pide la extensión cuando no tiene nada que añadir al texto del aviso: casi nada (el sistema no admite 0).
    static let nothingToAdd: CGFloat = 1

    /// El alto que pide el contenido de `model` con este ancho, o nil si no hay ancho o la medida no sirve (entonces la
    /// plataforma se queda con el hueco mínimo del Info.plist y el texto del aviso se ve igual).
    static func fittedHeight(model: AlertModel, width: CGFloat, traitCollection: UITraitCollection? = nil) -> CGFloat? {
        guard width > 0 else { return nil }
        guard !AlertView.lines(model).isEmpty else { return nothingToAdd }
        let probe = UIHostingController(rootView: AlertView(model: model, measuring: true))
        if let traitCollection {
            probe.traitOverrides.preferredContentSizeCategory = traitCollection.preferredContentSizeCategory
        }
        let fitted = probe.sizeThatFits(in: CGSize(width: width, height: .greatestFiniteMagnitude))
        return usable(fitted.height, width: width)
    }

    /// Un alto que se puede pedir: finito, positivo y como mucho cuatro veces el ancho. Si no, nil.
    static func usable(_ height: CGFloat, width: CGFloat) -> CGFloat? {
        guard height.isFinite, height > 0, height <= width * 4 else { return nil }
        return ceil(height)
    }
}
#endif
