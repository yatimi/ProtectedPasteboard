# Security policy

## Reporting a vulnerability

Please do not disclose exploitable vulnerabilities in a public issue. Until a dedicated security contact is published, open a minimal GitHub issue asking the maintainer for a private reporting channel without including sensitive details.

## Threat model

ProtectedPasteboard is intended to reduce accidental exposure caused by unsafe defaults and inconsistent application code. It helps applications:

- disable Universal Clipboard for selected writes;
- request operating-system expiration;
- route internal content to a nonpersistent app pasteboard;
- reject prohibited content before it reaches a store;
- limit payload types and sizes;
- avoid passive payload reads;
- avoid clearing content copied after the application's own write.

A reader rejects disallowed type requests before any store access. Pass a
reader to code that only needs restricted reads. Code with access to the
facade or underlying store can still read independently. The byte limit
applies to the selected representation after loading. It cannot bound the
memory UIKit uses to materialize data or verify the source of a paste.

A reader using `requiringSingleItem()` checks the item count before matching types.
A single item can still hold several representations or multiple values in one
string. Validate the selected value before using it. Custom stores must enforce
the count themselves through `SingleItemPasteboardReading`. The UIKit store
discards results when it detects a change. A replacement with the same item
count can go undetected while UIKit batches change-count updates.

For system paste controls, pass the complete provider array to
`ProtectedPasteboard.readString(from:policy:)`. A single-item policy counts
only the entries received. A provider can synthesize content or fail after
advertising a format. The byte limit applies after loading. Never log provider
errors verbatim, as they may contain private information. Cancel stale reads
when the field changes and validate the resulting text before use.

## Non-goals

ProtectedPasteboard cannot:

- make the general system pasteboard confidential;
- revoke data another process already read;
- guarantee removal at an exact wall-clock instant;
- replace Keychain or Secure Enclave storage;
- replace Managed Pasteboard policies supplied through device management;
- prevent runtime instrumentation on a compromised or jailbroken device;
- validate domain-specific values such as wallet addresses or IBANs unless the application supplies that validation.

The app pasteboard destination uses a unique named pasteboard. It is intended
for in-app workflows, but it is not a cryptographic isolation boundary. Apps
signed by the same team may share named pasteboards when they know the name.

Conditional cleanup checks the latest write ID on the same facade and store
before and after reading the change count. A successful nested write or clear
on that store invalidates cleanup for the overlapping operations. Custom
stores must finish mutations before invoking observers and leave the contents
unchanged if a replacement fails.

Cleanup remains best-effort. The facade cannot track direct store access or
writes through another facade. UIKit can batch change counts and offers no
atomic compare-and-clear operation. Another writer can change the contents
between the final check and removal. If conditional cleanup fails, avoid
retrying with an unconditional clear.

## Recommended classifications

| Data | Recommended policy |
| --- | --- |
| Public text | `.standard` |
| Wallet address, IBAN, transaction ID | `.sensitive` plus domain validation |
| One-time code | `.oneTimeCode` |
| Internal transient UI value | `.appPasteboard` |
| Seed phrase, private key, PIN, CVV | `.prohibited(reason:)` |
