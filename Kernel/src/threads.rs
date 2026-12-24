// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Twarge LLC

//! Threads that work as urgently as the thread that wants them.
//!
//! On Apple's systems a thread std spawns runs at the default quality of
//! service, whatever the thread that spawned it runs at. A study the user is
//! waiting on is asked for at a higher class than that, and it waits for its
//! threads to finish: the system would have a thread that matters more
//! waiting on threads it takes to matter less, which it may set aside for
//! other work meanwhile. Each thread spawned here takes the class of the
//! thread that spawns it.

use std::thread::{Scope, ScopedJoinHandle};

/// Spawns `work` in `scope`, at the quality of service of the thread that spawns it.
pub fn spawn<'scope, 'env, T: Send + 'scope>(
    scope: &'scope Scope<'scope, 'env>, work: impl FnOnce() -> T + Send + 'scope,
) -> ScopedJoinHandle<'scope, T> {
    let class = qos::current();
    scope.spawn(move || {
        qos::adopt(class);
        work()
    })
}

#[cfg(target_vendor = "apple")]
mod qos {
    /// A `qos_class_t`.
    pub type Class = u32;
    /// `QOS_CLASS_UNSPECIFIED`: a thread no class was asked for, left as it is.
    const UNSPECIFIED: Class = 0;

    unsafe extern "C" {
        fn qos_class_self() -> Class;
        fn pthread_set_qos_class_self_np(class: Class, relative_priority: i32) -> i32;
    }

    /// The class the calling thread runs at.
    pub fn current() -> Class {
        unsafe { qos_class_self() }
    }

    /// Has the calling thread run at `class`.
    pub fn adopt(class: Class) {
        if class != UNSPECIFIED {
            unsafe { pthread_set_qos_class_self_np(class, 0) };
        }
    }
}

#[cfg(not(target_vendor = "apple"))]
mod qos {
    pub type Class = ();
    pub fn current() -> Class {}
    pub fn adopt(_: Class) {}
}

#[cfg(all(test, target_vendor = "apple"))]
mod tests {
    use super::{qos, spawn};

    #[test]
    fn a_thread_works_at_the_class_of_the_thread_that_spawned_it() {
        const USER_INITIATED: qos::Class = 0x19;
        std::thread::scope(|scope| {
            let spawner = scope.spawn(|| {
                qos::adopt(USER_INITIATED);
                std::thread::scope(|inner| spawn(inner, qos::current).join().unwrap())
            });
            assert_eq!(spawner.join().unwrap(), USER_INITIATED);
        });
    }
}
