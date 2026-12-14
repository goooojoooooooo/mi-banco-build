import MiBancoCore
import SwiftUI
import UIKit

/// Fluidez pro (punto 1): capa persistente del banco abierto desde el abanico de Inicio.
/// Monta la `NavigationStack` (su `UINavigationController` y su barra) UNA sola vez —en reposo bajo la guardia de
/// `IdleWarmup` o en la primera apertura— y la conserva viva e inerte cuando está oculta. Al abrir o cambiar de banco
/// solo cambia el `BankLinkView` interior (con `.id(bank)` para reiniciar `entered`, `scroll` y el estado, y disparar
/// `onDisappear` al cerrarse), sin ejecutar `TimelineView`, sincronización ni temporizadores mientras está oculta.
struct PersistentBankLayer: View {
    let bank: BankID?
    let model: LedgerModel
    let portfolio: PortfolioModel
    let present: (RootSheet) -> Void
    let requestImport: (ImportKind) -> Void
    let onClose: () -> Void

    @State private var mounted = false
    @State private var path = NavigationPath()

    private var warmup: IdleWarmup { IdleWarmup.shared }

    var body: some View {
        let shouldMount = mounted || bank != nil || warmup.bankLayerReady
        let isHidden = bank == nil
        Group {
            if shouldMount {
                NavigationStack(path: $path) {
                    ZStack {
                        if let activeBank = bank {
                            BankLinkView(model: model, portfolio: portfolio, bank: activeBank,
                                         present: present, requestImport: requestImport)
                                .id(activeBank)
                                .navigationBarBackButtonHidden()
                                .toolbar {
                                    ToolbarItem(placement: .topBarLeading) {
                                        Button(action: onClose) {
                                            Label("Inicio", systemImage: "chevron.left")
                                        }
                                        .accessibilityIdentifier("bank-over-home-back")
                                    }
                                }
                                .background(Theme.canvas.ignoresSafeArea())
                                .simultaneousGesture(
                                    DragGesture(minimumDistance: 20).onEnded { value in
                                        guard path.isEmpty,
                                              value.startLocation.x < 32,
                                              value.translation.width > 80,
                                              abs(value.translation.height) < value.translation.width * 0.7 else { return }
                                        onClose()
                                    }
                                )
                        } else {
                            Color.clear
                                .navigationBarBackButtonHidden()
                                .navigationTitle("")
                                .navigationBarTitleDisplayMode(.inline)
                        }
                    }
                    .background { PersistentStackVisibility(hidden: isHidden) }
                }
                .opacity(isHidden ? 0 : 1)
                .allowsHitTesting(!isHidden)
                .accessibilityHidden(isHidden)
                #if DEBUG
                .onAppear { FluidezProbe.shared.noteBankStackMount() }
                #endif
            }
        }
        .onChange(of: bank != nil || warmup.bankLayerReady, initial: true) { _, ready in
            if ready && !mounted { mounted = true }
        }
        .onChange(of: bank) { _, _ in
            if !path.isEmpty { path = NavigationPath() }
        }
    }
}

/// Activa o oculta la accesibilidad y los toques del `UINavigationController` subyacente según `hidden`,
/// para que la pila persistente oculta no exponga barra, título ni botones ni intercepte ningún gesto.
private struct PersistentStackVisibility: UIViewRepresentable {
    let hidden: Bool

    func makeUIView(context: Context) -> VisibilityView {
        let view = VisibilityView()
        view.stackHidden = hidden
        return view
    }

    func updateUIView(_ uiView: VisibilityView, context: Context) {
        uiView.stackHidden = hidden
        uiView.apply()
    }

    final class VisibilityView: UIView {
        var stackHidden = true

        override func didMoveToWindow() {
            super.didMoveToWindow()
            apply()
        }

        override func layoutSubviews() {
            super.layoutSubviews()
            apply()
        }

        func apply() {
            guard window != nil else { return }
            isAccessibilityElement = false
            isUserInteractionEnabled = false
            var responder: UIResponder? = self
            while let current = responder {
                if let stack = current as? UINavigationController {
                    if stack.view.accessibilityElementsHidden != stackHidden {
                        stack.view.accessibilityElementsHidden = stackHidden
                    }
                    if stack.view.isUserInteractionEnabled != !stackHidden {
                        stack.view.isUserInteractionEnabled = !stackHidden
                    }
                    return
                }
                responder = current.next
            }
        }
    }
}
