// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Twarge LLC

import Foundation
import os

/// Says when something in a document's package changes on disk: a `git
/// pull` in the folder it is kept in, an editor saving `model.cadmium`, another
/// copy of Dimensional.
///
/// It is told of everything, the document's own saves included, and a
/// moment after the last of a burst — a checkout changes many files — it
/// says so once. Whether what is on disk is then any different from what
/// the document last read or wrote is for the document to see.
final class PackageWatcher: NSObject, NSFilePresenter, Sendable {
    let presentedItemURL: URL?
    let presentedItemOperationQueue: OperationQueue
    private let changed: @MainActor @Sendable () async -> Void
    private let pending = OSAllocatedUnfairLock<Task<Void, Never>?>(initialState: nil)

    init(_ url: URL, changed: @escaping @MainActor @Sendable () async -> Void) {
        presentedItemURL = url
        let queue = OperationQueue()
        queue.maxConcurrentOperationCount = 1
        presentedItemOperationQueue = queue
        self.changed = changed
        super.init()
        NSFileCoordinator.addFilePresenter(self)
    }

    func stop() {
        NSFileCoordinator.removeFilePresenter(self)
        pending.withLock {
            $0?.cancel()
            $0 = nil
        }
    }

    func presentedItemDidChange() { settle() }
    func presentedSubitemDidChange(at url: URL) { settle() }
    func presentedSubitemDidAppear(at url: URL) { settle() }
    func presentedSubitem(at oldURL: URL, didMoveTo newURL: URL) { settle() }

    func accommodatePresentedSubitemDeletion(at url: URL, completionHandler: @escaping @Sendable (Error?) -> Void) {
        settle()
        completionHandler(nil)
    }

    private func settle() {
        let changed = changed
        pending.withLock {
            $0?.cancel()
            $0 = Task {
                try? await Task.sleep(for: .milliseconds(500))
                guard !Task.isCancelled else { return }
                await changed()
            }
        }
    }
}
