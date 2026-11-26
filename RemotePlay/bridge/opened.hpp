// SPDX-License-Identifier: AGPL-3.0-or-later
// SPDX-FileCopyrightText: 2026 Chendoom
#pragma once

#include <libchiaking/chiaki_ng.hpp>
#include <libchiaking/platform/stock_providers.hpp>
#include <memory>
#include <optional>
#include <string>
#include <string_view>

#include "stores.hpp"

namespace vcrp {

/// The one open core of the process, with the platform and stores it uses.
class Opened {
 public:
  static auto open(const std::string& directory, std::string_view saved, vcrp_save_callback save, void* context)
      -> bool;
  static auto shared() -> std::shared_ptr<Opened>;
  static void close();

  Opened(const std::string& directory, std::string_view saved, vcrp_save_callback save, void* context);
  Opened(const Opened&) = delete;
  auto operator=(const Opened&) -> Opened& = delete;

  auto platform() noexcept -> libchiaking::platform::DefaultPlatform& { return platform_; }
  auto chiaki() noexcept -> libchiaking::ChiakiNg& { return *chiaki_; }
  auto consoles() noexcept -> libchiaking::consoles::KnownConsoles& { return chiaki_->consoles(); }
  auto users() noexcept -> libchiaking::users::SignedInUsers& { return chiaki_->users(); }
  auto play() noexcept -> libchiaking::play::Play& { return chiaki_->play(); }
  auto vault() noexcept -> Vault& { return vault_; }
  /// The person with this account number, or null.
  auto player(std::uint64_t account) -> std::shared_ptr<libchiaking::users::PsUser>;
  /// The console with this MAC address as hex text, or null.
  auto console(const char* hardware_id) -> std::shared_ptr<libchiaking::consoles::Console>;

 private:
  libchiaking::platform::DefaultPlatform platform_;
  Vault vault_;
  NoDatacenterStore datacenters_;
  libchiaking::platform::DefaultStorageProvider records_;
  std::optional<libchiaking::ChiakiNg> chiaki_;
};

}  // namespace vcrp
