// SPDX-License-Identifier: AGPL-3.0-or-later
// SPDX-FileCopyrightText: 2026 Chendoom
import Foundation
import RemotePlayNotices
import Testing

@Suite struct RemotePlayNoticesTests {
    @Test func theLicenceTextsGoWithTheLibrary() throws {
        let folder = try #require(RemotePlayNotices.folder)
        let expected = [
            "ThirdParty/chiaki-ng-core/LICENSE",
            "ThirdParty/chiaki-ng-core/MODIFIED.txt",
            "ThirdParty/openssl/LICENSE.txt",
            "ThirdParty/curl/COPYING",
            "ThirdParty/nghttp2/COPYING",
            "ThirdParty/opus/COPYING",
            "ThirdParty/chiaki-ng-core/lib/README.md",
            "LICENSE",
        ]
        for path in expected {
            let text = try String(contentsOf: folder.appendingPathComponent(path), encoding: .utf8)
            #expect(!text.isEmpty, "\(path) is empty")
        }
    }
}
