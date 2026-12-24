// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Twarge LLC

import SwiftUI

// The About window: the icon, the name, the version and build, the copyright
// and the license, as the system's About panel has them, with a link to the
// project and a button for the acknowledgments, the license of everything
// built into the application (Resources/Acknowledgments.txt, made from the
// kernel's lock file by Scripts/make-notices.py).
//
// It is a window of its own rather than the system's panel with its credits
// because the acknowledgments run to some fifty libraries, each with its
// license's text: the panel's credits are a few lines high, where a window
// of their own can list them to be run down by name and opened one by one,
// and the same view serves an iPad, which has no such panel.

/// What Resources/Acknowledgments.txt says: an entry for each thing built
/// into the application, and the license texts they name by number.
struct Acknowledgments {
    struct Entry: Identifiable {
        /// "application", "crate" or "data".
        var kind: String
        var name: String
        var version: String?
        var license = ""
        var source = ""
        var copyright: [String] = []
        var note: String?
        var texts: [Int] = []
        var id: String { "\(kind) \(name) \(version ?? "")" }
    }

    struct LicenseText {
        var number: Int
        var title: String
        var body: String
    }

    var entries: [Entry] = []
    var texts: [Int: LicenseText] = [:]

    /// The file in the application's bundle.
    static let bundled: Acknowledgments? = Bundle.main.url(forResource: "Acknowledgments", withExtension: "txt")
        .flatMap { try? String(contentsOf: $0, encoding: .utf8) }
        .map(Acknowledgments.init(parsing:))

    /// Its blocks each start with a line `=== kind name [version]`; an
    /// entry's lines after that are `key: value`, and a text's are a `used
    /// by` line and the text itself. What is before the first is a preamble.
    init(parsing file: String) {
        for block in file.components(separatedBy: "\n=== ").dropFirst() {
            var lines = block.components(separatedBy: "\n")
            let head = lines.removeFirst().split(separator: " ", maxSplits: 1).map(String.init)
            guard head.count == 2 else { continue }
            if head[0] == "text" {
                let words = head[1].split(separator: " ", maxSplits: 1)
                guard let number = words.first.flatMap({ Int($0) }) else { continue }
                let body = lines.drop { $0.hasPrefix("used by:") || $0.isEmpty }
                texts[number] = LicenseText(
                    number: number, title: words.count > 1 ? String(words[1]) : "License",
                    body: body.joined(separator: "\n").trimmingCharacters(in: .newlines)
                )
                continue
            }
            // A crate's name and version; data's and the application's name alone.
            var name = head[1]
            var version: String?
            if head[0] == "crate", let space = name.lastIndex(of: " ") {
                version = String(name[name.index(after: space)...])
                name = String(name[..<space])
            }
            var entry = Entry(kind: head[0], name: name, version: version)
            for line in lines {
                guard let colon = line.firstIndex(of: ":") else { continue }
                let value = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
                switch line[..<colon] {
                case "license": entry.license = value
                case "source": entry.source = value
                case "copyright": entry.copyright.append(value)
                case "note": entry.note = value
                case "texts": entry.texts = value.split(separator: " ").compactMap { Int($0) }
                default: break
                }
            }
            entries.append(entry)
        }
    }
}

/// The application's name, version, build and copyright, from its Info.plist.
enum AboutDetails {
    static func info(_ key: String) -> String? { Bundle.main.object(forInfoDictionaryKey: key) as? String }
    static var name: String { info("CFBundleDisplayName") ?? info("CFBundleName") ?? "Dimensional" }
    static var version: String {
        let version = info("CFBundleShortVersionString") ?? "?"
        guard let build = info("CFBundleVersion"), build != version else { return "Version \(version)" }
        return "Version \(version) (\(build))"
    }
    static var copyright: String { info("NSHumanReadableCopyright") ?? "Copyright © 2026 Twarge LLC" }
    static let project = URL(string: "https://github.com/twarge/dimensional")!

    @MainActor static var icon: Image? {
        #if os(macOS)
        return Image(nsImage: NSApplication.shared.applicationIconImage)
        #else
        // The file Info.plist names. The icon itself is in layers, and asked
        // for by its own name it stops the application.
        let icons = Bundle.main.object(forInfoDictionaryKey: "CFBundleIcons") as? [String: Any]
        let primary = icons?["CFBundlePrimaryIcon"] as? [String: Any]
        return (primary?["CFBundleIconFiles"] as? [String])?.last
            .flatMap { UIImage(named: $0) }
            .map { Image(uiImage: $0) }
        #endif
    }
}

/// Opens the About window: Dimensional ▸ About Dimensional.
struct AboutCommands: Commands {
    @Environment(\.openWindow) private var openWindow

    var body: some Commands {
        CommandGroup(replacing: .appInfo) {
            Button("About \(AboutDetails.name)") { openWindow(id: AboutView.window) }
        }
    }
}

struct AboutView: View {
    static let window = "about"
    #if os(macOS)
    @Environment(\.openWindow) private var openWindow
    #endif

    var body: some View {
        VStack(spacing: 0) {
            if let icon = AboutDetails.icon {
                icon.resizable().interpolation(.high).frame(width: 96, height: 96)
                #if os(iOS)
                    // The file is square: the system rounds it where it shows it.
                    .clipShape(RoundedRectangle(cornerRadius: 21.5, style: .continuous))
                #endif
                    .accessibilityHidden(true)
                    .padding(.bottom, 10)
            }
            Text(AboutDetails.name)
                .font(.title2.weight(.bold))
            Text(AboutDetails.version)
                .font(.callout)
                .foregroundStyle(.secondary)
                .textSelection(.enabled)
                .padding(.top, 2)
            VStack(spacing: 4) {
                Text(AboutDetails.copyright)
                Text("Licensed under the [Apache License 2.0](https://www.apache.org/licenses/LICENSE-2.0).")
                Link("github.com/twarge/dimensional", destination: AboutDetails.project)
            }
            .font(.callout)
            .multilineTextAlignment(.center)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.top, 14)
            acknowledgments
                .padding(.top, 16)
        }
        .padding(.horizontal, 28)
        .padding(.top, 22)
        .padding(.bottom, 22)
        .frame(width: 320)
    }

    @ViewBuilder private var acknowledgments: some View {
        #if os(macOS)
        Button("Acknowledgments") { openWindow(id: AcknowledgmentsView.window) }
        #else
        NavigationLink("Acknowledgments") { AcknowledgmentsView() }
        #endif
    }
}

/// Everything built into the application that came from elsewhere, with
/// its license: a row each, by name, version and license, opened for its
/// copyright, where it is from and its license's text, which can be
/// selected and copied.
struct AcknowledgmentsView: View {
    static let window = "acknowledgments"
    let acknowledgments: Acknowledgments? = .bundled
    @State private var search = ""

    var body: some View {
        Group {
            if let acknowledgments {
                list(acknowledgments)
            } else {
                ContentUnavailableView("No Acknowledgments", systemImage: "doc.questionmark",
                                       description: Text("Acknowledgments.txt is missing from the application."))
            }
        }
        .searchable(text: $search, prompt: "Library or license")
        .navigationTitle("Acknowledgments")
        #if os(macOS)
        .frame(minWidth: 520, minHeight: 360)
        #endif
    }

    private func list(_ acknowledgments: Acknowledgments) -> some View {
        let shown = acknowledgments.entries.filter(matches)
        return ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) {
                Text("Dimensional is licensed under the Apache License, Version 2.0, and built on the open-source software below, each used under the license it names.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.bottom, 12)
                section("Dimensional", shown.filter { $0.kind == "application" }, acknowledgments)
                section("Libraries", shown.filter { $0.kind == "crate" }, acknowledgments)
                section("Data", shown.filter { $0.kind == "data" }, acknowledgments)
            }
            .padding(20)
        }
    }

    @ViewBuilder
    private func section(_ title: String, _ entries: [Acknowledgments.Entry], _ acknowledgments: Acknowledgments) -> some View {
        if !entries.isEmpty {
            Text(title)
                .font(.headline)
                .padding(.top, 8)
                .padding(.bottom, 4)
            ForEach(entries) { entry in
                AcknowledgmentRow(entry: entry, texts: entry.texts.compactMap { acknowledgments.texts[$0] })
                Divider()
            }
        }
    }

    private func matches(_ entry: Acknowledgments.Entry) -> Bool {
        let search = search.trimmingCharacters(in: .whitespaces)
        guard !search.isEmpty else { return true }
        return ([entry.name, entry.license] + entry.copyright).contains { $0.localizedCaseInsensitiveContains(search) }
    }
}

private struct AcknowledgmentRow: View {
    let entry: Acknowledgments.Entry
    let texts: [Acknowledgments.LicenseText]
    @State private var open = false

    var body: some View {
        DisclosureGroup(isExpanded: $open) {
            VStack(alignment: .leading, spacing: 10) {
                ForEach(entry.copyright, id: \.self) { Text($0) }
                if let note = entry.note { Text(note).fixedSize(horizontal: false, vertical: true) }
                if let url = URL(string: entry.source.components(separatedBy: " ").first ?? ""), url.scheme == "https" {
                    Link(entry.source, destination: url)
                }
                ForEach(texts, id: \.number) { text in
                    VStack(alignment: .leading, spacing: 6) {
                        Text(text.title).font(.subheadline.weight(.semibold))
                        Text(text.body)
                            .font(.system(.caption, design: .monospaced))
                            .fixedSize(horizontal: false, vertical: true)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(10)
                            .background(.fill.quaternary, in: RoundedRectangle(cornerRadius: 6))
                    }
                }
            }
            .font(.callout)
            .textSelection(.enabled)
            .padding(.vertical, 8)
            .padding(.leading, 4)
        } label: {
            HStack(alignment: .firstTextBaseline) {
                Text(entry.name).fontWeight(.medium)
                if let version = entry.version { Text(version).foregroundStyle(.secondary).monospacedDigit() }
                Spacer(minLength: 12)
                Text(entry.license).foregroundStyle(.secondary).lineLimit(1)
            }
            .contentShape(Rectangle())
            .onTapGesture { withAnimation(.snappy) { open.toggle() } }
        }
        .padding(.vertical, 6)
    }
}

/// The two windows, the About window and its acknowledgments: on the Mac
/// each of its own, the one opened from the application menu; on an iPad
/// one, the acknowledgments pushed on the About window.
struct AboutScenes: Scene {
    var body: some Scene {
        #if os(macOS)
        Window("About \(AboutDetails.name)", id: AboutView.window) {
            AboutView()
                .windowMinimizeBehavior(.disabled)
        }
        .windowStyle(.hiddenTitleBar)
        .windowResizability(.contentSize)
        .restorationBehavior(.disabled)
        .defaultLaunchBehavior(.suppressed)
        .defaultPosition(.center)
        .commandsRemoved()

        Window("Acknowledgments", id: AcknowledgmentsView.window) {
            AcknowledgmentsView()
        }
        .defaultSize(width: 640, height: 680)
        .restorationBehavior(.disabled)
        .defaultLaunchBehavior(.suppressed)
        .commandsRemoved()
        #else
        WindowGroup("About \(AboutDetails.name)", id: AboutView.window) {
            NavigationStack {
                ScrollView { AboutView().frame(maxWidth: .infinity) }
            }
        }
        #endif
    }
}
