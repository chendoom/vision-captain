// SPDX-License-Identifier: AGPL-3.0-or-later
// SPDX-FileCopyrightText: 2026 Chendoom
// Part of Vision Captain's Remote Play, which builds on chiaki-ng's core.
import RemotePlayCenterKit

// Remote Play's centre and its settings live in the package
// (Core/Sources/RemotePlayCenterKit), where its tests can reach them. These
// names let every file of both apps go on using them as before.
typealias RemotePlayCenter = RemotePlayCenterKit.RemotePlayCenter
typealias RemotePlaySettings = RemotePlayCenterKit.RemotePlaySettings
