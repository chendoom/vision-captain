// SPDX-License-Identifier: AGPL-3.0-or-later
// SPDX-FileCopyrightText: 2026 Chendoom
#include <cstring>
#include <libchiaking/consoles.hpp>
#include <libchiaking/platform/runtime/stop_token.hpp>
#include <memory>
#include <string>
#include <string_view>
#include <vector>

#include "opened.hpp"
#include "text.hpp"
#include "vc_remote_play.h"

struct vcrp_search {
  libchiaking::platform::StopSource stop;
};

namespace vcrp {
namespace {

using libchiaking::consoles::Console;
using libchiaking::consoles::Generation;
using libchiaking::consoles::HomeNetwork;
using libchiaking::consoles::NetworkView;
using libchiaking::consoles::Presence;
using libchiaking::consoles::SearchFailure;
using libchiaking::consoles::SearchRanges;

auto presence_of(Presence presence) -> vcrp_presence {
  switch (presence) {
    case Presence::ready:
      return VCRP_PRESENCE_READY;
    case Presence::rest_mode:
      return VCRP_PRESENCE_REST_MODE;
    case Presence::not_nearby:
      return VCRP_PRESENCE_NOT_NEARBY;
    case Presence::unknown:
      break;
  }
  return VCRP_PRESENCE_UNKNOWN;
}

}  // namespace

auto facts_of(const Console& console) -> vcrp_console {
  vcrp_console facts{};
  copy_text(facts.hardware_id, console.hardware_id().text());
  copy_text(facts.name, console.name());
  if (const auto address = console.last_address()) copy_text(facts.address, address->text());
  if (const auto title = console.running_title()) copy_text(facts.running_title, title->name);
  facts.is_ps5 = console.generation() == Generation::ps5;
  facts.is_paired = console.is_paired();
  facts.presence = presence_of(console.presence());
  return facts;
}

namespace {

class Lookout final : public libchiaking::consoles::NetworkWatcher {
 public:
  Lookout(vcrp_view_callback callback, void* context) noexcept : callback_(callback), context_(context) {}

  void on_view(const NetworkView& view) override {
    if (callback_ == nullptr) return;
    std::vector<vcrp_console> consoles;
    consoles.reserve(view.nearby.size());
    for (const auto& console : view.nearby) consoles.push_back(facts_of(*console));
    const vcrp_network_view facts{consoles.data(),        consoles.size(), view.network_available,
                                  view.permission_denied, view.targets,    view.visited};
    callback_(&facts, context_);
  }

 private:
  vcrp_view_callback callback_;
  void* context_;
};

auto result_of(SearchFailure failure) -> vcrp_search_result {
  switch (failure) {
    case SearchFailure::busy:
      return VCRP_SEARCH_BUSY;
    case SearchFailure::network:
      return VCRP_SEARCH_NETWORK;
    case SearchFailure::permission_denied:
      return VCRP_SEARCH_PERMISSION_DENIED;
    case SearchFailure::not_available:
      break;
  }
  return VCRP_SEARCH_NOT_AVAILABLE;
}

auto run(vcrp_search& search, const char* const* subnets, std::size_t subnet_count, bool probe_own_subnets,
         vcrp_view_callback callback, void* context) -> vcrp_search_result {
  const auto opened = Opened::shared();
  if (!opened) return VCRP_SEARCH_CORE_CLOSED;
  std::vector<std::string> cidrs;
  for (std::size_t index = 0; index < subnet_count; ++index) {
    if (subnets == nullptr || subnets[index] == nullptr) return VCRP_SEARCH_INVALID_SUBNET;
    cidrs.emplace_back(subnets[index]);
  }
  auto ranges = SearchRanges::parse(cidrs, !cidrs.empty());
  if (!ranges) return VCRP_SEARCH_INVALID_SUBNET;
  if (probe_own_subnets) {
    // A subnet with a provider of its own is probed even when the device is
    // on it. The provider is the platform's, which `opened` keeps alive.
    const std::shared_ptr<libchiaking::platform::NetworkProvider> network{opened, &opened->platform().network()};
    const auto listed = ranges->subnets();
    for (const auto& subnet : listed) {
      auto over = ranges->over(subnet, HomeNetwork{network});
      if (!over) return VCRP_SEARCH_INVALID_SUBNET;
      ranges = std::move(over);
    }
  }
  Lookout lookout{callback, context};
  const auto searched = opened->consoles().find_on_my_network(*ranges, lookout, search.stop.token());
  return searched ? VCRP_SEARCH_STOPPED : result_of(searched.error());
}

}  // namespace
}  // namespace vcrp

extern "C" {

void vcrp_known_consoles(vcrp_console_callback callback, void* context) {
  if (callback == nullptr) return;
  try {
    const auto opened = vcrp::Opened::shared();
    if (!opened) return;
    for (const auto& console : opened->consoles().everything()) {
      if (console->is_forgotten()) continue;
      const auto facts = vcrp::facts_of(*console);
      callback(&facts, context);
    }
  } catch (...) {
  }
}

vcrp_search* vcrp_search_create(void) { return new (std::nothrow) vcrp_search; }

vcrp_search_result vcrp_search_run(vcrp_search* search, const char* const* subnets, size_t subnet_count,
                                   bool probe_own_subnets, vcrp_view_callback callback, void* context) {
  if (search == nullptr) return VCRP_SEARCH_NOT_AVAILABLE;
  try {
    return vcrp::run(*search, subnets, subnet_count, probe_own_subnets, callback, context);
  } catch (...) {
    return VCRP_SEARCH_NOT_AVAILABLE;
  }
}

void vcrp_search_stop(vcrp_search* search) {
  if (search != nullptr) search->stop.request_stop();
}

void vcrp_search_destroy(vcrp_search* search) { delete search; }

}  // extern "C"
