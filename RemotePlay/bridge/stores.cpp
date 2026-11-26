// SPDX-License-Identifier: AGPL-3.0-or-later
// SPDX-FileCopyrightText: 2026 Chendoom
#include "stores.hpp"

#include <algorithm>
#include <array>
#include <charconv>
#include <chrono>
#include <optional>
#include <sstream>

namespace vcrp {

using libchiaking::AccountId;
using libchiaking::Expected;
using libchiaking::consoles::ConsoleName;
using libchiaking::consoles::DeviceUid;
using libchiaking::consoles::Firmware;
using libchiaking::consoles::HardwareId;
using libchiaking::consoles::Host;
using libchiaking::consoles::PairingKeys;
using libchiaking::consoles::SavedConsole;
using libchiaking::consoles::SavedPairing;
using libchiaking::users::SavedHomeUser;
using libchiaking::users::SavedSignIn;

namespace {

// The text is one record a line, fields apart by one space. Names and keys
// are in hex so no field holds a space or a line end; "-" stands for nothing.
constexpr std::string_view heading = "vision-captain-remote-play 1";

auto hex_of(std::span<const std::byte> bytes) -> std::string {
  constexpr std::string_view digits = "0123456789abcdef";
  std::string text;
  text.reserve(bytes.size() * 2);
  for (const auto byte : bytes) {
    const auto value = std::to_integer<unsigned>(byte);
    text.push_back(digits[value >> 4U]);
    text.push_back(digits[value & 0xFU]);
  }
  return text;
}

auto hex_of(std::string_view text) -> std::string { return hex_of(std::as_bytes(std::span{text})); }

auto bytes_of(std::string_view hex) -> std::optional<std::vector<std::byte>> {
  if (hex.size() % 2 != 0) return std::nullopt;
  std::vector<std::byte> bytes;
  bytes.reserve(hex.size() / 2);
  for (std::size_t index = 0; index < hex.size(); index += 2) {
    unsigned value{};
    const auto parsed = std::from_chars(hex.data() + index, hex.data() + index + 2, value, 16);
    if (parsed.ec != std::errc{} || parsed.ptr != hex.data() + index + 2) return std::nullopt;
    bytes.push_back(static_cast<std::byte>(value));
  }
  return bytes;
}

auto text_of(std::string_view hex) -> std::optional<std::string> {
  const auto bytes = bytes_of(hex);
  if (!bytes) return std::nullopt;
  return std::string(reinterpret_cast<const char*>(bytes->data()), bytes->size());
}

template <class Number>
auto number_of(std::string_view text) -> std::optional<Number> {
  Number value{};
  const auto parsed = std::from_chars(text.data(), text.data() + text.size(), value);
  if (text.empty() || parsed.ec != std::errc{} || parsed.ptr != text.data() + text.size()) return std::nullopt;
  return value;
}

auto fields_of(std::string_view line) -> std::vector<std::string_view> {
  std::vector<std::string_view> fields;
  while (!line.empty()) {
    const auto space = line.find(' ');
    fields.push_back(line.substr(0, space));
    if (space == std::string_view::npos) break;
    line.remove_prefix(space + 1);
  }
  return fields;
}

auto console_of(const std::vector<std::string_view>& fields) -> std::optional<SavedConsole> {
  if (fields.size() != 6) return std::nullopt;
  const auto hardware = HardwareId::parse(fields[1]);
  const auto family = number_of<unsigned>(fields[2]);
  const auto source = number_of<unsigned>(fields[3]);
  const auto name_text = text_of(fields[4]);
  if (!hardware || !family || *family > static_cast<unsigned>(Firmware::Family::ps5_1) || !source ||
      *source > static_cast<unsigned>(ConsoleName::Source::renamed) || !name_text)
    return std::nullopt;
  const Firmware firmware{static_cast<Firmware::Family>(*family)};
  auto name = ConsoleName::create(*name_text, static_cast<ConsoleName::Source>(*source));
  if (!name) return std::nullopt;
  SavedConsole console{*hardware, firmware, std::move(*name)};
  if (fields[5] != "-") {
    auto host = Host::create(fields[5], firmware.generation());
    if (!host) return std::nullopt;
    console.last_address = std::move(host.value());
  }
  return console;
}

auto pairing_of(const std::vector<std::string_view>& fields) -> std::optional<SavedPairing> {
  if (fields.size() != 7) return std::nullopt;
  const auto account = number_of<std::uint64_t>(fields[1]);
  const auto hardware = HardwareId::parse(fields[2]);
  const auto registration = bytes_of(fields[3]);
  const auto remote_play = bytes_of(fields[4]);
  const auto key_type = number_of<std::uint32_t>(fields[5]);
  if (!account || !hardware || !registration || !remote_play || !key_type ||
      registration->size() != PairingKeys::registration_key_size ||
      remote_play->size() != PairingKeys::remote_play_key_size)
    return std::nullopt;
  auto keys = PairingKeys::create(
      std::span<const std::byte, PairingKeys::registration_key_size>{registration->data(),
                                                                      PairingKeys::registration_key_size},
      std::span<const std::byte, PairingKeys::remote_play_key_size>{remote_play->data(),
                                                                     PairingKeys::remote_play_key_size},
      *key_type);
  if (!keys) return std::nullopt;
  SavedPairing pairing{AccountId{*account}, *hardware, std::move(*keys)};
  if (fields[6] != "-") {
    const auto device = DeviceUid::parse(fields[6]);
    if (!device) return std::nullopt;
    pairing.device_uid = *device;
  }
  return pairing;
}

using Time = std::chrono::system_clock::time_point;

auto text_of(const std::optional<Time>& time) -> std::string {
  if (!time) return "-";
  return std::to_string(std::chrono::duration_cast<std::chrono::milliseconds>(time->time_since_epoch()).count());
}

auto time_of(std::string_view text) -> std::optional<Time> {
  const auto milliseconds = number_of<long long>(text);
  if (!milliseconds) return std::nullopt;
  return Time{std::chrono::duration_cast<Time::duration>(std::chrono::milliseconds{*milliseconds})};
}

auto secret_hex(std::string_view secret) -> std::string { return secret.empty() ? "-" : hex_of(secret); }

/// A sign-in to PlayStation Network on one line: who, then each token with
/// when it was obtained and when it runs out.
auto line_of(const SavedSignIn& user) -> std::string {
  std::ostringstream text;
  text << "psn " << user.account.value() << ' ' << hex_of(user.online_id) << ' ' << secret_hex(user.npsso.view())
       << ' ' << text_of(user.npsso_obtained_at) << ' ' << text_of(user.npsso_expires_at) << ' ';
  if (user.store) {
    text << secret_hex(user.store->token.view()) << ' ' << text_of(user.store->expires_at) << ' '
         << text_of(user.store->obtained_at) << ' ';
  } else {
    text << "- - - ";
  }
  if (user.store_refresh) {
    text << secret_hex(user.store_refresh->token.view()) << ' ' << text_of(user.store_refresh->obtained_at) << ' '
         << text_of(user.store_refresh->expires_at) << ' ';
  } else {
    text << "- - - ";
  }
  if (user.remote_play) {
    text << secret_hex(user.remote_play->token.view()) << ' ' << text_of(user.remote_play->expires_at) << ' '
         << text_of(user.remote_play->obtained_at) << ' ';
  } else {
    text << "- - - ";
  }
  if (user.remote_play_refresh) {
    text << secret_hex(user.remote_play_refresh->token.view()) << ' '
         << text_of(user.remote_play_refresh->obtained_at) << ' ' << text_of(user.remote_play_refresh->expires_at)
         << ' ';
  } else {
    text << "- - - ";
  }
  text << (user.region ? hex_of(user.region->country) : std::string{"-"}) << ' '
       << (user.region ? hex_of(user.region->language) : std::string{"-"}) << ' '
       << (user.device ? hex_of(user.device->view()) : std::string{"-"});
  return text.str();
}

auto sign_in_of(const std::vector<std::string_view>& fields) -> std::optional<SavedSignIn> {
  namespace users = libchiaking::users;
  if (fields.size() != 21) return std::nullopt;
  const auto account = number_of<std::uint64_t>(fields[1]);
  const auto online_id = text_of(fields[2]);
  const auto npsso = fields[3] == "-" ? std::optional<std::string>{std::string{}} : text_of(fields[3]);
  if (!account || !online_id || !npsso) return std::nullopt;
  SavedSignIn user{AccountId{*account}, *online_id, users::Npsso{std::string_view{*npsso}}};
  user.npsso_obtained_at = time_of(fields[4]);
  user.npsso_expires_at = time_of(fields[5]);
  const auto secret = [&](std::size_t index) -> std::optional<std::string> {
    return fields[index] == "-" ? std::nullopt : text_of(fields[index]);
  };
  if (const auto token = secret(6); token && time_of(fields[7]))
    user.store.emplace(users::AppToken{std::string_view{*token}}, *time_of(fields[7]), time_of(fields[8]));
  if (const auto token = secret(9))
    user.store_refresh.emplace(users::AppRefreshToken{std::string_view{*token}}, time_of(fields[10]),
                               time_of(fields[11]));
  if (const auto token = secret(12); token && time_of(fields[13]))
    user.remote_play.emplace(users::BearerToken{std::string_view{*token}}, *time_of(fields[13]),
                             time_of(fields[14]));
  if (const auto token = secret(15))
    user.remote_play_refresh.emplace(users::RemotePlayRefreshToken{std::string_view{*token}}, time_of(fields[16]),
                                     time_of(fields[17]));
  const auto country = secret(18);
  const auto language = secret(19);
  if (country && language) user.region = users::Region{*country, *language};
  if (const auto device = secret(20)) {
    if (auto parsed = users::DeviceId::parse(*device)) user.device.emplace(std::move(*parsed));
  }
  return user;
}

}  // namespace

Vault::Vault(std::string_view saved, vcrp_save_callback save, void* context) : save_(save), context_(context) {
  read(saved);
}

void Vault::read(std::string_view saved) {
  bool first = true;
  while (!saved.empty()) {
    const auto end = saved.find('\n');
    const auto line = saved.substr(0, end);
    saved.remove_prefix(end == std::string_view::npos ? saved.size() : end + 1);
    if (first) {
      // Text from a format this build doesn't know is left alone, unread.
      if (line != heading) return;
      first = false;
      continue;
    }
    const auto fields = fields_of(line);
    if (fields.empty()) continue;
    if (fields[0] == "console") {
      if (auto console = console_of(fields)) consoles_.push_back(std::move(*console));
    } else if (fields[0] == "pairing") {
      if (auto pairing = pairing_of(fields)) pairings_.push_back(std::move(*pairing));
    } else if (fields[0] == "psn") {
      if (auto user = sign_in_of(fields)) users_.push_back(std::move(*user));
    } else if (fields[0] == "home" && fields.size() == 3) {
      const auto account = number_of<std::uint64_t>(fields[1]);
      const auto name = text_of(fields[2]);
      if (account && name) home_users_.push_back(SavedHomeUser{AccountId{*account}, *name});
    }
  }
}

auto Vault::written() const -> std::string {
  std::ostringstream text;
  text << heading << '\n';
  for (const auto& user : home_users_) text << "home " << user.account.value() << ' ' << hex_of(user.name) << '\n';
  for (const auto& user : users_) text << line_of(user) << '\n';
  for (const auto& console : consoles_) {
    text << "console " << hex_of(console.hardware_id.bytes()) << ' '
         << static_cast<unsigned>(console.firmware.family()) << ' '
         << static_cast<unsigned>(console.name.source()) << ' ' << hex_of(console.name.text()) << ' '
         << (console.last_address ? console.last_address->text() : std::string{"-"}) << '\n';
  }
  for (const auto& pairing : pairings_) {
    text << "pairing " << pairing.account.value() << ' ' << hex_of(pairing.console.bytes()) << ' '
         << hex_of(pairing.keys.registration_key()) << ' ' << hex_of(pairing.keys.remote_play_key()) << ' '
         << pairing.keys.key_type() << ' ' << (pairing.device_uid ? pairing.device_uid->text() : std::string{"-"})
         << '\n';
  }
  return text.str();
}

auto Vault::text() -> std::string {
  const std::lock_guard lock(mutex_);
  return written();
}

void Vault::retire() {
  const std::lock_guard lock(mutex_);
  save_ = nullptr;
}

// Called with `mutex_` held, and the app's callback is called with it held
// too. That keeps saves in the order of the changes: handed over after the
// lock was let go, an older text could reach the app after a newer one and
// replace it. The callback writes to the Keychain and comes straight back.
void Vault::changed() {
  if (save_ == nullptr) return;
  const auto text = written();
  save_(text.c_str(), context_);
}

auto Vault::load_saved_consoles() -> Expected<Saved, ConsoleError> {
  const std::lock_guard lock(mutex_);
  Saved saved;
  saved.consoles = consoles_;
  for (const auto& pairing : pairings_) saved.pairings.push_back(pairing.clone());
  return saved;
}

auto Vault::save(const SavedConsole& console) -> Expected<void, ConsoleError> {
  const std::lock_guard lock(mutex_);
  std::erase_if(consoles_, [&](const SavedConsole& held) { return held.hardware_id == console.hardware_id; });
  consoles_.push_back(console);
  changed();
  return {};
}

auto Vault::save(const SavedPairing& pairing) -> Expected<void, ConsoleError> {
  const std::lock_guard lock(mutex_);
  std::erase_if(pairings_, [&](const SavedPairing& held) {
    return held.account == pairing.account && held.console == pairing.console;
  });
  pairings_.push_back(pairing.clone());
  changed();
  return {};
}

auto Vault::remove_pairing(AccountId account, HardwareId console) -> Expected<void, ConsoleError> {
  const std::lock_guard lock(mutex_);
  std::erase_if(pairings_,
                [&](const SavedPairing& held) { return held.account == account && held.console == console; });
  changed();
  return {};
}

auto Vault::remove_console(HardwareId console) -> Expected<void, ConsoleError> {
  const std::lock_guard lock(mutex_);
  std::erase_if(consoles_, [&](const SavedConsole& held) { return held.hardware_id == console; });
  std::erase_if(pairings_, [&](const SavedPairing& held) { return held.console == console; });
  changed();
  return {};
}

auto Vault::load_saved_users() -> Expected<std::vector<SavedSignIn>, CredentialError> {
  const std::lock_guard lock(mutex_);
  std::vector<SavedSignIn> users;
  for (const auto& user : users_) users.push_back(user.clone());
  return users;
}

auto Vault::load_home_users() -> Expected<std::vector<SavedHomeUser>, CredentialError> {
  const std::lock_guard lock(mutex_);
  return home_users_;
}

auto Vault::save(const SavedSignIn& user) -> Expected<void, CredentialError> {
  const std::lock_guard lock(mutex_);
  std::erase_if(users_, [&](const SavedSignIn& held) { return held.account == user.account; });
  users_.push_back(user.clone());
  // Someone first added by account id alone is now signed in: one record, not two.
  std::erase_if(home_users_, [&](const SavedHomeUser& held) { return held.account == user.account; });
  changed();
  return {};
}

auto Vault::save(const SavedHomeUser& user) -> Expected<void, CredentialError> {
  const std::lock_guard lock(mutex_);
  std::erase_if(home_users_, [&](const SavedHomeUser& held) { return held.account == user.account; });
  home_users_.push_back(user);
  changed();
  return {};
}

auto Vault::remove(AccountId account) -> Expected<void, CredentialError> {
  const std::lock_guard lock(mutex_);
  std::erase_if(users_, [&](const SavedSignIn& held) { return held.account == account; });
  std::erase_if(home_users_, [&](const SavedHomeUser& held) { return held.account == account; });
  changed();
  return {};
}

auto NoDatacenterStore::load(libchiaking::catalog::ServiceGeneration)
    -> Expected<std::vector<libchiaking::play::DatacenterMeasurement>, Error> {
  return std::vector<libchiaking::play::DatacenterMeasurement>{};
}

auto NoDatacenterStore::save(libchiaking::catalog::ServiceGeneration,
                             std::span<const libchiaking::play::DatacenterMeasurement>) -> Expected<void, Error> {
  return {};
}

}  // namespace vcrp
