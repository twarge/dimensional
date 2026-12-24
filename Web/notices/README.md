# The licenses of what comes with the languages

A file for each library that `dimensional.wasm` is linked with and the app is not: Swift's own, Rust's and C's. Each is as an entry of the app's `Resources/Acknowledgments.txt`, and after an empty line its license, word for word. `../make-guide.py` puts them after the app's in the pages' Licenses; [../README.md](../README.md#the-licenses) says how to see what the module is linked with.

| File | Taken from |
| --- | --- |
| `swift.txt`, `uuid.txt` | swiftlang/swift-foundation at swift-6.4.4-RELEASE: `LICENSE.md`, the same as Swift's and Collections', and the head of `Sources/_FoundationCShims/uuid.c` |
| `rust.txt`, `unicode.txt` | what Rust 1.99.1 installs in `share/doc/rust` |
| `compiler-builtins.txt`, `libm.txt` | rust-lang/rust at 1.99.1 and rust-lang/libm: `LICENSE.txt` |
| `wasi-libc.txt`, `musl.txt`, `cloudlibc.txt`, `fts.txt`, `llvm.txt` | WebAssembly/wasi-libc: `LICENSE` and the files it names; under musl's, the notice its `jn.c` asks to have kept |
