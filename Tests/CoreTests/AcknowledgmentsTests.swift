// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Twarge LLC

import CryptoKit
import Foundation
import Testing

/// The acknowledgments the About window shows (Resources/Acknowledgments.txt)
/// are made from the kernel's lock file by Scripts/make-notices.py; these
/// fail once the lock has moved on from the one they were made from, so a
/// dependency cannot change without its license changing with it.
@Suite struct AcknowledgmentsTests {
    static let root = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()

    static func read(_ path: String) throws -> String {
        try String(contentsOf: root.appending(path: path), encoding: .utf8)
    }

    /// Every package in the lock file, by name, version and source, one to a
    /// line, sorted, and their SHA-256: as `lock_fingerprint` in
    /// Scripts/make-notices.py works it out.
    static func lockPackages(_ lock: String) -> [String] {
        lock.components(separatedBy: "[[package]]").dropFirst().map { block in
            var fields = [String: String]()
            for line in block.split(separator: "\n") {
                for key in ["name", "version", "source"] where line.hasPrefix("\(key) = \"") {
                    fields[key] = String(line.dropFirst(key.count + 4).dropLast())
                }
            }
            return [fields["name"], fields["version"], fields["source"]].compactMap { $0 }.joined(separator: " ")
        }.sorted()
    }

    static func fingerprint(_ lines: [String]) -> String {
        SHA256.hash(data: Data(lines.joined(separator: "\n").utf8)).map { String(format: "%02x", $0) }.joined()
    }

    @Test func theyAreMadeFromTheLockFileAsItIs() throws {
        let notices = try Self.read("Resources/Acknowledgments.txt")
        let packages = Self.lockPackages(try Self.read("Kernel/Cargo.lock"))
        #expect(!packages.isEmpty)
        let recorded = notices.split(separator: "\n").first { $0.hasPrefix("lock: sha256:") }?.dropFirst("lock: sha256:".count)
        #expect(
            recorded.map(String.init) == Self.fingerprint(packages),
            "Kernel/Cargo.lock has changed since Resources/Acknowledgments.txt was made from it: run `make notices` and commit what it writes."
        )

        // And each crate they name is in the lock at the version they say.
        let locked = Set(packages.map { $0.split(separator: " ").prefix(2).joined(separator: " ") })
        let named = notices.split(separator: "\n").filter { $0.hasPrefix("=== crate ") }.map { $0.dropFirst("=== crate ".count) }
        #expect(named.count > 10)
        for crate in named {
            #expect(locked.contains(String(crate)), "\(crate) is acknowledged but not in Kernel/Cargo.lock: run `make notices`.")
        }
    }

    /// Each crate says which license texts are its, and each is there.
    @Test func everyCrateHasItsLicenseText() throws {
        let notices = try Self.read("Resources/Acknowledgments.txt")
        let blocks = notices.components(separatedBy: "\n=== ").dropFirst()
        let texts = Set(blocks.filter { $0.hasPrefix("text ") }.compactMap { $0.split(separator: " ").dropFirst().first.map(String.init) })
        for block in blocks where block.hasPrefix("crate ") {
            let numbers = block.split(separator: "\n").first { $0.hasPrefix("texts: ") }?.dropFirst("texts: ".count).split(separator: " ") ?? []
            #expect(!numbers.isEmpty, "\(block.prefix(while: { $0 != "\n" })) has no license text.")
            for number in numbers { #expect(texts.contains(String(number))) }
        }
    }

    /// The file goes in the application, on the Mac and on an iPad, and so
    /// with the Quick Look extensions inside it, which link the kernel too.
    @Test func theApplicationCarriesThem() throws {
        let project = try Self.read("Dimensional.xcodeproj/project.xcproj")
        #expect(project.contains(#"{ "path": "Acknowledgments.txt", "target-membership": [ "Dimensional/resources" ] }"#))
    }
}
