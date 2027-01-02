<h1 align="center">
  <picture>
    <source media="(max-width: 700px)" srcset="Documentation/Cover-mobile.svg" />
    <img src="Documentation/Cover.svg" width="100%" alt="ProtectedPasteboard — Clipboard policies for iOS" />
  </picture>
</h1>

A policy-driven pasteboard security library for banking, crypto, and privacy-sensitive iOS apps.

`ProtectedPasteboard` turns security decisions such as scope, expiration, Universal Clipboard, payload limits, and allowed types into explicit, testable Swift values. It does **not** claim that the system pasteboard is a secure storage mechanism.

## Why

Sensitive applications commonly need more than `UIPasteboard.general.string = value`:

- wallet addresses and bank identifiers may need controlled cross-app copying;
- one-time codes should expire quickly and remain on the current device;
- internal values should stay on a nonpersistent app pasteboard;
- seed phrases, private keys, PINs, and CVVs should never enter a pasteboard;
- passive pasteboard reads should not happen without user intent;
- delayed cleanup must not delete content the user copied afterward.

## Requirements

- Swift 6.2+
- iOS 15+
- Xcode 26+

The policy engine is platform-neutral enough to test on macOS. The production adapter currently targets UIKit.

## Installation

In Xcode, add `https://github.com/yatimi/ProtectedPasteboard` starting at version `0.1.0`, or declare the dependency in `Package.swift`.

```swift
.package(url: "https://github.com/yatimi/ProtectedPasteboard", from: "0.1.0")
```

Then add `ProtectedPasteboard` to your target dependencies.

## Quick start

Use the app-wide production facade:

```swift
import ProtectedPasteboard
import UniformTypeIdentifiers

@MainActor
let pasteboard = ProtectedPasteboard.shared
```

Copy a financial identifier with conservative defaults:

```swift
let receipt = try pasteboard.write(
    "DE89 3704 0044 0532 0130 00",
    policy: .sensitive
)
```

The `.sensitive` policy disables Universal Clipboard, limits the content to text or URLs, caps its size, and requests removal after 60 seconds.

Copy a one-time code with a 30-second expiration and a 1,024-byte UTF-8 limit.
Validate the format of the code in your app.

```swift
try pasteboard.write("481920", policy: .oneTimeCode)
```

Use the nonpersistent app pasteboard for in-app workflows:

```swift
try pasteboard.write("internal value", policy: .appPasteboard)
```

For secrets, disable Copy before reading the field. For example, configure
your copy button from the field's policy.

```swift
let seedPhrasePolicy = PasteboardPolicy.prohibited(
    reason: "Seed phrases must never enter a pasteboard."
)

if case .prohibited = seedPhrasePolicy {
    copyButton.isEnabled = false
}
```

This disables only the button. Check the field's edit menu and keyboard
shortcuts too. They can copy text without going through the facade.

Keep the reason static because it appears in the error description. The
development branch rejects prohibited string writes before encoding the
text as UTF-8. A `PasteboardItem` you construct yourself already holds the
encoded data.

Read only after an explicit user action:

```swift
let value = try pasteboard.readStringAfterUserAction()
```

Read one explicitly requested representation instead of decoding everything on
the pasteboard:

```swift
let imageData = try pasteboard.readDataAfterUserAction(
    ofExactType: .png,
    maximumByteCount: 5 * 1_024 * 1_024
)
```

By default, reads select the first item advertising the requested identifier. UIKit
may synthesize additional representations when copying content. A match does
not prove which format the source app originally supplied.

The limit prevents oversized data from propagating through the application,
although UIKit may materialize provider-backed data before the library can
measure it.

Inspect types without intentionally decoding the payload:

```swift
let snapshot = pasteboard.inspect()
```

Check metadata before offering a paste action:

```swift
if pasteboard.advertisesContent(conformingTo: .url) {
    // Present a user-initiated Paste URL action.
}
```

Advertised metadata does not guarantee that a provider-backed payload will load.

Use the receipt for best-effort cleanup from the same facade.

```swift
pasteboard.clear(ifCurrent: receipt)
```

If cleanup returns `false`, leave the pasteboard alone. An unconditional
clear could erase newer content. On the development branch, a nested write
or clear through the same facade and store can invalidate both receipts.

## Reusable read policies

On the development branch, use a reader to apply the same rules every time
a field receives a paste. The direct read methods from 0.1.0 remain available.

```swift
let recipientPolicy = try PasteboardReadPolicy(
    allowedTypes: .exact([.utf8PlainText]),
    maximumByteCount: 512
)
let reader = pasteboard.reader(policy: recipientPolicy)

// Inside the user's Paste action:
let recipient = try reader.readStringAfterUserAction()
```

Creating a reader reads no metadata or content. Each call checks the requested
type before accessing the selected store (system by default, or pass
`from: .appPasteboard`). The rules apply only to that reader.

- `.exact` permits listed identifiers. Text reads always request `.utf8PlainText`.
- `.conforming(to: [.image])` permits a request for `.png`. If only JPEG is
  advertised, `reader.readDataAfterUserAction(ofExactType: .png)` returns `nil`.
- `.any` permits any requested type. Every policy still requires a positive byte limit.

A denied request throws `disallowedType`. An unavailable representation returns
`nil`. The first exact match must fit the byte limit before decoding. Oversized
or malformed text throws an error even if a later item would pass. Validate
the resulting value against your application's own rules before using it.

### Require one source item

For a recipient field, reject a paste that contains multiple items, even if
only one offers the requested type. Keep the original policy for fields that
can accept the first match.

```swift
let singleRecipient = pasteboard.reader(policy: recipientPolicy.requiringSingleItem())

// Inside the user's Paste action:
let candidate = try singleRecipient.readStringAfterUserAction()
```

One item can provide both a URL and plain text. Two identical text items
still count as two. An empty pasteboard or a missing exact type returns
`nil`. One text item can contain several lines, so validate the recipient
before using it.

| `PasteboardReadPolicy.ItemSelectionError` | When it occurs |
| --- | --- |
| `.multipleItems` | The store found multiple items before matching types. |
| `.sourceChanged` | The store detected a change during the read. Ask the user to paste again. |
| `.unsupportedByStore` | The selected store does not conform to `SingleItemPasteboardReading`. |

`UIKitPasteboardStore` checks the item count and change count around selection
and loading. UIKit can batch changes, so these checks cannot guarantee an
atomic read. Custom stores opt in by implementing `SingleItemPasteboardReading`.
The reader never falls back to the first match when this check fails.

### Paste text from a system control

On the development branch, pass the entire array from a paste action to
`readString(from:policy:)`. It uses only those providers. Reading the general
pasteboard again could pick up a different value.

```swift
// In a MainActor task owned by the recipient field
let candidate = try await ProtectedPasteboard.readString(
    from: itemProviders,
    policy: recipientPolicy.requiringSingleItem()
)
```

On iOS 16 or later, both system controls can forward providers to the same
field handler. For UIKit, set the target's `pasteConfiguration` to accept
`UTType.utf8PlainText.identifier` and assign it to `UIPasteControl.target`.

```swift
// UIKit target
override func paste(itemProviders: [NSItemProvider]) {
    field.paste(itemProviders)
}

// SwiftUI view
PasteButton(supportedContentTypes: [.utf8PlainText]) { providers in
    field.paste(providers)
}
```

The strict policy counts entries before matching types. It can only count
what the handler receives. A provider with several formats counts once.
The first provider advertising UTF-8 text supplies the bytes. A missing match
returns `nil`. A failed load throws without trying another provider.

See [Pasting text](Sources/ProtectedPasteboard/Documentation.docc/PastingText.md)
for the field handler, cancellation and validation before updating the UI.

## Built-in write policies

| Policy | Scope | Universal Clipboard | Expiration | Intended use |
| --- | --- | --- | --- | --- |
| `.standard` | System | Allowed | When replaced | Non-sensitive content |
| `.sensitive` | System | Disabled | 60 seconds | Wallet addresses, IBANs, transaction IDs |
| `.oneTimeCode` | System | Disabled | 30 seconds | Short-lived verification codes |
| `.appPasteboard` | App pasteboard | N/A | When replaced | Copy/paste inside the app |
| `.prohibited(reason:)` | None | Disabled | N/A | Seed phrases, private keys, PINs, CVVs |

An expiration must still be in the future when writing. An elapsed deadline
throws `ProtectedPasteboard.ValidationError.invalidExpirationDate` before the
store is modified. For `.url`, supply a URL via `PasteboardItem.url(_:)` or its
UTF-8 encoded URL string. UIKit writes it as a native URL object.

Every policy is a normal value, so teams can define audited domain-specific presets:

```swift
let walletAddressPolicy = try PasteboardPolicy(
    destination: .system(universalClipboard: .disabled),
    expiration: .after(seconds: 90),
    maximumPayloadSize: 512,
    allowedTypes: .exact([.utf8PlainText])
)
```

## Architecture

- `ProtectedPasteboard` is the policy-enforcing facade.
- `PasteboardPolicy` defines write rules.
- `PasteboardReadPolicy` limits both store reads and text reads from item providers.
- `PasteboardStore` is the dependency-injection boundary.
- `UIKitPasteboardStore` adapts `UIPasteboard`.
- `PasteboardItem` preserves multiple UTType representations for writes.
- `Receipt` enables identity-bound, best-effort conditional cleanup.

All store access is isolated to `MainActor`, matching UIKit usage and preventing unsynchronized shared state in strict Swift concurrency mode.

## Security boundary

The system pasteboard is a sharing mechanism, not secret storage. Once content is written to the system pasteboard, another app may read it before expiration. `localOnly` prevents Universal Clipboard transfer; it does not make the local pasteboard private.

The app pasteboard is nonpersistent and intended for in-app workflows. It is
not a cryptographic boundary; apps signed by the same team may share named
pasteboards when they know the name.

Use Keychain for persistent credentials and cryptographic key material. Prefer disabling pasteboard access entirely for secrets whose disclosure would compromise an account or wallet.

See [Security](SECURITY.md) and the DocC threat-model article for the complete boundary.

## License

MIT. See [LICENSE](LICENSE).
