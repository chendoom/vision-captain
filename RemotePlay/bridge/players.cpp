// SPDX-License-Identifier: AGPL-3.0-or-later
// SPDX-FileCopyrightText: 2026 Chendoom
// The people who play, pairing them with a console, and waking it.
#include <libchiaking/consoles.hpp>
#include <libchiaking/users.hpp>
#include <string_view>

#include "opened.hpp"
#include "text.hpp"
#include "vc_remote_play.h"

namespace vcrp {
namespace {

using libchiaking::AccountId;
using libchiaking::consoles::PairingFailure;
using libchiaking::consoles::PairingPin;

auto account_of(std::string_view text) -> std::optional<AccountId> {
  // Decimal first: a base64 id always holds a letter, "=" or a symbol, or
  // decodes to a different number than its digits read as.
  if (const auto decimal = AccountId::parse(text); decimal && text.find_first_not_of("0123456789") == text.npos)
    return decimal;
  return AccountId::from_base64(text);
}

auto result_of(const PairingFailure& failure) -> vcrp_pair_result {
  switch (failure.reason) {
    case PairingFailure::Reason::unreachable:
    case PairingFailure::Reason::address_not_for_generation:
      return VCRP_PAIR_UNREACHABLE;
    case PairingFailure::Reason::refused:
      return VCRP_PAIR_REFUSED;
    case PairingFailure::Reason::timed_out:
      return VCRP_PAIR_TIMED_OUT;
    case PairingFailure::Reason::cancelled:
      return VCRP_PAIR_CANCELLED;
    case PairingFailure::Reason::busy:
    case PairingFailure::Reason::session_playing:
      return VCRP_PAIR_BUSY;
    case PairingFailure::Reason::remote_play_disabled:
      return VCRP_PAIR_REMOTE_PLAY_DISABLED;
    case PairingFailure::Reason::unreadable_reply:
    case PairingFailure::Reason::malformed:
    case PairingFailure::Reason::not_saved:
    case PairingFailure::Reason::internet_pairing_missing:
    case PairingFailure::Reason::unanswered:
    case PairingFailure::Reason::not_available:
    case PairingFailure::Reason::needs_online_id:
      break;
  }
  return VCRP_PAIR_FAILED;
}

}  // namespace
}  // namespace vcrp

extern "C" {

uint64_t vcrp_add_player(const char* account_id, const char* name) {
  if (account_id == nullptr || name == nullptr) return 0;
  try {
    const auto opened = vcrp::Opened::shared();
    const auto account = vcrp::account_of(account_id);
    if (!opened || !account || account->value() == 0) return 0;
    if (opened->users().find(*account)) return account->value();
    const auto added = opened->users().add_home_user(*account, name);
    return added ? account->value() : 0;
  } catch (...) {
    return 0;
  }
}

uint64_t vcrp_first_player(void) {
  try {
    const auto opened = vcrp::Opened::shared();
    if (!opened) return 0;
    const auto everyone = opened->users().everyone();
    return everyone.empty() ? 0 : everyone.front()->account_id().value();
  } catch (...) {
    return 0;
  }
}

vcrp_pair_result vcrp_pair(uint64_t player, const char* console_hardware_id, const char* code) {
  try {
    const auto opened = vcrp::Opened::shared();
    if (!opened) return VCRP_PAIR_CORE_CLOSED;
    const auto user = opened->player(player);
    if (!user) return VCRP_PAIR_UNKNOWN_PLAYER;
    const auto console = opened->console(console_hardware_id);
    if (!console) return VCRP_PAIR_UNKNOWN_CONSOLE;
    auto pin = code == nullptr ? std::nullopt : vcrp::PairingPin::parse(code);
    if (!pin) return VCRP_PAIR_INVALID_CODE;
    const auto paired =
        opened->consoles().pair_at_home(*user, *console, std::move(*pin), libchiaking::platform::StopToken{});
    return paired ? VCRP_PAIR_PAIRED : vcrp::result_of(paired.error());
  } catch (...) {
    return VCRP_PAIR_FAILED;
  }
}

bool vcrp_remove_player(uint64_t player) {
  try {
    const auto opened = vcrp::Opened::shared();
    if (!opened || player == 0) return false;
    return opened->chiaki().sign_out(libchiaking::AccountId{player}).has_value();
  } catch (...) {
    return false;
  }
}

bool vcrp_player_signed_in(uint64_t player) {
  try {
    const auto opened = vcrp::Opened::shared();
    const auto user = opened ? opened->player(player) : nullptr;
    return user && user->has_psn_account() && user->is_signed_in();
  } catch (...) {
    return false;
  }
}

bool vcrp_account_consoles(uint64_t player, vcrp_account_console_callback callback, void* context) {
  try {
    const auto opened = vcrp::Opened::shared();
    const auto user = opened ? opened->player(player) : nullptr;
    if (!user || callback == nullptr) return false;
    const auto listed = opened->consoles().consoles_on_account(*user, libchiaking::consoles::Generation::ps5,
                                                               libchiaking::platform::StopToken{});
    if (!listed) return false;
    for (const auto& console : *listed) {
      vcrp_account_console facts{};
      vcrp::copy_text(facts.device_uid, console.device_uid().text());
      vcrp::copy_text(facts.name, console.name());
      facts.is_ps5 = console.generation() == libchiaking::consoles::Generation::ps5;
      facts.remote_play_enabled = console.remote_play_enabled();
      callback(&facts, context);
    }
    return true;
  } catch (...) {
    return false;
  }
}

vcrp_pair_result vcrp_pair_over_internet(uint64_t player, const vcrp_account_console* console) {
  try {
    const auto opened = vcrp::Opened::shared();
    if (!opened) return VCRP_PAIR_CORE_CLOSED;
    const auto user = opened->player(player);
    if (!user) return VCRP_PAIR_UNKNOWN_PLAYER;
    if (console == nullptr) return VCRP_PAIR_UNKNOWN_CONSOLE;
    const auto device = libchiaking::consoles::DeviceUid::parse(console->device_uid);
    if (!device) return VCRP_PAIR_UNKNOWN_CONSOLE;
    const auto which = libchiaking::consoles::AccountConsole::create(
        *device, console->name,
        console->is_ps5 ? libchiaking::consoles::Generation::ps5 : libchiaking::consoles::Generation::ps4,
        console->remote_play_enabled);
    if (!which) return VCRP_PAIR_UNKNOWN_CONSOLE;
    const auto paired =
        opened->consoles().pair_over_the_internet(*user, *which, nullptr, libchiaking::platform::StopToken{});
    return paired ? VCRP_PAIR_PAIRED : vcrp::result_of(paired.error());
  } catch (...) {
    return VCRP_PAIR_FAILED;
  }
}

int vcrp_nat_type(void) {
  try {
    const auto opened = vcrp::Opened::shared();
    if (!opened) return 0;
    const auto type = opened->play().nat_type();
    return type ? static_cast<int>(*type) : 0;
  } catch (...) {
    return 0;
  }
}

bool vcrp_forget_console(const char* console_hardware_id) {
  try {
    const auto opened = vcrp::Opened::shared();
    if (!opened) return false;
    const auto console = opened->console(console_hardware_id);
    return console && opened->consoles().forget(*console).has_value();
  } catch (...) {
    return false;
  }
}

bool vcrp_wake(uint64_t player, const char* console_hardware_id) {
  try {
    const auto opened = vcrp::Opened::shared();
    if (!opened) return false;
    const auto user = opened->player(player);
    const auto console = opened->console(console_hardware_id);
    if (!user || !console) return false;
    return console->wake_and_wait(*user, libchiaking::platform::StopToken{}).has_value();
  } catch (...) {
    return false;
  }
}

}  // extern "C"
