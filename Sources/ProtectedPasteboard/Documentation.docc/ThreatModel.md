# Threat Model

Understand what ProtectedPasteboard can and cannot protect.

## Security goals

ProtectedPasteboard centralizes pasteboard decisions that are otherwise easy to
scatter across an application. It can reject prohibited writes, select an
app-pasteboard destination, disable Universal Clipboard, request expiration,
limit payload size and types, and avoid overwriting content copied later during
best-effort cleanup.

## System pasteboard boundary

The general pasteboard is a sharing mechanism. Content written there may be
read by another application before its requested expiration. Disabling
Universal Clipboard prevents transfer to nearby devices; it does not make the
local system pasteboard confidential.

Use Keychain for credentials and cryptographic key material. Seed phrases,
private keys, PINs, and CVVs should normally use a prohibited policy.

## App pasteboard destination

The app pasteboard destination uses one unique named pasteboard shared by the
production facade. It is intended for in-app workflows and is not a
cryptographic boundary. Other apps signed by the same team may share named
pasteboards if they know the name.

## Reading

Methods whose names end in `AfterUserAction` are reminders for the caller. The
library cannot prove that an interaction occurred. Invoke them from a standard
paste action, `UIPasteControl` on iOS 16 or later, or an equivalent explicit
user interaction.

Create a ``ProtectedPasteboard/Reader`` to restrict the types a caller can
request and the bytes returned by each read. Creating the reader does not
inspect the pasteboard. Each allowed request reads current content and may
trigger a permission prompt.

Type conformance authorizes a request. The store still selects the first
item advertising the exact identifier, including representations UIKit may
synthesize. A read does not enforce a single-item pasteboard, authenticate
the source, or validate the meaning of the bytes. UIKit may load data before
the reader can reject an oversized representation.

## Cleanup races

Each facade tracks a unique ID for its latest successful write in each store.
Conditional cleanup checks this ID and the observed pasteboard change count.
The ID distinguishes consecutive writes even when UIKit batches count updates.
A change to the observed count prevents cleanup, including delayed updates.
UIKit does not offer an atomic compare-and-clear operation, so cleanup remains
best-effort if another process writes during that final operation.
