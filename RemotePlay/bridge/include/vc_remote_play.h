// SPDX-License-Identifier: AGPL-3.0-or-later
// SPDX-FileCopyrightText: 2026 Chendoom
// Vision Captain's Remote Play bridge: a plain C face over chiaki-ng's core
// (RemotePlay/chiaki-ng-core), so Swift never touches C++.
//
// This file is part of Vision Captain. It is licensed under the GNU Affero
// General Public License, version 3 or (at your option) any later version,
// with the additional permissions in LICENSING.md.
#ifndef VC_REMOTE_PLAY_H
#define VC_REMOTE_PLAY_H

#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

/// Opens the core once for the process. `directory` is where it keeps its
/// records between runs; it is created when missing. Returns false when the
/// core could not open. Calling it again while open returns true.
bool vcrp_open(const char *directory);
/// Closes the core. Searches must have been stopped and destroyed first.
void vcrp_close(void);
/// Whether the core is open now.
bool vcrp_is_open(void);
/// The core's version and the commit it was built from, such as
/// "2.0.0 (083f6e3)". The text lives for the process.
const char *vcrp_core_version(void);

/// Whether a console is on, resting, or not answering.
typedef enum vcrp_presence {
  VCRP_PRESENCE_UNKNOWN = 0,
  VCRP_PRESENCE_READY = 1,
  VCRP_PRESENCE_REST_MODE = 2,
  VCRP_PRESENCE_NOT_NEARBY = 3,
} vcrp_presence;

/// One console the search has seen. Texts are UTF-8 and end in a zero byte;
/// one too long for its field is cut short.
typedef struct vcrp_console {
  /// The console's MAC address, as twelve hex digits.
  char hardware_id[24];
  char name[256];
  /// The address it last answered from, or empty.
  char address[256];
  /// The game it reported running, or empty.
  char running_title[256];
  bool is_ps5;
  bool is_paired;
  vcrp_presence presence;
} vcrp_console;

/// What a running search sees now.
typedef struct vcrp_network_view {
  const vcrp_console *consoles;
  size_t console_count;
  /// Whether the device has a network the search can use.
  bool network_available;
  /// Whether the system refused to let the search send, as it does before
  /// local network access is allowed.
  bool permission_denied;
  /// How many addresses each sweep probes one by one, and how many so far.
  size_t targets;
  size_t visited;
} vcrp_network_view;

/// Called on the searching thread each time the view changes. The view and
/// what it points to are only valid during the call.
typedef void (*vcrp_view_callback)(const vcrp_network_view *view, void *context);

typedef enum vcrp_search_result {
  /// The search ran until it was stopped.
  VCRP_SEARCH_STOPPED = 0,
  VCRP_SEARCH_CORE_CLOSED = 1,
  VCRP_SEARCH_INVALID_SUBNET = 2,
  VCRP_SEARCH_BUSY = 3,
  VCRP_SEARCH_NETWORK = 4,
  VCRP_SEARCH_PERMISSION_DENIED = 5,
  VCRP_SEARCH_NOT_AVAILABLE = 6,
} vcrp_search_result;

typedef struct vcrp_search vcrp_search;

vcrp_search *vcrp_search_create(void);
/// Searches the home network until `vcrp_search_stop`. It blocks, so call it
/// off the main thread. The search always broadcasts on the local networks.
/// `subnets` adds networks as CIDR text ("192.0.2.0/24"), each address
/// probed in turn; `probe_own_subnets` probes them even when the device is on
/// them, for a system that will not let an app broadcast.
vcrp_search_result vcrp_search_run(vcrp_search *search, const char *const *subnets, size_t subnet_count,
                                   bool probe_own_subnets, vcrp_view_callback callback, void *context);
/// Ends a running search from any thread. Safe to call more than once.
void vcrp_search_stop(vcrp_search *search);
/// Frees a search that is not running.
void vcrp_search_destroy(vcrp_search *search);

// ---------------------------------------------------------------------------
// People and pairing

/// Called with everything the core must keep between runs, as one text, each
/// time it changes. It holds pairing keys: keep it in the Keychain. It may be
/// called from any thread; don't call back into the core from it.
typedef void (*vcrp_save_callback)(const char *saved, void *context);

/// As `vcrp_open`, giving back the text last handed to `save` (or NULL the
/// first time). The context must stay valid until `vcrp_close`.
bool vcrp_open_saved(const char *directory, const char *saved, vcrp_save_callback save, void *context);

/// Adds the person who plays, known by their PlayStation account id alone: no
/// sign-in to PlayStation Network. `account_id` is the id as a decimal number,
/// or as the base64 text other Remote Play apps show. Returns the account's
/// number, or 0 when the id or the name can't be used. Adding the same
/// account again returns the same number.
uint64_t vcrp_add_player(const char *account_id, const char *name);
/// The first person added, or 0 when there is none.
uint64_t vcrp_first_player(void);

/// The steps of signing in to PlayStation Network with a code.
typedef enum vcrp_sign_in_step {
  VCRP_SIGN_IN_PREPARING = 0,
  /// Waiting for the person to open `approval_url` (or type `user_code` on
  /// Sony's page) and approve. A new code replaces one that expires.
  VCRP_SIGN_IN_AWAITING_APPROVAL = 1,
  VCRP_SIGN_IN_SIGNING_IN = 2,
  VCRP_SIGN_IN_SIGNED_IN = 3,
  VCRP_SIGN_IN_FAILED = 4,
} vcrp_sign_in_step;

/// Called on the signing-in thread at each change. The texts are valid during
/// the call and empty when the step has none.
typedef void (*vcrp_sign_in_callback)(vcrp_sign_in_step step, const char *approval_url, const char *user_code,
                                      void *context);

typedef struct vcrp_sign_in vcrp_sign_in;

vcrp_sign_in *vcrp_sign_in_create(void);
/// Signs in to PlayStation Network: the person approves on Sony's page, on
/// any device, and the account becomes a player. It blocks until approved,
/// refused, stopped, or every code has expired, which can take minutes.
/// `device_name` is what Sony's page calls this device. Returns the account's
/// number, or 0 with `*error` set to the core's `SignInErrorKind` (-1 when
/// the core is closed). The sign-in is kept between runs, in the saved text.
uint64_t vcrp_sign_in_run(vcrp_sign_in *sign_in, const char *device_name, vcrp_sign_in_callback callback,
                          void *context, int *error);
/// Ends a running sign-in from any thread.
void vcrp_sign_in_stop(vcrp_sign_in *sign_in);
/// Frees a sign-in that is not running.
void vcrp_sign_in_destroy(vcrp_sign_in *sign_in);
/// The player's online id (their PlayStation name), or the name they were
/// added with. Copies up to `size` bytes into `name`; false when unknown.
bool vcrp_player_name(uint64_t player, char *name, size_t size);

typedef enum vcrp_pair_result {
  VCRP_PAIR_PAIRED = 0,
  VCRP_PAIR_CORE_CLOSED = 1,
  VCRP_PAIR_UNKNOWN_PLAYER = 2,
  VCRP_PAIR_UNKNOWN_CONSOLE = 3,
  /// The code isn't eight digits.
  VCRP_PAIR_INVALID_CODE = 4,
  VCRP_PAIR_UNREACHABLE = 5,
  /// The console said no: most often a wrong or expired code, or the wrong account.
  VCRP_PAIR_REFUSED = 6,
  VCRP_PAIR_TIMED_OUT = 7,
  VCRP_PAIR_CANCELLED = 8,
  VCRP_PAIR_BUSY = 9,
  /// Remote Play is switched off in the console's settings.
  VCRP_PAIR_REMOTE_PLAY_DISABLED = 10,
  VCRP_PAIR_FAILED = 11,
} vcrp_pair_result;

/// Pairs the player with a console the search has seen, using the eight-digit
/// code from the console's Settings > System > Remote Play > Link Device. It
/// blocks for up to some seconds, so call it off the main thread.
vcrp_pair_result vcrp_pair(uint64_t player, const char *console_hardware_id, const char *code);
/// Forgets a console and its pairing. True when it was known.
bool vcrp_forget_console(const char *console_hardware_id);
/// Wakes a paired console from rest mode and waits until it is on. It blocks
/// for up to about 25 seconds. True when the console is on.
bool vcrp_wake(uint64_t player, const char *console_hardware_id);

/// Signs a player out and forgets them. Pairings stay with their consoles.
bool vcrp_remove_player(uint64_t player);
/// Whether the player is signed in to PlayStation Network now, which playing
/// away from home and pairing without a code need.
bool vcrp_player_signed_in(uint64_t player);

/// Called once for each console the core knows, paired, saved or only seen,
/// whether or not it is answering now.
typedef void (*vcrp_console_callback)(const vcrp_console *console, void *context);
void vcrp_known_consoles(vcrp_console_callback callback, void *context);

/// A console on the player's PlayStation account.
typedef struct vcrp_account_console {
  /// Its id on the account, as hex text.
  char device_uid[80];
  char name[256];
  bool is_ps5;
  bool remote_play_enabled;
} vcrp_account_console;
typedef void (*vcrp_account_console_callback)(const vcrp_account_console *console, void *context);
/// Asks PlayStation Network for the PS5s on a signed-in player's account. It
/// blocks. False when PlayStation Network didn't answer or the player isn't
/// signed in.
bool vcrp_account_consoles(uint64_t player, vcrp_account_console_callback callback, void *context);
/// Pairs with a console on the player's account through PlayStation Network:
/// no code, and from anywhere. It blocks, for up to a minute or so.
vcrp_pair_result vcrp_pair_over_internet(uint64_t player, const vcrp_account_console *console);

/// Writes a line for each of the core's last few HTTP calls into `text`, for
/// finding faults: what it asked, the status that came back or why it failed.
/// No tokens or bodies. Returns the number of bytes written.
size_t vcrp_recent_http_calls(char *text, size_t size);

/// How open the network is to connections from outside: 1 (open), 2
/// (moderate, the usual) or 3 (strict, which can stop play away from home).
/// 0 when it couldn't be worked out. It blocks for some seconds.
int vcrp_nat_type(void);

// ---------------------------------------------------------------------------
// Playing

typedef enum vcrp_codec {
  VCRP_CODEC_H264 = 0,
  VCRP_CODEC_HEVC = 1,
  VCRP_CODEC_HEVC_HDR = 2,
} vcrp_codec;

typedef struct vcrp_play_request {
  /// Picture height: 360, 540, 720 or 1080.
  uint32_t height;
  /// 30 or 60.
  uint32_t fps;
  /// 0 lets the core choose for the height.
  uint32_t bitrate_kbps;
  vcrp_codec codec;
  /// Wake the console first when it is resting.
  bool wake;
  /// Sound channels to ask for: 2 (stereo), 6 (5.1) or 8 (7.1). 0 means stereo.
  uint32_t sound_channels;
  /// Ask the console to treat the controller as a DualSense, so it sends
  /// trigger effects and haptics. Off, it sends plain rumble.
  bool dualsense;
  /// Ask for the PS5's 3D audio, meant for headphones.
  bool audio_3d;
  /// Reach the console over the internet through PlayStation Network rather
  /// than on the home network. Needs a signed-in player.
  bool over_internet;
  /// Let the console's on-screen keyboard be typed from here: the session
  /// then reports `on_keyboard`.
  bool keyboard;
} vcrp_play_request;

typedef enum vcrp_session_state {
  VCRP_SESSION_CONNECTING = 0,
  VCRP_SESSION_PLAYING = 1,
  VCRP_SESSION_LEAVING = 2,
  VCRP_SESSION_ENDED = 3,
} vcrp_session_state;

/// One video frame as the console sent it, in Annex B form.
typedef struct vcrp_video_frame {
  const uint8_t *bytes;
  size_t size;
  /// The codec's parameter sets in Annex B form, given when the picture's
  /// format is new (and on the first frame); otherwise NULL and 0.
  const uint8_t *header;
  size_t header_size;
  bool hevc;
  uint32_t width;
  uint32_t height;
  uint16_t index;
} vcrp_video_frame;

/// How a session ended.
typedef struct vcrp_ending {
  /// The person left, or asked the console to rest.
  bool left;
  /// The core's own cause, an `EndReason::Cause`, or -1.
  int cause;
  /// Why the console ended it, a `ConsoleQuit::Reason`, or -1.
  int console_quit;
  /// Words for a log, in English. Valid during the call.
  const char *words;
} vcrp_ending;

typedef enum vcrp_feedback_kind {
  /// `rumble_left` and `rumble_right`, 0 to 255.
  VCRP_FEEDBACK_RUMBLE = 0,
  /// `triggers`: for L2 then R2, a mode byte and ten parameter bytes, as a
  /// DualSense takes them.
  VCRP_FEEDBACK_TRIGGERS = 1,
  /// `red`, `green`, `blue` for the light bar.
  VCRP_FEEDBACK_LIGHTBAR = 2,
  /// `player`: the player number lights.
  VCRP_FEEDBACK_PLAYER = 3,
  /// `haptics`: stereo 16-bit sound at 3000 Hz for the controller's haptic motors.
  VCRP_FEEDBACK_HAPTICS = 4,
  /// The console asks for the controller's motion to be zeroed.
  VCRP_FEEDBACK_MOTION_RESET = 5,
} vcrp_feedback_kind;

typedef struct vcrp_feedback {
  vcrp_feedback_kind kind;
  uint8_t rumble_left;
  uint8_t rumble_right;
  uint8_t triggers[22];
  uint8_t red;
  uint8_t green;
  uint8_t blue;
  uint8_t player;
  const int16_t *haptics;
  /// Frames of two samples each.
  size_t haptic_frames;
} vcrp_feedback;

/// What a session tells the app. Every call comes on one of the session's own
/// threads, never the main thread; none may block.
typedef struct vcrp_session_callbacks {
  void *context;
  void (*on_state)(vcrp_session_state state, void *context);
  /// A step of connecting, a `ConnectStep`, for a progress line.
  void (*on_connect_step)(int step, void *context);
  /// Return false when the frame can't be taken now: it is counted as lost
  /// and the console is asked for a keyframe.
  bool (*on_video)(const vcrp_video_frame *frame, void *context);
  /// Decoded game sound: `frames` frames of interleaved 16-bit samples.
  void (*on_audio)(const int16_t *samples, size_t frames, uint32_t channels, uint32_t rate, void *context);
  /// The console wants its four-digit login passcode. `wrong_before` when the
  /// last one sent was wrong.
  void (*on_login_pin_needed)(bool wrong_before, void *context);
  /// What the console wants the controller to do; see `vcrp_feedback`.
  void (*on_feedback)(const vcrp_feedback *feedback, void *context);
  /// The console's on-screen keyboard opened (`text` is what it holds),
  /// changed its text, or closed (`open` false).
  void (*on_keyboard)(bool open, const char *text, void *context);
  /// The console started or stopped withholding its picture, as it does for
  /// some films and screens.
  void (*on_picture_blocked)(bool blocked, void *context);
  /// Nothing has come from the console for a while (`waiting` true), or it
  /// has come back.
  void (*on_connection_waiting)(bool waiting, void *context);
  /// The last call the session makes.
  void (*on_ended)(const vcrp_ending *ending, void *context);
} vcrp_session_callbacks;

typedef enum vcrp_start_result {
  VCRP_START_STARTED = 0,
  VCRP_START_CORE_CLOSED = 1,
  VCRP_START_UNKNOWN_PLAYER = 2,
  VCRP_START_UNKNOWN_CONSOLE = 3,
  VCRP_START_BUSY = 4,
  VCRP_START_NOT_PAIRED = 5,
  VCRP_START_UNREACHABLE = 6,
  VCRP_START_REMOTE_PLAY_DISABLED = 7,
  VCRP_START_INVALID_REQUEST = 8,
  VCRP_START_FAILED = 9,
} vcrp_start_result;

/// A DualSense's state. Sticks run -32768...32767 with up and left negative;
/// triggers 0...255. Buttons are `vcrp_button` bits.
typedef struct vcrp_controller_state {
  uint32_t buttons;
  uint8_t l2;
  uint8_t r2;
  int16_t left_x;
  int16_t left_y;
  int16_t right_x;
  int16_t right_y;
  /// Up to two fingers on the touchpad. Each has an id from 0 to 127 that
  /// stays the same while the finger is down, or -1 for no finger. The pad is
  /// 1920 wide and 1079 high.
  int8_t touch_id[2];
  uint16_t touch_x[2];
  uint16_t touch_y[2];
  /// Motion, when `has_motion`: rotation rate in radians a second, gravity
  /// and acceleration in g, and the orientation as a quaternion.
  bool has_motion;
  float gyro[3];
  float accel[3];
  float orientation[4];
} vcrp_controller_state;

typedef enum vcrp_button {
  VCRP_BUTTON_CROSS = 1 << 0,
  VCRP_BUTTON_CIRCLE = 1 << 1,
  VCRP_BUTTON_SQUARE = 1 << 2,
  VCRP_BUTTON_TRIANGLE = 1 << 3,
  VCRP_BUTTON_DPAD_LEFT = 1 << 4,
  VCRP_BUTTON_DPAD_RIGHT = 1 << 5,
  VCRP_BUTTON_DPAD_UP = 1 << 6,
  VCRP_BUTTON_DPAD_DOWN = 1 << 7,
  VCRP_BUTTON_L1 = 1 << 8,
  VCRP_BUTTON_R1 = 1 << 9,
  VCRP_BUTTON_L3 = 1 << 10,
  VCRP_BUTTON_R3 = 1 << 11,
  VCRP_BUTTON_OPTIONS = 1 << 12,
  VCRP_BUTTON_CREATE = 1 << 13,
  VCRP_BUTTON_TOUCHPAD = 1 << 14,
  VCRP_BUTTON_PS = 1 << 15,
} vcrp_button;

/// What a running session measures.
typedef struct vcrp_statistics {
  double measured_bitrate_mbps;
  double packet_loss;
  double round_trip_ms;
  uint64_t frames_received;
  uint64_t frames_lost;
  /// How unevenly packets arrive, in milliseconds.
  double jitter_ms;
  /// Frames rebuilt from the stream's own repair data.
  uint64_t frames_repaired;
  /// What the console says it is sending, when it says: 0 otherwise.
  uint32_t console_width;
  uint32_t console_height;
  uint32_t console_round_trip_ms;
  /// Controller states queued and not yet sent to the console.
  uint32_t controller_pending;
} vcrp_statistics;

typedef struct vcrp_session vcrp_session;

/// Starts playing a paired console. On success `*session` is the session,
/// which reports through `callbacks` until `on_ended`; the callbacks' context
/// must stay valid until `vcrp_session_destroy` returns. One session at a time.
vcrp_start_result vcrp_session_start(uint64_t player, const char *console_hardware_id,
                                     const vcrp_play_request *request, const vcrp_session_callbacks *callbacks,
                                     vcrp_session **session);
/// Sends the controller's state. Call it whenever the state changes.
void vcrp_session_send_controller(vcrp_session *session, const vcrp_controller_state *state);
/// Tells the session a decoded frame reached the screen. False when the
/// session is over and the frame shouldn't be shown.
bool vcrp_session_video_presented(vcrp_session *session);
/// Tells the session the decoder couldn't use a frame it had taken.
void vcrp_session_video_rejected(vcrp_session *session, uint16_t frame_index, int cause);
/// Asks the console for a keyframe, such as after the decoder was rebuilt.
void vcrp_session_request_keyframe(vcrp_session *session);
/// Sends the console's four-digit login passcode. False when it isn't four digits.
bool vcrp_session_send_login_pin(vcrp_session *session, const char *pin);
bool vcrp_session_statistics(vcrp_session *session, vcrp_statistics *statistics);
/// Asks the console to go to its home screen, as the PS button does.
void vcrp_session_go_home(vcrp_session *session);
/// Turns the PS5's 3D audio on or off while playing.
void vcrp_session_set_audio_3d(vcrp_session *session, bool enabled);
/// Opens the microphone to the console for party chat. False when refused.
bool vcrp_session_microphone_open(vcrp_session *session);
/// Sends 10 ms of microphone sound: 480 frames of stereo 16-bit at 48 kHz.
/// `count` is how many samples `samples` holds; anything but 960 is dropped.
void vcrp_session_microphone_push(vcrp_session *session, const int16_t *samples, size_t count);
void vcrp_session_microphone_mute(vcrp_session *session, bool muted);
/// Types into the console's on-screen keyboard while it is open: replaces
/// its text, then `accept` enters it or `reject` closes the keyboard.
void vcrp_session_keyboard_set_text(vcrp_session *session, const char *text);
void vcrp_session_keyboard_accept(vcrp_session *session);
void vcrp_session_keyboard_reject(vcrp_session *session);
/// Starts leaving, with the console put to rest when `rest_console`. Returns
/// at once; `on_ended` follows.
void vcrp_session_leave(vcrp_session *session, bool rest_console);
/// Leaves if still playing, waits for the end, and frees the session. No
/// callback comes after it returns. Don't call it from a callback.
void vcrp_session_destroy(vcrp_session *session);

#ifdef __cplusplus
}
#endif

#endif
