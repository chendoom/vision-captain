// SPDX-License-Identifier: AGPL-3.0-or-later
// SPDX-FileCopyrightText: 2026 Chendoom
import RemotePlayKit
import SwiftUI
import VisionHDMICore

/// Every licence text the app carries, each readable in full: Vision Captain's
/// own licence and how it applies, and the notices for chiaki-ng's core and
/// the libraries built into it. The licence asks that an app show these, and
/// how to read the licence, where people use it (decided 26 Nov 2026).
struct LicencesView: View {
    let catalogue: Catalogue
    @Environment(\.dismiss) private var dismiss
    private let documents = LicenceDocument.all()

    var body: some View {
        NavigationStack {
            List(documents) { document in
                NavigationLink(document.title) {
                    ScrollView {
                        Text(document.text)
                            .font(.system(.footnote, design: .monospaced))
                            .textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding()
                    }
                    .navigationTitle(document.title)
                }
            }
            .navigationTitle(catalogue.text(.licencesTitle))
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button(catalogue.text(.licencesDone)) { dismiss() }
                }
            }
        }
        #if os(macOS)
        .frame(minWidth: 640, minHeight: 520)
        #endif
    }
}

/// One text file from the app's licence folder.
struct LicenceDocument: Identifiable {
    let id: String
    let title: String
    let text: String

    /// Vision Captain's own first, then each library's, by name.
    static func all(in folder: URL? = RemotePlay.noticesFolder) -> [LicenceDocument] {
        guard let folder, let walk = FileManager.default.enumerator(at: folder, includingPropertiesForKeys: [.isRegularFileKey]) else { return [] }
        var found: [LicenceDocument] = []
        for case let file as URL in walk {
            guard (try? file.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true,
                  let text = try? String(contentsOf: file, encoding: .utf8) else { continue }
            // Both resolved: the bundle can sit under a link, such as /var for /private/var.
            let base = folder.resolvingSymlinksInPath().path + "/"
            let path = file.resolvingSymlinksInPath().path.replacingOccurrences(of: base, with: "")
            found.append(LicenceDocument(id: path, title: title(for: path), text: text))
        }
        return found.sorted { (rank($0.id), $0.title.lowercased()) < (rank($1.id), $1.title.lowercased()) }
    }

    private static let own = ["LICENSE": "Vision Captain: GNU Affero General Public License", "LICENSING.md": "Vision Captain: how it is licensed", "third-party.md": "Third-party notices", "Apache-2.0.txt": "Apache License 2.0"]
    private static let names = ["chiaki-ng-core": "chiaki-ng's core", "openssl": "OpenSSL", "curl": "curl", "nghttp2": "nghttp2", "opus": "Opus"]

    private static func rank(_ path: String) -> Int {
        ["LICENSE", "LICENSING.md", "third-party.md"].firstIndex(of: path) ?? (path.hasPrefix("ThirdParty/") ? 4 : 3)
    }

    /// "ThirdParty/openssl/LICENSE.txt" reads "OpenSSL: LICENSE.txt".
    private static func title(for path: String) -> String {
        if let mine = own[path] { return mine }
        let parts = path.split(separator: "/").map(String.init)
        guard parts.first == "ThirdParty", parts.count >= 3 else { return path }
        return (names[parts[1]] ?? parts[1]) + ": " + parts.dropFirst(2).joined(separator: "/")
    }
}
