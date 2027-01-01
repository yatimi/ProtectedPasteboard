//
//  SingleItemPasteboardReading.swift
//  ProtectedPasteboard
//
//  Created by Artem Zabihailo on 31.12.2026.
//

import UniformTypeIdentifiers

/// A store that can check the source item count as part of a selective read.
@MainActor
public protocol SingleItemPasteboardReading: PasteboardStore {
    /// Reads the exact representation of the sole item, or returns `nil` for
    /// an empty source or an unavailable representation.
    ///
    /// Count all items before matching types or loading data. Multiple formats
    /// of the same item count once. Use fresh observations for each read.
    ///
    /// - Throws: ``PasteboardReadPolicy/ItemSelectionError/multipleItems`` for
    ///   multiple items, or ``PasteboardReadPolicy/ItemSelectionError/sourceChanged``
    ///   if a change is detected while selecting or loading the representation.
    func readRepresentationFromSingleItem(
        ofExactType type: UTType
    ) throws -> PasteboardItem.Representation?
}

extension SingleItemPasteboardReading {
    // Recheck both observations because a store may batch change-count updates.
    func readStableSingleItem(
        numberOfItems: () -> Int,
        hasExactType: () -> Bool,
        load: () throws -> PasteboardItem.Representation?
    ) throws -> PasteboardItem.Representation? {
        let initialChangeCount = changeCount
        let count = numberOfItems()
        guard count != 0 else {
            return nil
        }
        guard count == 1 else {
            throw PasteboardReadPolicy.ItemSelectionError.multipleItems
        }

        func checkSource() throws {
            guard numberOfItems() == 1, changeCount == initialChangeCount else {
                throw PasteboardReadPolicy.ItemSelectionError.sourceChanged
            }
        }

        let isAvailable = hasExactType()
        try checkSource()
        guard isAvailable else {
            return nil
        }

        let representation = try load()
        try checkSource()
        return representation
    }
}
