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

Methods whose names end in `AfterUserAction` read a live store. Call them only
after an explicit user interaction. The library cannot prove that an
interaction occurred. When the system supplies item providers for a paste
action, use ``ProtectedPasteboard/readString(from:policy:)`` with those providers.

Create a ``ProtectedPasteboard/Reader`` to restrict the types a caller can
request and the bytes returned by each read. Creating the reader does not
inspect the pasteboard. Each allowed request reads current content and may
trigger a permission prompt.

Type conformance authorizes a request. By default, the store selects the
first item advertising the exact identifier, including representations UIKit
may synthesize. UIKit may load data before the reader can reject an oversized
representation.

### Single-item reads

Use ``PasteboardReadPolicy/requiringSingleItem()`` when accepting one match
from a larger paste could select unintended data. Stores must count all items
before matching types. One item with both HTML and UTF-8 is eligible. A text
item and a separate image cause the read to fail. An empty source returns
`nil`. Check the value in your app because a single item can still contain
multiple addresses or conflicting representations.

The reader relies on ``SingleItemPasteboardReading`` to check the source during
the read. An unsupported store fails without a fallback. The UIKit adapter
uses fresh metadata and checks the item count and change count before and
after loading. An observed change discards the result. Wait for another user
action before retrying. UIKit can delay change-count updates, so a replacement
with the same item count may escape detection. These checks cannot authenticate
the source or provide an atomic snapshot.

### Item providers

Pass the full array from the paste action. A single-item policy counts the
entries it receives, including duplicates. The system or the caller may have
filtered the original set. Checking the current pasteboard would observe a
different point in time. The provider path never consults a store.

An exact registration only tells you what the provider offers. For example,
a URL can also supply UTF-8 text. The provider can generate data on demand,
load a file into memory, or fail before delivering bytes. The byte limit
applies after loading and before decoding. It cannot bound peak memory.

Cancellation ends the wait and requests cancellation of an active load.
The provider may continue working. Without a reply or cancellation the task
can remain suspended. Discard stale results after the user edits a field or
leaves the screen. Keep provider errors and their metadata out of logs.
See <doc:PastingText> for an example.

## Cleanup races

Conditional cleanup checks the receipt's write ID before and after reading
the store's change count. The ID distinguishes consecutive writes through
one facade even when UIKit batches count updates. A change to the observed
count prevents cleanup, including delayed updates.

The facade suspends conditional cleanup while a write or clear is in progress
on the same store. If a callback successfully writes or clears that store
through the facade, the order of the changes is ambiguous. The facade then
discards the previous ID and both operations' receipts lose cleanup rights.
A failed replacement with no nested change preserves the previous receipt.
This tracking follows the store instance even if both destinations share it.

UIKit does not offer an atomic compare-and-clear operation, so cleanup remains
best-effort if another process writes during that final operation.
