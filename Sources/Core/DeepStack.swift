// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Twarge LLC

import Foundation

/// How deep a stack the threads made here have. Address space set aside:
/// only what is used is given memory.
private let deepStackBytes = 256 << 20

/// Does `work` on a thread of its own with a deep stack, as urgent as the
/// thread that waits for it, and gives back what it came to. Where no such
/// thread can be made, `work` is done where it was asked.
func onDeepStack<T>(_ work: @escaping () -> T) -> T {
    var result: T?
    guard let thread = startDeepThread(qos: qos_class_self(), { result = work() }) else { return work() }
    pthread_join(thread, nil)
    return result!
}

/// Starts `work` on a new thread with a deep stack, to be joined or
/// detached; nil, and `work` not done, where none can be made.
private func startDeepThread(qos: qos_class_t, _ work: @escaping () -> Void) -> pthread_t? {
    var attributes = pthread_attr_t()
    pthread_attr_init(&attributes)
    defer { pthread_attr_destroy(&attributes) }
    pthread_attr_setstacksize(&attributes, deepStackBytes)
    pthread_attr_set_qos_class_np(&attributes, qos, 0)
    let context = Unmanaged.passRetained(DeepStackJob(work)).toOpaque()
    var thread: pthread_t?
    let started = pthread_create(&thread, &attributes, { context in
        Unmanaged<DeepStackJob>.fromOpaque(context).takeRetainedValue().run()
        return nil
    }, context)
    guard started == 0, let thread else {
        Unmanaged<DeepStackJob>.fromOpaque(context).release()
        return nil
    }
    return thread
}

/// What a deep thread is handed to do.
private final class DeepStackJob {
    let run: () -> Void
    init(_ run: @escaping () -> Void) { self.run = run }
}

/// Runs an actor on a thread with a deep stack, where a task's own has half
/// a megabyte. The thread is made when there is something to do and ends
/// when there is nothing more, so an idle actor keeps none.
final class DeepStackExecutor: SerialExecutor, @unchecked Sendable {
    /// Guards everything below.
    private let lock = NSLock()
    private var waiting = [UnownedJob]()
    private var isRunning = false
    /// The thread running them, how urgent it is, and what raised it to
    /// that after it was made.
    private var thread: pthread_t?
    private var qos = QOS_CLASS_UNSPECIFIED
    private var raises = [pthread_override_t]()

    func enqueue(_ job: consuming ExecutorJob) {
        // A job's priority is the number of its quality of service.
        let asked = qos_class_t(rawValue: UInt32(job.priority.rawValue))
        let wanted = asked == QOS_CLASS_UNSPECIFIED ? QOS_CLASS_DEFAULT : asked
        let job = UnownedJob(job)
        lock.withLock {
            waiting.append(job)
            if isRunning {
                // What it waits behind is hurried along for it.
                guard let thread, wanted.rawValue > qos.rawValue else { return }
                raises.append(pthread_override_qos_class_start_np(thread, wanted, 0))
                qos = wanted
                return
            }
            isRunning = true
            qos = wanted
            // It takes the lock before anything else, so `thread` is set by
            // the time it ends.
            if let made = startDeepThread(qos: wanted, { self.drain() }) {
                pthread_detach(made)
                thread = made
            } else {
                DispatchQueue.global(qos: .userInitiated).async { self.drain() }
            }
        }
    }

    private func drain() {
        while let job = next() {
            autoreleasepool { job.runSynchronously(on: asUnownedSerialExecutor()) }
        }
    }

    /// The job that has waited longest; with none, the thread is done.
    private func next() -> UnownedJob? {
        lock.withLock {
            if !waiting.isEmpty { return waiting.removeFirst() }
            for raise in raises { pthread_override_qos_class_end_np(raise) }
            raises = []
            thread = nil
            isRunning = false
            return nil
        }
    }
}
