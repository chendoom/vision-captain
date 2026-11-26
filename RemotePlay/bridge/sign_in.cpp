// SPDX-License-Identifier: AGPL-3.0-or-later
// SPDX-FileCopyrightText: 2026 Chendoom
// Signing in to PlayStation Network with a code, to learn who plays.
#include <cstring>
#include <libchiaking/platform/runtime/stop_token.hpp>
#include <libchiaking/users.hpp>
#include <random>
#include <string>

#include "opened.hpp"
#include "vc_remote_play.h"

struct vcrp_sign_in {
  libchiaking::platform::StopSource stop;
};

namespace vcrp {
namespace {

using libchiaking::users::DeviceId;
using libchiaking::users::QrSignInOptions;
using libchiaking::users::QrSignInState;
using libchiaking::users::QrSignInStep;

auto step_of(QrSignInStep step) -> vcrp_sign_in_step {
  switch (step) {
    case QrSignInStep::preparing:
      return VCRP_SIGN_IN_PREPARING;
    case QrSignInStep::awaiting_approval:
      return VCRP_SIGN_IN_AWAITING_APPROVAL;
    case QrSignInStep::signing_in:
      return VCRP_SIGN_IN_SIGNING_IN;
    case QrSignInStep::signed_in:
      return VCRP_SIGN_IN_SIGNED_IN;
    case QrSignInStep::failed:
      break;
  }
  return VCRP_SIGN_IN_FAILED;
}

/// A random identifier in UUID form, version 4.
auto correlation_id() -> std::string {
  std::random_device device;
  std::uniform_int_distribution<unsigned> nibble{0, 15};
  constexpr std::string_view digits = "0123456789abcdef";
  std::string text = "xxxxxxxx-xxxx-4xxx-yxxx-xxxxxxxxxxxx";
  for (auto& character : text) {
    if (character == 'x') character = digits[nibble(device)];
    if (character == 'y') character = digits[8 + (nibble(device) & 3U)];
  }
  return text;
}

auto run(vcrp_sign_in& sign_in, const char* device_name, vcrp_sign_in_callback callback, void* context, int* error)
    -> std::uint64_t {
  const auto opened = Opened::shared();
  if (!opened) return 0;
  const auto device = DeviceId::generate(opened->platform().random());
  if (!device) return 0;
  QrSignInOptions options;
  if (device_name != nullptr && device_name[0] != '\0') options.device_name(device_name);
  if (!options.device_name_usable()) options = QrSignInOptions{};
  const auto signed_in = opened->users().sign_in_with_qr(
      *device, correlation_id(), sign_in.stop.token(),
      [&](const QrSignInState& state) {
        if (callback == nullptr) return;
        const std::string url{state.approval_url()};
        const std::string code{state.user_code()};
        callback(step_of(state.step()), url.c_str(), code.c_str(), context);
      },
      options);
  if (!signed_in) {
    if (error != nullptr) *error = static_cast<int>(signed_in.error().kind());
    return 0;
  }
  return signed_in.value()->account_id().value();
}

}  // namespace
}  // namespace vcrp

extern "C" {

vcrp_sign_in* vcrp_sign_in_create(void) { return new (std::nothrow) vcrp_sign_in; }

uint64_t vcrp_sign_in_run(vcrp_sign_in* sign_in, const char* device_name, vcrp_sign_in_callback callback,
                          void* context, int* error) {
  if (error != nullptr) *error = -1;
  if (sign_in == nullptr) return 0;
  try {
    return vcrp::run(*sign_in, device_name, callback, context, error);
  } catch (...) {
    return 0;
  }
}

void vcrp_sign_in_stop(vcrp_sign_in* sign_in) {
  if (sign_in != nullptr) sign_in->stop.request_stop();
}

void vcrp_sign_in_destroy(vcrp_sign_in* sign_in) { delete sign_in; }

bool vcrp_player_name(uint64_t player, char* name, size_t size) {
  if (name == nullptr || size == 0) return false;
  try {
    const auto opened = vcrp::Opened::shared();
    const auto user = opened ? opened->player(player) : nullptr;
    if (!user) return false;
    const auto& text = user->online_id();
    const auto length = text.size() < size - 1 ? text.size() : size - 1;
    std::memcpy(name, text.data(), length);
    name[length] = '\0';
    return true;
  } catch (...) {
    return false;
  }
}

}  // extern "C"
