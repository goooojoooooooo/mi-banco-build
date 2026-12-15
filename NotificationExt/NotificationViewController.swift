import SwiftUI
import UIKit
import UserNotifications
import UserNotificationsUI

final class NotificationViewController: UIViewController, UNNotificationContentExtension {
    private let model = AlertModel()
    private var host: UIHostingController<AlertView>?
    /// Último ancho medido para el aviso actual: si `didReceive` llegó con ancho 0, `viewDidLayoutSubviews` vuelve a medir.
    private var lastFittedWidth: CGFloat = 0

    override func viewDidLoad() {
        super.viewDidLoad()
        // Transparente: la plataforma es del sistema y el texto del aviso va debajo; la franja de titanio lleva su fondo.
        view.backgroundColor = .clear
        let host = UIHostingController(rootView: AlertView(model: model))
        host.view.backgroundColor = .clear
        host.view.translatesAutoresizingMaskIntoConstraints = false
        addChild(host)
        view.addSubview(host.view)
        NSLayoutConstraint.activate([
            host.view.topAnchor.constraint(equalTo: view.topAnchor),
            host.view.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            host.view.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            host.view.trailingAnchor.constraint(equalTo: view.trailingAnchor),
        ])
        host.didMove(toParent: self)
        self.host = host
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        let width = view.bounds.width
        guard width > 0, abs(width - lastFittedWidth) > 0.5 else { return }
        fitHeight()
    }

    func didReceive(_ notification: UNNotification) {
        model.receive(notification.request.content)
        lastFittedWidth = 0
        fitHeight()
    }

    /// El hueco del Info.plist es mínimo (0,01): la vista crece hasta lo que pide SwiftUI, o se queda en casi nada si
    /// no tiene nada que añadir al texto del aviso.
    private func fitHeight() {
        let width = view.bounds.width
        guard let height = AlertSizing.fittedHeight(model: model, width: width, traitCollection: traitCollection) else { return }
        lastFittedWidth = width
        if abs(height - preferredContentSize.height) > 0.5 || abs(width - preferredContentSize.width) > 0.5 {
            preferredContentSize = CGSize(width: width, height: height)
        }
    }
}
