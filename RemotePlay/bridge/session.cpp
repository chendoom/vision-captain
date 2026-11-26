// SPDX-License-Identifier: AGPL-3.0-or-later
// SPDX-FileCopyrightText: 2026 Chendoom
// One play session: the core's picture, sound and events out to the app, and
// the controller in.
#include <algorithm>
#include <atomic>
#include <cstring>
#include <format>
#include <libchiaking/play.hpp>
#include <memory>
#include <mutex>
#include <optional>
#include <string>
#include <vector>

#include "opened.hpp"
#include "vc_remote_play.h"

namespace vcrp {
namespace {

using libchiaking::controllers::ControllerButton;
using libchiaking::controllers::ControllerState;
using libchiaking::controllers::SeatNumber;
using libchiaking::media::AudioDecoder;
using libchiaking::media::AudioResult;
using libchiaking::media::AudioUnit;
using libchiaking::media::AudioVerdict;
using libchiaking::media::VideoCodec;
using libchiaking::media::VideoResult;
using libchiaking::media::VideoUnit;
using libchiaking::media::VideoVerdict;
using libchiaking::play::ConnectProgress;
using libchiaking::play::Leave;
using libchiaking::play::Outcome;
using libchiaking::play::PictureRequest;
using libchiaking::play::Preferences;
using libchiaking::play::Session;
using libchiaking::play::SessionState;
using libchiaking::play::SoundRequest;
using libchiaking::play::StartRefusal;

auto bytes_of(std::span<const std::byte> bytes) -> const std::uint8_t* {
  return reinterpret_cast<const std::uint8_t*>(bytes.data());
}

}  // namespace
}  // namespace vcrp

/// The session with what it reports through. The core borrows the sink and
/// the events, so this outlives the core's session.
struct vcrp_session final : libchiaking::media::MediaSink, libchiaking::play::SessionEvents {
  explicit vcrp_session(const vcrp_session_callbacks& to) : callbacks(to) {}

  // MediaSink

  void on_stream_description(const libchiaking::media::StreamDescription& description) override {
    const std::lock_guard lock(header_mutex);
    profile_headers.clear();
    for (const auto& profile : description.profiles) profile_headers.push_back(profile.header);
    last_header.clear();
    header_taken.store(false);
    // The sound's format comes here; a later change comes as an audio unit.
    const std::lock_guard sound(decoder_mutex);
    if (auto made = vcrp::AudioDecoder::create(description.audio)) {
      decoder.emplace(std::move(made.value()));
    } else {
      decoder.reset();
    }
  }

  auto on_video(const vcrp::VideoUnit& unit) -> vcrp::VideoResult override {
    if (callbacks.on_video == nullptr) return {};
    const auto bytes = unit.frame().bytes();
    if (unit.frame().profile_header()) {
      // A unit that is only a codec header: keep it for the pictures after it.
      const std::lock_guard lock(header_mutex);
      last_header.assign(bytes.begin(), bytes.end());
      header_taken.store(false);
      return {};
    }
    const auto header = unit.profile_header();
    // The app gets the header with every frame until it has taken one, and
    // again whenever the picture's format changes.
    const auto needs_header = !header_taken.load() || !header.empty();
    std::vector<std::byte> sent_header;
    {
      const std::lock_guard lock(header_mutex);
      if (!header.empty()) last_header.assign(header.begin(), header.end());
      if (last_header.empty() && unit.profile_index() < profile_headers.size())
        last_header = profile_headers[unit.profile_index()];
      if (needs_header) sent_header = last_header;
    }
    const vcrp_video_frame frame{vcrp::bytes_of(bytes),
                                 bytes.size(),
                                 sent_header.empty() ? nullptr : vcrp::bytes_of(sent_header),
                                 sent_header.size(),
                                 unit.hevc(),
                                 unit.width(),
                                 unit.height(),
                                 unit.frame().frame_index()};
    if (!callbacks.on_video(&frame, callbacks.context)) return {vcrp::VideoVerdict::dropped, 0};
    if (!sent_header.empty()) header_taken.store(true);
    return {};
  }

  void on_video_gap() override {}

  auto on_audio(const vcrp::AudioUnit& unit) -> vcrp::AudioResult override {
    // The controller's speaker and voice chat are not played yet.
    if (unit.controller_speaker || unit.voice) return {};
    std::size_t channels = 0;
    std::uint32_t rate = 0;
    {
      const std::lock_guard sound(decoder_mutex);
      if (unit.kind == vcrp::AudioUnit::Kind::format) {
        auto made = vcrp::AudioDecoder::create(unit.format, unit.raw_pcm);
        if (!made) return {vcrp::AudioVerdict::failed, 0};
        decoder.emplace(std::move(made.value()));
        return {};
      }
      // Sound before its format is known is let go, not counted as a failure.
      if (!decoder) return {};
      const auto pcm = decoder->decode(unit.bytes);
      if (!pcm) return {};
      channels = decoder->output_channels();
      rate = decoder->sample_rate();
      // Copied out, so the app is called with the lock let go: its side may
      // start the sound's output, which is slow, and the stream's description
      // (another thread) waits on this lock.
      played.assign(pcm->begin(), pcm->end());
    }
    if (callbacks.on_audio != nullptr && channels > 0 && !played.empty()) {
      callbacks.on_audio(played.data(), played.size() / channels, static_cast<std::uint32_t>(channels), rate,
                         callbacks.context);
    }
    return {};
  }

  void on_feedback(const libchiaking::controllers::ControllerFeedback& feedback) override {
    namespace controllers = libchiaking::controllers;
    if (callbacks.on_feedback == nullptr || !feedback.seat.is_first()) return;
    vcrp_feedback told{};
    if (const auto* rumble = feedback.get<controllers::Rumble>()) {
      told.kind = VCRP_FEEDBACK_RUMBLE;
      told.rumble_left = rumble->left;
      told.rumble_right = rumble->right;
    } else if (const auto* triggers = feedback.get<controllers::TriggerEffects>()) {
      told.kind = VCRP_FEEDBACK_TRIGGERS;
      const auto packed = triggers->packed();
      std::copy(packed.begin(), packed.end(), told.triggers);
    } else if (const auto* light = feedback.get<controllers::Lightbar>()) {
      told.kind = VCRP_FEEDBACK_LIGHTBAR;
      told.red = light->colour.red;
      told.green = light->colour.green;
      told.blue = light->colour.blue;
    } else if (const auto* seat = feedback.get<controllers::SeatConfirmed>()) {
      told.kind = VCRP_FEEDBACK_LIGHTBAR;
      told.red = seat->colour.red;
      told.green = seat->colour.green;
      told.blue = seat->colour.blue;
    } else if (const auto* leds = feedback.get<controllers::PlayerLeds>()) {
      told.kind = VCRP_FEEDBACK_PLAYER;
      told.player = leds->player;
    } else if (const auto* haptics = feedback.get<controllers::HapticAudio>()) {
      if (!haptics->playable()) return;
      // The bytes are 16-bit samples; copy them to be sure of their alignment.
      std::vector<std::int16_t> samples(haptics->pcm.size() / sizeof(std::int16_t));
      std::memcpy(samples.data(), haptics->pcm.data(), samples.size() * sizeof(std::int16_t));
      told.kind = VCRP_FEEDBACK_HAPTICS;
      told.haptics = samples.data();
      told.haptic_frames = samples.size() / controllers::HapticAudio::channels;
      callbacks.on_feedback(&told, callbacks.context);
      return;
    } else if (feedback.get<controllers::MotionReset>() != nullptr) {
      told.kind = VCRP_FEEDBACK_MOTION_RESET;
    } else {
      return;
    }
    callbacks.on_feedback(&told, callbacks.context);
  }

  auto decoder_name() const -> std::string_view override { return "VideoToolbox"; }

  // SessionEvents

  void on_state(vcrp::SessionState state) override {
    if (callbacks.on_state == nullptr) return;
    switch (state) {
      case vcrp::SessionState::connecting:
        callbacks.on_state(VCRP_SESSION_CONNECTING, callbacks.context);
        break;
      case vcrp::SessionState::playing:
        callbacks.on_state(VCRP_SESSION_PLAYING, callbacks.context);
        break;
      case vcrp::SessionState::leaving:
        callbacks.on_state(VCRP_SESSION_LEAVING, callbacks.context);
        break;
      case vcrp::SessionState::ended:
        callbacks.on_state(VCRP_SESSION_ENDED, callbacks.context);
        break;
    }
  }

  void on_ended(const vcrp::Outcome& outcome) override {
    if (callbacks.on_ended == nullptr) return;
    const auto cause = outcome.cause();
    const auto& quit = outcome.quit();
    auto words = std::format("left={} cause={} quit={}", outcome.was_left(), cause ? static_cast<int>(*cause) : -1,
                             quit ? static_cast<int>(quit->reason()) : -1);
    if (quit && !quit->text().empty()) words += " \"" + quit->text() + "\"";
    if (!outcome.trace().empty()) words += " trace: " + outcome.trace();
    const vcrp_ending ending{outcome.was_left(), cause ? static_cast<int>(*cause) : -1,
                             quit ? static_cast<int>(quit->reason()) : -1, words.c_str()};
    callbacks.on_ended(&ending, callbacks.context);
  }

  void on_connect_progress(const vcrp::ConnectProgress& progress) override {
    if (callbacks.on_connect_step != nullptr)
      callbacks.on_connect_step(static_cast<int>(progress.step), callbacks.context);
  }

  void on_picture_blocked(bool blocked) override {
    if (callbacks.on_picture_blocked != nullptr) callbacks.on_picture_blocked(blocked, callbacks.context);
  }

  void on_connection_waiting(bool waiting) override {
    if (callbacks.on_connection_waiting != nullptr) callbacks.on_connection_waiting(waiting, callbacks.context);
  }

  void on_keyboard_opened(std::string_view text) override { keyboard(true, text); }
  void on_keyboard_text(std::string_view text) override { keyboard(true, text); }
  void on_keyboard_closed() override { keyboard(false, {}); }

  void keyboard(bool open, std::string_view text) {
    if (callbacks.on_keyboard == nullptr) return;
    const std::string copy{text};
    callbacks.on_keyboard(open, copy.c_str(), callbacks.context);
  }

  void on_login_pin_needed(bool wrong_before) override {
    if (callbacks.on_login_pin_needed != nullptr) callbacks.on_login_pin_needed(wrong_before, callbacks.context);
  }

  vcrp_session_callbacks callbacks;
  std::shared_ptr<vcrp::Opened> opened;
  std::shared_ptr<vcrp::Session> session;
  std::mutex microphone_mutex;
  std::optional<libchiaking::media::MicrophoneEncoder> microphone;
  std::mutex decoder_mutex;
  std::optional<vcrp::AudioDecoder> decoder;
  /// The decoded sound on its way to the app. Only `on_audio` touches it.
  std::vector<std::int16_t> played;
  std::mutex header_mutex;
  std::vector<std::vector<std::byte>> profile_headers;
  std::vector<std::byte> last_header;
  std::atomic<bool> header_taken{false};
};

namespace vcrp {
namespace {

auto result_of(const StartRefusal& refusal) -> vcrp_start_result {
  switch (refusal.kind()) {
    case StartRefusal::Kind::busy:
      return VCRP_START_BUSY;
    case StartRefusal::Kind::not_paired:
      return VCRP_START_NOT_PAIRED;
    case StartRefusal::Kind::console_unreachable:
      return VCRP_START_UNREACHABLE;
    case StartRefusal::Kind::remote_play_disabled:
      return VCRP_START_REMOTE_PLAY_DISABLED;
    case StartRefusal::Kind::invalid_preferences:
      return VCRP_START_INVALID_REQUEST;
    case StartRefusal::Kind::sign_in_expired:
    case StartRefusal::Kind::needs_psn_sign_in:
    case StartRefusal::Kind::launch_refused:
    case StartRefusal::Kind::cancelled:
    case StartRefusal::Kind::host_refused:
      break;
  }
  return VCRP_START_FAILED;
}

auto default_bitrate(std::uint32_t height) -> std::uint32_t {
  if (height >= 1080) return 15000;
  if (height >= 720) return 10000;
  if (height >= 540) return 6000;
  return 2000;
}

auto start(std::uint64_t player, const char* console_hardware_id, const vcrp_play_request& request,
           const vcrp_session_callbacks& callbacks, vcrp_session** out) -> vcrp_start_result {
  auto opened = Opened::shared();
  if (!opened) return VCRP_START_CORE_CLOSED;
  auto user = opened->player(player);
  if (!user) return VCRP_START_UNKNOWN_PLAYER;
  auto console = opened->console(console_hardware_id);
  if (!console) return VCRP_START_UNKNOWN_CONSOLE;

  const auto codec = request.codec == VCRP_CODEC_HEVC_HDR ? VideoCodec::h265_hdr
                     : request.codec == VCRP_CODEC_HEVC   ? VideoCodec::h265
                                                          : VideoCodec::h264;
  const auto picture = PictureRequest::create(
      request.height, request.fps, request.bitrate_kbps != 0 ? request.bitrate_kbps : default_bitrate(request.height),
      codec);
  const auto sound = SoundRequest::create(request.sound_channels == 0 ? 2 : request.sound_channels);
  if (!picture || !sound) return VCRP_START_INVALID_REQUEST;
  Preferences preferences;
  preferences.picture = *picture;
  preferences.sound = *sound;
  preferences.controls = libchiaking::play::ControlsRequest{
      request.dualsense ? libchiaking::play::ControllerChoice::dualsense
                        : libchiaking::play::ControllerChoice::console_default,
      libchiaking::play::FeedbackStyle::standard, request.keyboard};

  if (request.wake && !request.over_internet && console->presence() == libchiaking::consoles::Presence::rest_mode) {
    // A console that stays asleep is reported by the start that follows.
    static_cast<void>(console->wake_and_wait(*user, libchiaking::platform::StopToken{}));
  }

  auto held = std::make_unique<vcrp_session>(callbacks);
  held->opened = opened;
  auto started = request.over_internet
                     ? opened->play().start_over_internet(std::move(user), std::move(console), preferences, *held,
                                                          *held)
                     : opened->play().start_on_console(std::move(user), std::move(console), preferences, *held,
                                                       *held);
  if (!started) return result_of(started.error());
  held->session = std::move(started.value());
  if (request.audio_3d) static_cast<void>(held->session->set_audio_3d(true));
  *out = held.release();
  return VCRP_START_STARTED;
}

auto state_of(const vcrp_controller_state& from) -> ControllerState {
  ControllerState state;
  state.buttons = from.buttons & ControllerState::button_mask;
  state.l2 = from.l2;
  state.r2 = from.r2;
  state.left_x = from.left_x;
  state.left_y = from.left_y;
  state.right_x = from.right_x;
  state.right_y = from.right_y;
  for (std::size_t index = 0; index < state.touches.size(); ++index) {
    state.touches[index].id = from.touch_id[index] < 0 ? std::int8_t{-1} : from.touch_id[index];
    state.touches[index].x = from.touch_x[index];
    state.touches[index].y = from.touch_y[index];
  }
  if (from.has_motion) {
    state.gyro_x = from.gyro[0];
    state.gyro_y = from.gyro[1];
    state.gyro_z = from.gyro[2];
    state.accel_x = from.accel[0];
    state.accel_y = from.accel[1];
    state.accel_z = from.accel[2];
    state.orient_x = from.orientation[0];
    state.orient_y = from.orientation[1];
    state.orient_z = from.orientation[2];
    state.orient_w = from.orientation[3];
  }
  return state;
}

}  // namespace
}  // namespace vcrp

extern "C" {

vcrp_start_result vcrp_session_start(uint64_t player, const char* console_hardware_id,
                                     const vcrp_play_request* request, const vcrp_session_callbacks* callbacks,
                                     vcrp_session** session) {
  if (request == nullptr || callbacks == nullptr || session == nullptr) return VCRP_START_INVALID_REQUEST;
  *session = nullptr;
  try {
    return vcrp::start(player, console_hardware_id, *request, *callbacks, session);
  } catch (...) {
    return VCRP_START_FAILED;
  }
}

// Each call below is a function-try-block: an exception from the core (out of
// memory, a failed lock) must not unwind into the Swift frames that called.

void vcrp_session_send_controller(vcrp_session* session, const vcrp_controller_state* state) try {
  if (session == nullptr || state == nullptr) return;
  static_cast<void>(session->session->controllers().send(vcrp::SeatNumber::first(), vcrp::state_of(*state)));
} catch (...) {
}

bool vcrp_session_video_presented(vcrp_session* session) try {
  return session != nullptr && session->session->video_presented().has_value();
} catch (...) {
  return false;
}

void vcrp_session_video_rejected(vcrp_session* session, uint16_t frame_index, int cause) try {
  if (session == nullptr) return;
  session->header_taken.store(false);
  session->session->video_rejected(frame_index, cause);
} catch (...) {
}

void vcrp_session_request_keyframe(vcrp_session* session) try {
  if (session == nullptr) return;
  session->header_taken.store(false);
  static_cast<void>(session->session->request_keyframe());
} catch (...) {
}

bool vcrp_session_send_login_pin(vcrp_session* session, const char* pin) try {
  if (session == nullptr || pin == nullptr) return false;
  auto code = libchiaking::AccessCode::parse(pin);
  return code && session->session->login_pin().submit(std::move(*code)).has_value();
} catch (...) {
  return false;
}

bool vcrp_session_statistics(vcrp_session* session, vcrp_statistics* statistics) try {
  if (session == nullptr || statistics == nullptr) return false;
  const auto measured = session->session->statistics();
  if (!measured.link.available) return false;
  statistics->measured_bitrate_mbps = static_cast<double>(measured.link.video_metrics.throughput_bps) / 1e6;
  statistics->packet_loss = measured.link.reception.loss_ratio;
  statistics->round_trip_ms = static_cast<double>(measured.link.round_trip.smoothed_us) / 1e3;
  statistics->frames_received = measured.link.assembled_video;
  statistics->frames_lost = measured.link.reception.lost;
  statistics->jitter_ms = static_cast<double>(measured.link.reception.jitter_us) / 1e3;
  statistics->frames_repaired = measured.link.fec_repaired_frames;
  statistics->console_width = measured.link.server.present ? measured.link.server.width : 0;
  statistics->console_height = measured.link.server.present ? measured.link.server.height : 0;
  statistics->console_round_trip_ms = measured.link.server.present ? measured.link.server.round_trip_ms : 0;
  statistics->controller_pending = static_cast<std::uint32_t>(measured.controller_pending);
  return true;
} catch (...) {
  return false;
}

void vcrp_session_go_home(vcrp_session* session) try {
  if (session != nullptr) static_cast<void>(session->session->go_home());
} catch (...) {
}

void vcrp_session_set_audio_3d(vcrp_session* session, bool enabled) try {
  if (session != nullptr) static_cast<void>(session->session->set_audio_3d(enabled));
} catch (...) {
}

bool vcrp_session_microphone_open(vcrp_session* session) try {
  if (session == nullptr) return false;
  const std::lock_guard lock(session->microphone_mutex);
  if (!session->microphone) {
    auto made = libchiaking::media::MicrophoneEncoder::create();
    if (!made) return false;
    session->microphone.emplace(std::move(made.value()));
  }
  if (session->session->microphone().open()) return true;
  return session->session->microphone().connect().has_value();
} catch (...) {
  return false;
}

void vcrp_session_microphone_push(vcrp_session* session, const int16_t* samples, size_t count) try {
  using libchiaking::media::MicrophoneEncoder;
  if (session == nullptr || samples == nullptr) return;
  // Exactly one piece: the encoder reads this many and no fewer.
  if (count != MicrophoneEncoder::samples_per_frame * MicrophoneEncoder::channels) return;
  const std::lock_guard lock(session->microphone_mutex);
  if (!session->microphone) return;
  const auto frame = session->microphone->encode(
      MicrophoneEncoder::Pcm{samples, MicrophoneEncoder::samples_per_frame * MicrophoneEncoder::channels});
  if (frame) static_cast<void>(session->session->microphone().push(*frame));
} catch (...) {
}

void vcrp_session_microphone_mute(vcrp_session* session, bool muted) try {
  if (session != nullptr) static_cast<void>(session->session->microphone().set_muted(muted));
} catch (...) {
}

void vcrp_session_keyboard_set_text(vcrp_session* session, const char* text) try {
  if (session != nullptr && text != nullptr) static_cast<void>(session->session->keyboard().set_text(text));
} catch (...) {
}

void vcrp_session_keyboard_accept(vcrp_session* session) try {
  if (session != nullptr) static_cast<void>(session->session->keyboard().accept());
} catch (...) {
}

void vcrp_session_keyboard_reject(vcrp_session* session) try {
  if (session != nullptr) static_cast<void>(session->session->keyboard().reject());
} catch (...) {
}

void vcrp_session_leave(vcrp_session* session, bool rest_console) try {
  if (session == nullptr) return;
  static_cast<void>(session->session->leave(rest_console ? vcrp::Leave::rest_console : vcrp::Leave::disconnect));
} catch (...) {
}

void vcrp_session_destroy(vcrp_session* session) try {
  if (session == nullptr) return;
  static_cast<void>(session->session->leave());
  static_cast<void>(session->session->wait_until_ended());
  session->session.reset();
  delete session;
} catch (...) {
}

}  // extern "C"
