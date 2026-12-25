import UIKit

/// Polygon credit/debit card (`VENDOR_SDK / COINME_VAULT / 1`), presented by the Meld web SDK's Polygon flow
/// in a WebView (`PolygonWebCheckout`): Polygon's web Vault fields capture the card and its web Risk SDK
/// scores the device, so no Polygon library ships in this SDK. Settlement arrives by webhook.
struct PolygonCardAdapter: MeldAdapter {
    let label = "Polygon card (CREDIT_DEBIT_CARD or PAYOUT_TO_CARD / VENDOR_SDK COINME_VAULT)"
    let capabilities = MeldCapabilities(embeddable: true, surface: "embedded", requiresUserGesture: false)
    // A buy pays with the card; a sell (PAYOUT_TO_CARD) saves it as the payout card.
    let presentations = [MeldAdapterPresentation("CREDIT_DEBIT_CARD", "VENDOR_SDK", "COINME_VAULT"),
                         MeldAdapterPresentation("PAYOUT_TO_CARD", "VENDOR_SDK", "COINME_VAULT")]

    func acceptsDeclaredOrder(_ order: MeldOrder) -> Bool { (try? PolygonCardOrder(order, environment: Meld.environment)) != nil }
    func matches(_ order: MeldOrder) -> Bool { false }

    func mount(order: MeldOrder, context: MeldMountContext, handlers: MeldEventHandlers) throws -> MeldProviderSession {
        guard let host = context.host else { throw MeldMountError.missingHost(label) }
        guard Thread.isMainThread else { throw MeldMountError.presentationUnavailable }
        let polygon = try PolygonCardOrder(order, environment: Meld.environment)
        return try PolygonWebCheckout(polygon: polygon, order: order.raw, environment: Meld.environment, handlers: handlers)
            .present(into: host)
    }
}
