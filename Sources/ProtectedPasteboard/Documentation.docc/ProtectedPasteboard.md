# ``ProtectedPasteboard``

Apply explicit, testable security policies to UIKit pasteboard operations.

## Overview

ProtectedPasteboard is designed for banking, crypto, enterprise, and other
privacy-sensitive applications. It separates policy from UIKit storage so that
teams can review security decisions, inject test stores, and define
domain-specific presets.

```swift
@MainActor
let pasteboard = ProtectedPasteboard.shared

try pasteboard.write(
    walletAddress,
    policy: .sensitive
)
```

The library provides safer defaults, not confidential system storage. Content
written to the general pasteboard may be read by another application before it
expires.

## Topics

### Writing content

- ``ProtectedPasteboard/write(_:policy:)-(String,_)``
- ``ProtectedPasteboard/write(_:policy:)-(PasteboardItem,_)``
- ``ProtectedPasteboard/write(_:policy:)-([PasteboardItem],_)``
- ``PasteboardItem``
- ``PasteboardPolicy``
- ``ProtectedPasteboard/Receipt``
- ``ProtectedPasteboard/ValidationError``

### Reading and inspecting

- <doc:PastingText>
- ``ProtectedPasteboard/readString(from:policy:)``
- ``PasteboardReadPolicy``
- ``PasteboardReadPolicy/requiringSingleItem()``
- ``PasteboardReadPolicy/ItemSelectionError``
- ``ProtectedPasteboard/reader(policy:from:)``
- ``ProtectedPasteboard/Reader``
- ``ProtectedPasteboard/readDataAfterUserAction(ofExactType:maximumByteCount:from:)``
- ``ProtectedPasteboard/readStringAfterUserAction(from:maximumByteCount:)``
- ``ProtectedPasteboard/advertisesContent(conformingTo:at:)``
- ``ProtectedPasteboard/inspect(location:)``
- ``PasteboardSnapshot``
- ``PasteboardLocation``

### Security model

- <doc:ThreatModel>

### Storage integration

- ``PasteboardStore``
- ``SingleItemPasteboardReading``
- ``PasteboardWriteOptions``
- ``UIKitPasteboardStore``
