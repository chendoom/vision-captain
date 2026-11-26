// SPDX-License-Identifier: AGPL-3.0-or-later
// SPDX-FileCopyrightText: 2026 Chendoom
import Foundation

/// The licence texts that go with Remote Play, carried inside each app.
///
/// `RemotePlay/build.zsh` fills the `Licences` folder beside this file: the
/// texts for chiaki-ng's core and the libraries built into
/// `VCRemotePlay.xcframework`, the patches that mark the core as modified, and
/// Vision Captain's own licence. `RemotePlayKit` depends on this target, so
/// every app that links Remote Play ships them.
public enum RemotePlayNotices {
    /// The folder of licence texts in the app, or nil if it is missing.
    public static var folder: URL? {
        Bundle.module.url(forResource: "Licences", withExtension: nil)
    }
}
