// SPDX-License-Identifier: AGPL-3.0-or-later
// SPDX-FileCopyrightText: 2026 Chendoom
#pragma once

#include <cstring>
#include <libchiaking/consoles.hpp>
#include <string_view>

#include "vc_remote_play.h"

namespace vcrp {

/// Copies text into a C field, cut short if need be, never mid-character.
template <std::size_t Size>
void copy_text(char (&field)[Size], std::string_view text) {
  auto length = text.size() < Size - 1 ? text.size() : Size - 1;
  while (length > 0 && length < text.size() && (static_cast<unsigned char>(text[length]) & 0xC0U) == 0x80U) --length;
  std::memcpy(field, text.data(), length);
  field[length] = '\0';
}

/// What the app is told about one console.
auto facts_of(const libchiaking::consoles::Console& console) -> vcrp_console;

}  // namespace vcrp
