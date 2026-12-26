import SafariServices

/// Safari wants one of these. The blocker never sends the app anything, so there's nothing to do. Everything it does is in Vendor/uBOLite.
final class SafariWebExtensionHandler: NSObject, NSExtensionRequestHandling {
    func beginRequest(with context: NSExtensionContext) { context.completeRequest(returningItems: nil) }
}
