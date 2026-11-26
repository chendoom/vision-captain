// SPDX-License-Identifier: AGPL-3.0-or-later
// SPDX-FileCopyrightText: 2026 Chendoom
#include "opened.hpp"

#include <libchiaking/version.hpp>
#include <array>
#include <cstring>
#include <mutex>
#include <string>
#include <utility>

#include "vc_remote_play.h"

namespace vcrp {

namespace {
auto slot() -> std::shared_ptr<Opened>& {
  static auto* const held = new std::shared_ptr<Opened>;
  return *held;
}
auto guard() -> std::mutex& {
  static auto* const mutex = new std::mutex;
  return *mutex;
}
}  // namespace

Opened::Opened(const std::string& directory, std::string_view saved, vcrp_save_callback save, void* context)
    : vault_(saved, save, context), records_(directory + "/records") {
  auto opened = libchiaking::ChiakiNg::open(
      platform_.factory(), libchiaking::ChiakiNg::Stores{vault_, vault_, datacenters_, nullptr, records_});
  if (!opened) return;
  chiaki_.emplace(std::move(opened.value()));
  // Bring back the people and consoles kept from earlier runs.
  static_cast<void>(chiaki_->users().welcome_back());
  static_cast<void>(chiaki_->consoles().remember_saved());
}

auto Opened::player(std::uint64_t account) -> std::shared_ptr<libchiaking::users::PsUser> {
  return account == 0 ? nullptr : users().find(libchiaking::AccountId{account});
}

auto Opened::console(const char* hardware_id) -> std::shared_ptr<libchiaking::consoles::Console> {
  if (hardware_id == nullptr) return nullptr;
  const auto id = libchiaking::consoles::HardwareId::parse(hardware_id);
  return id ? consoles().find(*id) : nullptr;
}

auto Opened::open(const std::string& directory, std::string_view saved, vcrp_save_callback save, void* context)
    -> bool {
  const std::lock_guard lock(guard());
  if (slot()) return true;
  auto opening = std::make_shared<Opened>(directory, saved, save, context);
  if (!opening->chiaki_) return false;
  slot() = std::move(opening);
  return true;
}

auto Opened::shared() -> std::shared_ptr<Opened> {
  const std::lock_guard lock(guard());
  return slot();
}

void Opened::close() {
  std::shared_ptr<Opened> closing;
  {
    const std::lock_guard lock(guard());
    closing = std::exchange(slot(), nullptr);
  }
  // A search or a call still finishing holds this core a little longer.
  // From here on it saves nothing.
  if (closing) closing->vault().retire();
}

}  // namespace vcrp

extern "C" {

bool vcrp_open(const char* directory) { return vcrp_open_saved(directory, nullptr, nullptr, nullptr); }

bool vcrp_open_saved(const char* directory, const char* saved, vcrp_save_callback save, void* context) {
  if (directory == nullptr) return false;
  try {
    return vcrp::Opened::open(directory, saved == nullptr ? std::string_view{} : std::string_view{saved}, save,
                              context);
  } catch (...) {
    return false;
  }
}

void vcrp_close(void) { vcrp::Opened::close(); }

bool vcrp_is_open(void) { return vcrp::Opened::shared() != nullptr; }

size_t vcrp_recent_http_calls(char* text, size_t size) {
  if (text == nullptr || size == 0) return 0;
  text[0] = '\0';
  try {
    const auto opened = vcrp::Opened::shared();
    if (!opened) return 0;
    static constexpr std::array<std::string_view, 8> errors{"cancelled",    "timed out",         "invalid url",
                                                             "tls trust failed", "proxy failed", "disconnected",
                                                             "response too large", "unsupported"};
    const auto snapshot = opened->chiaki().http_calls().snapshot();
    std::string lines;
    const auto& calls = snapshot.calls;
    const std::size_t first = calls.size() > 8 ? calls.size() - 8 : 0;
    for (std::size_t index = first; index < calls.size(); ++index) {
      const auto& call = *calls[index];
      lines += std::string{call.label()} + " " + std::string{call.base()} + " -> ";
      if (const auto status = call.status()) {
        lines += std::to_string(*status);
      } else if (const auto error = call.transport_error()) {
        const auto number = static_cast<std::size_t>(*error);
        lines += number < errors.size() ? std::string{errors[number]} : std::to_string(number);
      } else {
        lines += "no answer";
      }
      lines += " (" + std::to_string(call.duration().count() / 1000) + " ms)\n";
    }
    const auto length = lines.size() < size - 1 ? lines.size() : size - 1;
    std::memcpy(text, lines.data(), length);
    text[length] = '\0';
    return length;
  } catch (...) {
    return 0;
  }
}

const char* vcrp_core_version(void) {
  static const auto* const text = [] {
    const auto version = libchiaking::Version::current();
    auto built = version.text();
    if (!version.commit().empty()) built += " (" + std::string(version.commit().substr(0, 7)) + ")";
    // This build's core is not upstream's as it stands: RemotePlay/build.zsh
    // applies the patches in RemotePlay/patches before building it.
#if VCRP_PATCH_COUNT > 0
    built += " + " + std::to_string(VCRP_PATCH_COUNT) + (VCRP_PATCH_COUNT == 1 ? " patch" : " patches") +
             " by Vision Captain";
#endif
    return new std::string(std::move(built));
  }();
  return text->c_str();
}

}  // extern "C"
