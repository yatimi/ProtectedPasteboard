# Pasting text from system controls

Apply the same read policy to the item providers delivered by UIKit and SwiftUI.

## Choose a policy for the field

For a recipient field, require a single provider and select only the UTF-8
representation. Choose a byte limit appropriate for the format your app accepts.

```swift
import ProtectedPasteboard
import UniformTypeIdentifiers

let policy = try PasteboardReadPolicy(
    allowedTypes: .exact([.utf8PlainText]),
    maximumByteCount: 512
).requiringSingleItem()
```

Pass every provider from the action to ``ProtectedPasteboard/readString(from:policy:)``.
Taking only the first provider would hide additional items from the policy.
Without the single-item rule, the method selects the first provider advertising
the exact identifier. A missing match returns `nil`. If a provider fails, wait for
another user action. Reading the live pasteboard could pick up different text.

## Keep the latest request

Create one `PasteField` per field in your app. Supply the policy above, a
callback that validates the entire candidate before applying it, and a safe
error message through `reportFailure`. Capture the field's owner weakly if
it also retains this handler.

```swift
import Foundation
import ProtectedPasteboard

@MainActor
final class PasteField {
    private let policy: PasteboardReadPolicy
    private let acceptCandidate: (String) -> Void
    private let reportFailure: () -> Void
    private var pending: Task<Void, Never>?

    init(
        policy: PasteboardReadPolicy,
        acceptCandidate: @escaping (String) -> Void,
        reportFailure: @escaping () -> Void
    ) {
        self.policy = policy
        self.acceptCandidate = acceptCandidate
        self.reportFailure = reportFailure
    }

    func paste(_ providers: [NSItemProvider]) {
        cancel()
        pending = Task { [weak self, policy] in
            do {
                let text = try await ProtectedPasteboard.readString(
                    from: providers,
                    policy: policy
                )
                try Task.checkCancellation()
                guard let text else {
                    self?.reportFailure()
                    return
                }
                self?.acceptCandidate(text)
            } catch {
                if !Task.isCancelled {
                    self?.reportFailure()
                }
            }
        }
    }

    func cancel() {
        pending?.cancel()
        pending = nil
    }

    deinit {
        pending?.cancel()
    }
}
```

Call `cancel()` when the user types or switches recipients. A later paste
automatically cancels the previous one. If validation itself suspends, check
that the request is still current after that suspension too.

Check `Task.isCancelled` before suppressing an error. A provider can return
`CancellationError` while the user's request is still active. In that case,
show a generic failure message so the user knows the field did not change.

## Configure a UIKit paste control

On iOS 16 or later, give the control a target that forwards the full array.
The controller owns the field handler and remains alive while the control
holds a weak reference to its target.

```swift
import UIKit
import UniformTypeIdentifiers

@available(iOS 16, *)
@MainActor
final class RecipientController: UIViewController {
    private let field: PasteField

    init(field: PasteField) {
        self.field = field
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    override func viewDidLoad() {
        super.viewDidLoad()
        pasteConfiguration = UIPasteConfiguration(
            acceptableTypeIdentifiers: [UTType.utf8PlainText.identifier]
        )
        let control = UIPasteControl(configuration: .init())
        control.target = self
        control.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(control)
        NSLayoutConstraint.activate([
            control.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            control.centerYAnchor.constraint(equalTo: view.centerYAnchor)
        ])
    }

    override func paste(itemProviders: [NSItemProvider]) {
        field.paste(itemProviders)
    }

    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        field.cancel()
    }
}
```

Keep payload loading out of `canPaste(_:)`. The button can be enabled even
when a single-item policy will reject the paste. Other input paths, such as
the edit menu of a text field, may use a different responder. Validate the
final value regardless of how it arrived.

## Configure a SwiftUI paste button

Use `supportedContentTypes` to receive providers. The `payloadType: String.self`
initializer hands your app decoded strings, so it cannot enforce the byte
limit on the original representation before decoding.

```swift
import SwiftUI
import UniformTypeIdentifiers

@available(iOS 16, macOS 13, *)
@MainActor
struct RecipientPasteButton: View {
    let field: PasteField

    var body: some View {
        PasteButton(supportedContentTypes: [.utf8PlainText]) { providers in
            field.paste(providers)
        }
        .onDisappear { field.cancel() }
    }
}
```

The provider method also works on iOS 15 when an existing paste action
supplies item providers. See <doc:ThreatModel> for limits on item counts,
memory use and cancellation.
