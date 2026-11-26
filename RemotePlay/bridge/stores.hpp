// SPDX-License-Identifier: AGPL-3.0-or-later
// SPDX-FileCopyrightText: 2026 Chendoom
#pragma once

#include <libchiaking/consoles.hpp>
#include <libchiaking/play.hpp>
#include <libchiaking/users.hpp>
#include <mutex>
#include <string>
#include <string_view>
#include <vector>

#include "vc_remote_play.h"

namespace vcrp {

/// Keeps what must last between runs: the consoles, the pairings with their
/// keys, and the people who play. After every change it hands the whole of it
/// to the app as one text, which the app keeps in the Keychain and gives back
/// when the core next opens.
///
/// A PlayStation Network sign-in is kept too, with its tokens, so the person
/// stays signed in between runs: playing away from home and pairing without
/// a code need it.
class Vault final : public libchiaking::consoles::ConsoleStore, public libchiaking::users::CredentialStore {
 public:
  using ConsoleError = libchiaking::consoles::ConsoleStore::Error;
  using CredentialError = libchiaking::users::CredentialStore::Error;

  Vault(std::string_view saved, vcrp_save_callback save, void* context);

  auto load_saved_consoles() -> libchiaking::Expected<Saved, ConsoleError> override;
  auto save(const libchiaking::consoles::SavedConsole& console) -> libchiaking::Expected<void, ConsoleError> override;
  auto save(const libchiaking::consoles::SavedPairing& pairing) -> libchiaking::Expected<void, ConsoleError> override;
  auto remove_pairing(libchiaking::AccountId account, libchiaking::consoles::HardwareId console)
      -> libchiaking::Expected<void, ConsoleError> override;
  auto remove_console(libchiaking::consoles::HardwareId console) -> libchiaking::Expected<void, ConsoleError> override;

  auto load_saved_users()
      -> libchiaking::Expected<std::vector<libchiaking::users::SavedSignIn>, CredentialError> override;
  auto load_home_users()
      -> libchiaking::Expected<std::vector<libchiaking::users::SavedHomeUser>, CredentialError> override;
  auto save(const libchiaking::users::SavedSignIn& user) -> libchiaking::Expected<void, CredentialError> override;
  auto save(const libchiaking::users::SavedHomeUser& user) -> libchiaking::Expected<void, CredentialError> override;
  auto remove(libchiaking::AccountId account) -> libchiaking::Expected<void, CredentialError> override;

  /// The text form of everything kept, for tests.
  auto text() -> std::string;

  /// Stops handing changes to the app, for good. Called when the core is
  /// closed: a search or a call still finishing on the old core must not
  /// write its older text over what the app saved since.
  void retire();

 private:
  void read(std::string_view saved);
  auto written() const -> std::string;
  void changed();

  std::mutex mutex_;
  vcrp_save_callback save_;
  void* context_;
  std::vector<libchiaking::consoles::SavedConsole> consoles_;
  std::vector<libchiaking::consoles::SavedPairing> pairings_;
  std::vector<libchiaking::users::SavedSignIn> users_;
  std::vector<libchiaking::users::SavedHomeUser> home_users_;
};

/// Cloud datacenters are never used: Vision Captain plays a console at home.
class NoDatacenterStore final : public libchiaking::play::DatacenterStore {
 public:
  auto load(libchiaking::catalog::ServiceGeneration service)
      -> libchiaking::Expected<std::vector<libchiaking::play::DatacenterMeasurement>, Error> override;
  auto save(libchiaking::catalog::ServiceGeneration service,
            std::span<const libchiaking::play::DatacenterMeasurement> measurements)
      -> libchiaking::Expected<void, Error> override;
};

}  // namespace vcrp
