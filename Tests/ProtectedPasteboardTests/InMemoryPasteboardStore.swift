//
//  InMemoryPasteboardStore.swift
//  ProtectedPasteboardTests
//
//  Created by Artem Zabihailo on 31.12.2026.
//

import ProtectedPasteboard
import UniformTypeIdentifiers

@MainActor
final class InMemoryPasteboardStore: PasteboardStore {
    var batchesChanges = false
    var readOverride: PasteboardItem.Representation?
    var readError: (any Error)?
    private var revision = 0
    private(set) var metadataReadCount = 0
    var changeCount: Int {
        metadataReadCount += 1
        return revision
    }

    private(set) var items: [PasteboardItem]
    private(set) var lastOptions: PasteboardWriteOptions?
    private(set) var writeCount = 0
    private(set) var selectiveReadCount = 0

    init(items: [PasteboardItem] = []) {
        self.items = items
    }

    func snapshot() -> PasteboardSnapshot {
        PasteboardSnapshot(
            changeCount: changeCount,
            items: items.map { item in
                PasteboardSnapshot.Item(types: item.representations.map(\.type))
            }
        )
    }

    func replaceItems(
        _ items: [PasteboardItem],
        options: PasteboardWriteOptions
    ) throws -> Int {
        self.items = items
        lastOptions = options
        writeCount += 1
        if !batchesChanges {
            revision += 1
        }
        return revision
    }

    func readFirstRepresentation(
        ofExactType type: UTType
    ) throws -> PasteboardItem.Representation? {
        selectiveReadCount += 1
        if let readError {
            throw readError
        }
        if let readOverride {
            return readOverride
        }
        return items
            .lazy
            .flatMap(\.representations)
            .first { representation in
                representation.type == type
            }
    }

    func removeAllItems() -> Int {
        items = []
        if !batchesChanges {
            revision += 1
        }
        return revision
    }

    func simulateExternalWrite(_ items: [PasteboardItem]) {
        self.items = items
        revision += 1
    }
}
