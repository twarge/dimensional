# gcs, as kept here

This is the library of [cad-rs/gcs](https://github.com/cad-rs/gcs), a geometric
constraint solver, copied as it was at commit
`ca9105f0311243a523dfb3b7ae304f252058ecd6` (21 December 2026, one commit past the
tag of version 0.6.0).
It is licensed MIT or Apache-2.0, at the user's choice: see `LICENSE`,
`LICENSE-MIT` and `LICENSE-APACHE`.

It is the only constraint solver in Dimensional. Its sketches solve the
sketches (`Kernel/src/solve.rs`), and its rigid-pose family (`gcs::rigid3d`)
settles each mated thing (`Kernel/src/placement.rs`) and moves all of them while
one is dragged (`Kernel/src/assembly.rs`): see `docs/design/assembly.md` and
`docs/design/sketching.md`. Its sketches in space (`gcs::space3d`) are not used.

It is a copy and not a dependency fetched by revision because the project is
young, its history is short and its interface is still moving: a document has
to go on opening as it does whatever becomes of the repository.

What is here: `src/` whole, but for `src/bin/` (two tools that need the
`serde` feature), and the licenses. What is not: the tests, the benchmarks,
the examples, the tools and the bindings for other languages. `Cargo.toml` is
cut down to the library and its one dependency, `glam`; the optional features
(`serde`, `schema`, `rayon`) are left out with it, so the code behind them is
not built.

Nothing in `src/` is changed. To take a later revision, copy its `src/` over
this one again, without `src/bin/`, and run the kernel's tests
(`make kernel`), which include the drags an assembly has to get right, and the
app's (`make test`), which build and save every example. Versions break one
another's callers: each has added kinds to the enums that are matched on.

## Known here

At this commit a drag of bodies that stand exactly square to the axes, mated
plane to plane and free to tilt together, is refused at every step
(`SolveStatus::BranchFlip`, nothing moved): `follow::Linear::leads_to` scales
each column of the Jacobian by its own length after the step, and a column
that was exactly zero before it then reads as a change of the whole, however
short the step. `Kernel/src/assembly.rs` works around it from outside, by
handing over every pose under one fixed turn (`askew`); its test
`things_square_to_the_axes_are_moved` fails without that. When a later commit
is brought in, try the test with the turn taken out (at 0.6.0 it still fails).
