// SPDX-License-Identifier: AGPL-3.0-or-later
// SPDX-FileCopyrightText: 2026 Chendoom
import RemotePlayKit
import StoreKit
import SwiftUI
import VisionHDMICore

/// The end of the left section, in both apps: a beer for whoever made it, and
/// Chendoom's other apps. Vision Captain is free, so this is how it pays its
/// way (decided 15 Nov 2026). The tip shows only once the App Store has it.
struct SupportSection: View {
    @Environment(PlatformScreen.self) private var screen
    @Environment(\.purchase) private var purchase
    @Environment(\.openURL) private var openURL
    @State private var jar = TipJar.shared
    @State private var showsLicences = false

    var body: some View {
        let catalogue = screen.catalogue
        VStack(alignment: .leading, spacing: 12) {
            if let price = jar.displayPrice {
                Divider()
                heading(catalogue.text(.tipHeading))
                VStack(alignment: .leading, spacing: 8) {
                    Text(catalogue.text(.tipText))
                        .font(.callout)
                        .foregroundStyle(.secondary)
                    Button {
                        guard let product = jar.product else { return }
                        Task { await jar.buy(product, with: purchase) }
                    } label: {
                        Text("🍺 " + catalogue.text(.tipButton, value: price))
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.large)
                    .disabled(jar.state == .buying)
                    if let words = statusWords(catalogue) {
                        Wrapped(words)
                            .font(.callout.weight(jar.state == .thanked ? .semibold : .regular))
                            .foregroundStyle(jar.state == .thanked ? Color.green : Color.secondary)
                    }
                }
            }
            if !catalogue.moreApps.isEmpty {
                Divider()
                heading(catalogue.text(.moreAppsHeading))
                VStack(spacing: 4) {
                    ForEach(catalogue.moreApps) { app in
                        Button {
                            if let url = app.url { openURL(url) }
                        } label: {
                            MoreAppRow(app: app)
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            if let source = catalogue.sourceCode ?? Catalogue.builtIn.sourceCode {
                Divider()
                heading(catalogue.text(.sourceHeading))
                Wrapped(catalogue.text(.sourceText, value: Self.versionAndBuild))
                    .font(.callout)
                    .foregroundStyle(.secondary)
                HStack(spacing: 16) {
                    Button(catalogue.text(.sourceButton)) { openURL(source.url) }
                    Button(catalogue.text(.licencesButton)) { showsLicences = true }
                }
                .sheet(isPresented: $showsLicences) { LicencesView(catalogue: catalogue) }
                #if DEBUG
                // `--licences`: the licences open at launch, for a screenshot.
                .task { if ProcessInfo.processInfo.arguments.contains("--licences") { showsLicences = true } }
                #endif
            }
            // The platforms and makers named here are other companies'.
            Wrapped(catalogue.text(.notAffiliated))
                .font(.caption)
                .foregroundStyle(.secondary)
                .padding(.top, 4)
        }
        .task { await jar.load() }
    }

    /// Which build this is, so its source can be told from another's.
    private static var versionAndBuild: String {
        let info = Bundle.main.infoDictionary
        return "\(info?["CFBundleShortVersionString"] as? String ?? "?") (\(info?["CFBundleVersion"] as? String ?? "?"))"
    }

    private func statusWords(_ catalogue: Catalogue) -> String? {
        switch jar.state {
        case .thanked: catalogue.text(.tipThanks)
        case .pending: catalogue.text(.tipPending)
        case .failed: catalogue.text(.tipFailed)
        case .loading, .unavailable, .ready, .buying: nil
        }
    }

    private func heading(_ words: String) -> some View {
        Text(words.uppercased())
            .font(.caption.weight(.semibold))
            .foregroundStyle(.secondary)
            .accessibilityAddTraits(.isHeader)
    }
}

/// One of Chendoom's apps: its icon, name and what it does, opening its App Store page.
private struct MoreAppRow: View {
    let app: MoreApp

    var body: some View {
        HStack(spacing: 10) {
            icon
                .frame(width: 36, height: 36)
                .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 1) {
                Text(app.name)
                    .font(.callout.weight(.semibold))
                Wrapped(app.blurb)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 4)
            Image(systemName: "arrow.up.forward.app")
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)
        }
        .padding(.vertical, 4)
        .contentShape(.rect)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isLink)
    }

    @ViewBuilder
    private var icon: some View {
        #if os(macOS)
        if let image = NSImage(named: "MoreApp-\(app.id)") {
            Image(nsImage: image).resizable()
        } else {
            placeholder
        }
        #else
        if let image = UIImage(named: "MoreApp-\(app.id)") {
            Image(uiImage: image).resizable()
        } else {
            placeholder
        }
        #endif
    }

    private var placeholder: some View {
        Image(systemName: "app.fill")
            .resizable()
            .foregroundStyle(.secondary)
    }
}

/// The one tip: a beer, a consumable in App Store Connect. Nothing is
/// unlocked by it, so a finished purchase only says thank you.
@MainActor
@Observable
final class TipJar {
    static let productID = "dev.chendoom.visioncaptain.beer"
    static let shared = TipJar()

    enum State: Equatable {
        case loading, unavailable, ready, buying, pending, thanked, failed
    }

    private(set) var state = State.loading
    /// Nil until the App Store has it, such as before the product exists.
    private(set) var product: Product?
    /// A price shown with no product, for screenshots in a debug build.
    var samplePrice: String?

    /// The tip's price, once there's one to show.
    var displayPrice: String? { product?.displayPrice ?? samplePrice }
    @ObservationIgnored private var updates: Task<Void, Never>?

    private init() {
        // A purchase that finishes later, such as one Ask to Buy approves, or
        // one left unfinished when the app closed.
        updates = Task { [weak self] in
            for await result in Transaction.updates {
                guard case .verified(let transaction) = result else { continue }
                await transaction.finish()
                if transaction.productID == Self.productID { self?.state = .thanked }
            }
        }
    }

    func load() async {
        guard product == nil, state != .unavailable else { return }
        let found = try? await Product.products(for: [Self.productID]).first
        product = found
        if state == .loading { state = found == nil ? .unavailable : .ready }
    }

    func buy(_ product: Product, with purchase: PurchaseAction) async {
        guard state != .buying else { return }
        state = .buying
        do {
            switch try await purchase(product) {
            case .success(.verified(let transaction)):
                await transaction.finish()
                state = .thanked
            case .success(.unverified):
                state = .failed
            case .pending:
                state = .pending
            case .userCancelled:
                state = .ready
            @unknown default:
                state = .ready
            }
        } catch {
            state = .failed
        }
    }
}
