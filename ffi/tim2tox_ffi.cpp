#include "tim2tox_ffi.h"
#include <V2TIMManager.h>
#include <V2TIMGroupManager.h>
#include <V2TIMListener.h>
#include <V2TIMMessage.h>
#include <V2TIMCallback.h>
#include <V2TIMFriendshipManager.h>
#include <V2TIMMessageManager.h>
#include <mutex>
#include <queue>
#include <deque>
#include <cstring>
#include <unordered_map>
#include <string>
#include <string_view>
#include <vector>
#include <array>
#include <atomic>
#include <memory>
#include <mutex>
#include <condition_variable>
#include <cerrno>
#include <filesystem>
#include <set>
#include <system_error>
#include <limits>
#include "ToxManager.h"
#include "ToxUtil.h"
#include "Nat64Synthesis.h"
#include "V2TIMManagerImpl.h"
#include "toxcore/tox_private.h"
#include "V2TIMMessageManagerImpl.h"
#include "V2TIMLog.h"
#include "dart_send_message_contract.h"
#include "irc_client_api.h"
#include "V2TIMSignalingManager.h"
#include "V2TIMSignalingManagerImpl.h"  // For CheckTimeouts() in iterate hook
// For CheckMuteExpiries() in iterate hook. Explicit path: include/ still holds
// a stale legacy V2TIMGroupManagerImpl.h that shadows the real one on the
// include path.
#include "../source/V2TIMGroupManagerImpl.h"
#ifdef BUILD_TOXAV
#include "ToxAVManager.h"
#endif
#ifdef _WIN32
// Windows: provide a tiny dlfcn-like shim using LoadLibrary/GetProcAddress.
// Prevent windows.h from including winsock.h (which conflicts with winsock2.h).
#ifndef _WINSOCKAPI_
#define _WINSOCKAPI_
#endif
#ifndef NOMINMAX
#define NOMINMAX
#endif
#include <windows.h>
#ifndef RTLD_LAZY
#define RTLD_LAZY 0
#endif
static void* tim2tox_dlopen(const char* filename, int /*flags*/) {
    if (!filename) return nullptr;
    return reinterpret_cast<void*>(LoadLibraryA(filename));
}
static void* tim2tox_dlsym(void* handle, const char* symbol) {
    if (!handle || !symbol) return nullptr;
    return reinterpret_cast<void*>(GetProcAddress(reinterpret_cast<HMODULE>(handle), symbol));
}
static void tim2tox_dlclose(void* handle) {
    if (!handle) return;
    FreeLibrary(reinterpret_cast<HMODULE>(handle));
}
static const char* tim2tox_dlerror() {
    // Best-effort: keep build-time compilation simple.
    return "dlfcn stub: LoadLibrary/GetProcAddress failed";
}
#define dlopen tim2tox_dlopen
#define dlsym tim2tox_dlsym
#define dlclose tim2tox_dlclose
#define dlerror tim2tox_dlerror
#else
#include <dlfcn.h>
#endif
#include <V2TIMManager.h>
#include <unordered_map>
#include <unordered_set>
#include <map>
#include <cstdio>
#include <cstdlib>
#include <sys/stat.h>
#ifndef _WIN32
#include <unistd.h>
#endif
#include <errno.h>
#include <cstring>
#include <cctype>
#include <sstream>
#include <iomanip>
#include "../third_party/c-toxcore/toxencryptsave/toxencryptsave.h"
#include "../third_party/c-toxcore/toxcore/tox.h"
#include "../third_party/c-toxcore/toxcore/tox_private.h"
#include "../third_party/c-toxcore/toxcore/tox_dispatch.h"
#include "../third_party/c-toxcore/toxcore/DHT.h"
#include "json_parser.h"
#include "callback_bridge.h"
#include "file_io_compat.h"
#include "event_line_parser.h"
#ifndef _WIN32
#include <arpa/inet.h>
#include <netinet/in.h>
#include <sys/socket.h>
#else
#include <winsock2.h>
#include <ws2tcpip.h>
#endif

// mkdir wrapper: MSVC on Windows uses _mkdir and doesn't take mode.
#ifdef _WIN32
#include <direct.h>
static inline int tim2tox_mkdir(const char* path, int /*mode*/) {
    return _mkdir(path);
}
#else
static inline int tim2tox_mkdir(const char* path, int mode) {
    return mkdir(path, mode);
}
#endif

// Forward declarations (defined later in this file)
V2TIMManagerImpl* GetCurrentInstance();
int64_t GetCurrentInstanceId();
int64_t GetInstanceIdFromManager(V2TIMManagerImpl* manager);
// Session epoch (V2TIMManagerImpl::GetSessionEpoch) of `instance_id` RIGHT
// NOW: a value that changes on every InitSDK and is 0 while no session is
// live. Queued poll records are stamped with it so a record left behind by
// one account cannot be handed to the next account that reuses the same
// instance id. Never blocks: see the definition.
int64_t CurrentSessionEpochForInstance(int64_t instance_id);
int64_t GetReceiverInstanceOverride(void);
void SetReceiverInstanceOverride(int64_t id);
void ClearReceiverInstanceOverride(void);
int GetReceiverCustomRouteOverride(void);
void SetReceiverCustomRouteOverride(uint8_t route);
void ClearReceiverCustomRouteOverride(void);
int GetReceiverTextKindOverride(void);
void SetReceiverTextKindOverride(int kind);
void ClearReceiverTextKindOverride(void);
// Tox NGC pseudo message id of the group message currently being delivered.
// -1 means "absent" (routes with no Tox_Group_Message_Id, e.g. legacy
// conference or custom packets). See the gtext:/gaction: line format below.
int64_t GetReceiverGroupMessageIdOverride(void);
void SetReceiverGroupMessageIdOverride(int64_t id);
void ClearReceiverGroupMessageIdOverride(void);
// Pseudo message id of the FIRST fragment of the group message this thread is
// currently sending; -1 when the last send produced none (conference route,
// or a failure). Read via tim2tox_ffi_last_group_send_message_id().
void SetLastGroupSendMessageId(int64_t id);
// Hex per-group public key the author is known by INSIDE the group it just
// sent to. Peers see this key as the message sender (NGC identities are
// per-group), so it is the only sender component both sides can agree on.
void SetLastGroupSendSelfKey(const char* hex);

// Test instance management (for multi-instance testing) - moved outside namespace for GetCurrentInstance access
static std::mutex g_test_instances_mutex;
static std::unordered_map<int64_t, V2TIMManagerImpl*> g_test_instances;
// The live-location FFI pins a manager across an iterate-serialized call.
// The raw compatibility registry is intentionally left intact.
static std::unordered_map<int64_t, std::shared_ptr<V2TIMManagerImpl>> g_live_location_instance_owners;

static std::unordered_map<V2TIMManagerImpl*, int64_t> g_instance_to_id; // Reverse map: V2TIMManagerImpl* -> instance_id
static int64_t g_next_instance_id = 1;
static int64_t g_current_instance_id = 0; // 0 means use default instance
// Sentinel for "manager not in map" (instance being torn down). Callers must not route to instance 0.
static constexpr int64_t kInstanceIdDestroyed = -1;
static constexpr uint64_t kAvatarMaxBytes = 10ULL * 1024ULL * 1024ULL;

// Test instance options (for passing Tox_Options to InitSDK)
// Made non-static so V2TIMManagerImpl can access it
struct TestInstanceOptions {
    int local_discovery_enabled;
    int ipv6_enabled;
    // UDP bind range handed to ToxManager::initialize for THIS instance.
    // 0/0 keeps toxcore's default range (33445..33545). Set by
    // tim2tox_ffi_create_bootstrap_instance so a LAN bootstrap node can honour
    // the port the user asked for instead of silently landing on the first
    // free default port.
    int udp_start_port = 0;
    int udp_end_port = 0;
};

// Global test instance options (accessible from V2TIMManagerImpl)
std::mutex g_test_instance_options_mutex;
std::unordered_map<int64_t, TestInstanceOptions> g_test_instance_options;

// Global known groups list (synchronized from Dart layer) - moved outside namespace for FFI access
// This is a simple, direct approach: Dart layer updates this list when knownGroups changes,
// and C++ layer reads from it directly without complex recursion protection
// Changed to per-instance storage for multi-instance support
static std::mutex g_known_groups_mutex;
static std::map<int64_t, std::vector<std::string>> g_known_groups_list; // instance_id -> List of group IDs

// Global chat_id storage (groupID -> chat_id mapping) - moved outside namespace for FFI access
// This is used to rebuild the group_id_to_group_number_ mapping after restart
// Changed to per-instance storage for multi-instance support
static std::mutex g_chat_id_storage_mutex;
static std::map<int64_t, std::unordered_map<std::string, std::string>> g_group_id_to_chat_id; // instance_id -> (groupID -> 64-char hex chat_id)

// Global group type storage (groupID -> groupType mapping) - moved outside namespace for FFI access
// This is used to distinguish between "group" (new API) and "conference" (old API) after restart
// Changed to per-instance storage for multi-instance support
static std::mutex g_group_type_storage_mutex;
static std::map<int64_t, std::unordered_map<std::string, std::string>> g_group_id_to_group_type; // instance_id -> (groupID -> "group" or "conference")

// Global auto-accept group invites setting - moved outside namespace for FFI access
// This setting controls whether group invitations are automatically accepted
// Changed to per-instance storage for multi-instance support
static std::mutex g_auto_accept_group_invites_mutex;
static std::map<int64_t, bool> g_auto_accept_group_invites; // instance_id -> bool (default false)

namespace {
std::atomic<tim2tox_event_cb> g_cb{nullptr};
std::atomic<void*> g_cb_user{nullptr};

size_t SafeCStringLength(const char* value) {
    return value ? std::strlen(value) : 0;
}

int HasCStringValue(const char* value) {
    return value && value[0] != '\0' ? 1 : 0;
}

int BoolMetadata(bool value) {
    return value ? 1 : 0;
}

// IRC dynamic library handle
void* g_irc_lib_handle = nullptr;
bool g_irc_lib_loaded = false;
std::mutex g_irc_lib_mutex;

// IRC API function pointers
typedef int (*irc_init_t)(void);
typedef void (*irc_shutdown_t)(void);
typedef int (*irc_connect_channel_t)(const char*, int, const char*, const char*, const char*, const char*, const char*, int, const char*);
typedef int (*irc_disconnect_channel_t)(const char*);
typedef int (*irc_send_message_t)(const char*, const char*);
typedef int (*irc_is_connected_t)(const char*);
typedef void (*irc_set_message_callback_t)(irc_message_callback_t, void*);
typedef void (*irc_set_tox_message_callback_t)(tox_group_message_callback_t, void*);
typedef int (*irc_forward_tox_message_t)(const char*, const char*, const char*);
typedef void (*irc_set_connection_status_callback_t)(irc_connection_status_callback_t, void*);
typedef void (*irc_set_user_list_callback_t)(irc_user_list_callback_t, void*);
typedef void (*irc_set_user_join_part_callback_t)(irc_user_join_part_callback_t, void*);

irc_init_t g_irc_init = nullptr;
irc_shutdown_t g_irc_shutdown = nullptr;
irc_connect_channel_t g_irc_connect_channel = nullptr;
irc_disconnect_channel_t g_irc_disconnect_channel = nullptr;
irc_send_message_t g_irc_send_message = nullptr;
irc_is_connected_t g_irc_is_connected = nullptr;
irc_set_message_callback_t g_irc_set_message_callback = nullptr;
irc_set_tox_message_callback_t g_irc_set_tox_message_callback = nullptr;
irc_forward_tox_message_t g_irc_forward_tox_message = nullptr;
irc_set_connection_status_callback_t g_irc_set_connection_status_callback = nullptr;
irc_set_user_list_callback_t g_irc_set_user_list_callback = nullptr;
irc_set_user_join_part_callback_t g_irc_set_user_join_part_callback = nullptr;

std::mutex g_tim2tox_irc_callback_mutex;
tim2tox_irc_connection_status_callback_t g_tim2tox_irc_connection_status_callback = nullptr;
tim2tox_irc_user_list_callback_t g_tim2tox_irc_user_list_callback = nullptr;
tim2tox_irc_user_join_part_callback_t g_tim2tox_irc_user_join_part_callback = nullptr;
void* g_tim2tox_irc_connection_status_user_data = nullptr;
void* g_tim2tox_irc_user_list_user_data = nullptr;
void* g_tim2tox_irc_user_join_part_user_data = nullptr;

char* duplicate_irc_callback_string(const char* value) {
    if (!value) return nullptr;
    const size_t length = std::strlen(value);
    char* copy = static_cast<char*>(std::malloc(length + 1));
    if (!copy) return nullptr;
    std::memcpy(copy, value, length);
    copy[length] = '\0';
    return copy;
}

void tim2tox_irc_connection_status_callback_bridge(
    const char* channel,
    irc_connection_status_t status,
    const char* message,
    void*) {
    tim2tox_irc_connection_status_callback_t callback = nullptr;
    void* user_data = nullptr;
    {
        std::lock_guard<std::mutex> lock(g_tim2tox_irc_callback_mutex);
        callback = g_tim2tox_irc_connection_status_callback;
        user_data = g_tim2tox_irc_connection_status_user_data;
    }
    if (!callback) return;
    callback(
        duplicate_irc_callback_string(channel),
        static_cast<tim2tox_irc_connection_status_t>(status),
        duplicate_irc_callback_string(message),
        user_data);
}

void tim2tox_irc_user_list_callback_bridge(
    const char* channel,
    const char* users,
    void*) {
    tim2tox_irc_user_list_callback_t callback = nullptr;
    void* user_data = nullptr;
    {
        std::lock_guard<std::mutex> lock(g_tim2tox_irc_callback_mutex);
        callback = g_tim2tox_irc_user_list_callback;
        user_data = g_tim2tox_irc_user_list_user_data;
    }
    if (!callback) return;
    callback(
        duplicate_irc_callback_string(channel),
        duplicate_irc_callback_string(users),
        user_data);
}

void tim2tox_irc_user_join_part_callback_bridge(
    const char* channel,
    const char* nickname,
    int joined,
    void*) {
    tim2tox_irc_user_join_part_callback_t callback = nullptr;
    void* user_data = nullptr;
    {
        std::lock_guard<std::mutex> lock(g_tim2tox_irc_callback_mutex);
        callback = g_tim2tox_irc_user_join_part_callback;
        user_data = g_tim2tox_irc_user_join_part_user_data;
    }
    if (!callback) return;
    callback(
        duplicate_irc_callback_string(channel),
        duplicate_irc_callback_string(nickname),
        joined,
        user_data);
}

} // namespace

// Forward declarations
struct GlobalState;

// Helper function to enqueue connection status events
// This will be defined after GlobalState is complete
void enqueue_conn_event(const char* event);

// SDKListenerImpl and SimpleMsgListenerImpl moved outside namespace so they can be used by GlobalState
class SDKListenerImpl : public V2TIMSDKListener {
public:
    void OnConnectSuccess() override {
        // Route via polling queue to avoid FFI callback from background thread
        // Flutter will poll and handle this event in its isolate
        // DO NOT call FFI callback directly from background thread - it will crash
        enqueue_conn_event("conn:success");
    }
    void OnConnectFailed(int code, const V2TIMString& msg) override {
        // Route via polling queue to avoid FFI callback from background thread
        // DO NOT call FFI callback directly from background thread - it will crash
        enqueue_conn_event("conn:failed");
    }
    void OnUserStatusChanged(const V2TIMUserStatusVector&) override {}
};

static std::string HexEncodeWithRoute(
    uint8_t route,
    const uint8_t* data,
    size_t size) {
    static constexpr char kHexDigits[] = "0123456789abcdef";
    std::string encoded((size + 1) * 2, '\0');
    encoded[0] = kHexDigits[route >> 4];
    encoded[1] = kHexDigits[route & 0x0f];
    for (size_t i = 0; i < size; ++i) {
        encoded[(i + 1) * 2] = kHexDigits[data[i] >> 4];
        encoded[(i + 1) * 2 + 1] = kHexDigits[data[i] & 0x0f];
    }
    return encoded;
}

static std::string LowerHex(const uint8_t* data, size_t size) {
    static constexpr char kHexDigits[] = "0123456789abcdef";
    std::string encoded(size * 2, '\0');
    for (size_t i = 0; i < size; ++i) {
        encoded[i * 2] = kHexDigits[data[i] >> 4];
        encoded[i * 2 + 1] = kHexDigits[data[i] & 0x0f];
    }
    return encoded;
}

static int CopyPayloadOrReturnRequiredCapacity(const std::string& payload, char* buffer,
                                               int buffer_len) {
    const size_t payload_size = payload.size();
    if (payload_size > static_cast<size_t>(std::numeric_limits<int>::max()) - 1) {
        return std::numeric_limits<int>::min();
    }
    const int required_capacity = static_cast<int>(payload_size) + 1;
    if (buffer_len <= 0) return -required_capacity;
    if (!buffer) return 0;
    if (required_capacity > buffer_len) {
        return -required_capacity;
    }

    const int bytes_written = static_cast<int>(payload_size);
    if (bytes_written > 0) memcpy(buffer, payload.data(), payload_size);
    buffer[bytes_written] = 0;
    return bytes_written;
}

// --- Bounded text-event queue ------------------------------------------------
// Every Platform-path event (messages, file / connection / profile events)
// waits here until FfiChatService polls it: at most 200 events per poll tick,
// ticks 16 ms..1 s apart depending on activity, and none at all while a mobile
// app is suspended. Remote peers drive most producers, so a flood that outruns
// the drain used to grow native memory without bound.
//
// Events are classed by line prefix; when a SOFT cap is reached the oldest
// events are evicted class by class:
//   kLossy  typing:, and progress_send:/progress_recv: before the final 100%
//           update — each is superseded by the next one anyway.
//   kChat   c2c:/c2caction:/c2cbin:/gtext:/gaction:/gcustombin: (ordinary
//           message content), oldest first.
//   kState  everything else (conn:, file_request:, file_done:, final
//           progress, file control, avatar / nickname / status changes, ...):
//           never evicted to make room. They are admitted beyond the soft caps
//           up to the HARD caps; only a new state event arriving past those is
//           refused.
// No drop is silent: each is counted per class
// (tim2tox_ffi_get_text_queue_drop_count) and logged, rate-limited, without
// its content.
namespace text_queue {
enum EventClass : uint8_t { kLossy = 0, kChat = 1, kState = 2, kClassCount = 3 };
// Normal backlog is a few hundred events; 64K / 32 MiB holds hours of a busy
// suspended session (a chat event is ~0.1-3 KiB) before anything is evicted.
constexpr size_t kSoftMaxEvents = 64 * 1024;
constexpr size_t kSoftMaxBytes = 32u * 1024u * 1024u;
constexpr size_t kHardMaxEvents = 2 * kSoftMaxEvents;
constexpr size_t kHardMaxBytes = 2 * kSoftMaxBytes;
// Consumed/evicted slots are tombstoned in place (keeps FIFO order and O(1)
// eviction); rebuild once they outnumber the live events by this margin.
constexpr size_t kCompactMinTombstones = 4096;
// Stamp for a record whose session could not be determined at enqueue time.
// Never rejected at poll time (see CurrentSessionEpochForInstance).
constexpr int64_t kSessionEpochUnknown = -1;
// "Drop every record for this instance", whatever it is stamped with.
constexpr int64_t kSessionEpochNone = 0;

static std::atomic<int64_t> g_drops[kClassCount];

inline bool HasPrefix(const std::string& line, const char* prefix) {
    return line.compare(0, std::strlen(prefix), prefix) == 0;
}

// progress_send:<uid>:<done>:<total>
// progress_recv:<instance>:<uid>:<done>:<total>:<path>
// `done_field` is the 0-based ':' field holding <done>.
inline bool IsFinalProgress(const std::string& line, int done_field) {
    std::string_view view(line);
    std::string_view done;
    std::string_view total;
    size_t pos = 0;
    for (int field = 0; field <= done_field + 1; ++field) {
        const size_t colon = view.find(':', pos);
        const std::string_view part =
            view.substr(pos, colon == std::string_view::npos ? std::string_view::npos : colon - pos);
        if (field == done_field) done = part;
        if (field == done_field + 1) total = part;
        if (colon == std::string_view::npos) break;
        pos = colon + 1;
    }
    return !done.empty() && done == total;
}

inline EventClass Classify(const std::string& line) {
    if (HasPrefix(line, "typing:")) return kLossy;
    if (HasPrefix(line, "progress_send:")) return IsFinalProgress(line, 2) ? kState : kLossy;
    if (HasPrefix(line, "file_send_progress:")) return IsFinalProgress(line, 3) ? kState : kLossy;
    if (HasPrefix(line, "progress_recv:")) return IsFinalProgress(line, 3) ? kState : kLossy;
    if (HasPrefix(line, "c2c:") || HasPrefix(line, "c2caction:") ||
        HasPrefix(line, "c2cbin:") || HasPrefix(line, "gtext:") ||
        HasPrefix(line, "gaction:") || HasPrefix(line, "gcustombin:") ||
        HasPrefix(line, "annotation:") ||
        HasPrefix(line, "rendezvous_packet:")) {
        return kChat;
    }
    return kState;
}

static void RecordDrop(EventClass cls, int64_t instance_id, const std::string& line, const char* why) {
    const int64_t n = g_drops[cls].fetch_add(1, std::memory_order_relaxed) + 1;
    // First drop, then every 1000th per class: a flood must not flood the log.
    if (n == 1 || n % 1000 == 0) {
        const size_t colon = line.find(':');
        const std::string kind = line.substr(0, colon == std::string::npos ? 0 : colon);
        V2TIM_LOG(kWarning,
                  "[ffi] text queue {}: dropped class={} kind={} instance={} bytes={} (class drops so far={})",
                  why, static_cast<int>(cls), kind, (long long)instance_id, line.size(), (long long)n);
    }
}
}  // namespace text_queue

class SimpleMsgListenerImpl : public V2TIMSimpleMsgListener {
public:
    void enqueue_text_line_for_instance(int64_t instance_id, const std::string& s,
                                       int64_t source_epoch = 0) {
        using namespace text_queue;
        const EventClass cls = Classify(s);
        // Which SESSION produced this record. Resolved before the queue lock
        // (it may take the instance registry's) and stored with the record:
        // an unpolled record of account A must never be handed to account B
        // after B's login reused the same instance id.
        const int64_t session_epoch = source_epoch > 0 ? source_epoch
            : CurrentSessionEpochForInstance(instance_id);
        std::lock_guard<std::mutex> lock(m_);
        // Make room under the soft caps: oldest lossy events first, then (not
        // for a lossy newcomer — a typing update never displaces a message)
        // the oldest chat events. State events are never evicted for room.
        while (over_caps_locked(s.size(), kSoftMaxEvents, kSoftMaxBytes) &&
               (evict_oldest_locked(kLossy) ||
                (cls != kLossy && evict_oldest_locked(kChat)))) {
        }
        if (over_caps_locked(s.size(), kSoftMaxEvents, kSoftMaxBytes)) {
            // Nothing it may displace is left. A lossy/chat newcomer is
            // dropped itself; a state event is admitted up to the hard caps.
            if (cls != kState) {
                RecordDrop(cls, instance_id, s, "full (state backlog)");
                return;
            }
            if (over_caps_locked(s.size(), kHardMaxEvents, kHardMaxBytes)) {
                RecordDrop(cls, instance_id, s, "hard cap reached");
                return;
            }
        }
        const uint64_t seq = text_q_front_seq_ + text_q_.size();
        text_q_.push_back(TextEvent{instance_id, s, cls, true, session_epoch});
        if (cls != kState) text_evictable_[cls].push_back(seq);
        ++text_live_events_;
        text_live_bytes_ += s.size();
        ++text_live_per_instance_[instance_id];
    }

    void enqueue_text_line(const std::string& s) {
        int64_t instance_id =
            tim2tox::event_line::ParseInstanceIdFromLine(s);
        if (instance_id == 0) {
            instance_id = GetReceiverInstanceOverride();
        }
        enqueue_text_line_for_instance(instance_id, s);
    }
    void OnRecvC2CTextMessage(const V2TIMString& id, const V2TIMUserFullInfo& sender, const V2TIMString& text) override {
        const char* prefix = GetReceiverTextKindOverride() == 1
            ? "c2caction:"
            : "c2c:";
        std::string line = std::string(prefix) + sender.userID.CString();
        if (GetReceiverCustomRouteOverride() ==
                static_cast<int>(tim2tox::control::Type::kMessageAnnotation) && !id.Empty()) {
            line += "|";
            line += id.CString();
        }
        line += ":";
        line += text.CString();
        enqueue_text_line(line);
    }
    void OnRecvC2CCustomMessage(const V2TIMString&, const V2TIMUserFullInfo& sender, const V2TIMBuffer& customData) override {
        const int route_override = GetReceiverCustomRouteOverride();
        const uint8_t route = route_override >= 0
            ? static_cast<uint8_t>(route_override)
            : 3;
        std::string line = std::string("c2cbin:") + sender.userID.CString() +
            ":" + HexEncodeWithRoute(route, customData.Data(), customData.Size());
        enqueue_text_line(line);
    }
    void OnRecvGroupTextMessage(const V2TIMString& msgID, const V2TIMString& groupID, const V2TIMGroupMemberFullInfo& sender, const V2TIMString& text) override {
        const char* prefix = GetReceiverTextKindOverride() == 1
            ? "gaction:"
            : "gtext:";
        // Header is `<gid>|<sender>` plus an OPTIONAL `|m<pseudoId>` segment.
        // The pseudo id is toxcore's Tox_Group_Message_Id: the sender mints one
        // random_u32 per group message and packs it INTO the broadcast, so every
        // member decodes the same value — it is the only cross-peer identity a
        // group message has. Routes without one (legacy conference, custom
        // packets) simply omit the segment, and the Dart parser falls back to
        // the two-segment form, so old/new parsers and producers interoperate.
        const int64_t pseudo_id = GetReceiverGroupMessageIdOverride();
        std::string header = std::string(prefix) + groupID.CString() + "|" + sender.userID.CString();
        if (pseudo_id >= 0) {
            header += "|m" + std::to_string(static_cast<uint32_t>(pseudo_id));
        }
        header += ":";
        std::string line = header + text.CString();
        enqueue_text_line(line);
    }
    void OnRecvGroupCustomMessage(const V2TIMString& msgID, const V2TIMString& groupID, const V2TIMGroupMemberFullInfo& sender, const V2TIMBuffer& customData) override {
        const int64_t instance_id = GetReceiverInstanceOverride();
        const std::string payload = LowerHex(customData.Data(), customData.Size());
        std::string line = std::string("gcustombin:") + groupID.CString() + "|" + sender.userID.CString() + ":" + payload;
        enqueue_text_line_for_instance(instance_id, line);
    }
    // instance_id: only return events for this instance (or broadcast events
    // with id 0). session_epoch is that instance's LIVE session epoch; records
    // stamped with a different one belong to a previous account on the same
    // instance id and are dropped here rather than delivered.
    int poll_text(int64_t instance_id, int64_t session_epoch, char* buf, int len) {
        std::lock_guard<std::mutex> lock(m_);
        // Once per session, not per poll: the stamp only changes at InitSDK.
        if (session_epoch > 0) {
            const auto seen = text_polled_epoch_.find(instance_id);
            if (seen == text_polled_epoch_.end() || seen->second != session_epoch) {
                const size_t dropped =
                    purge_locked(instance_id, session_epoch);
                text_polled_epoch_[instance_id] = session_epoch;
                if (dropped > 0) {
                    V2TIM_LOG(kWarning,
                              "[ffi] text queue: dropped {} record(s) left by a "
                              "previous session of instance {}",
                              (unsigned long long)dropped,
                              (long long)instance_id);
                }
            }
        }
        // Nothing queued for this instance or for broadcast: skip the scan.
        if (live_count_for_locked(0) == 0 &&
            (instance_id == 0 || live_count_for_locked(instance_id) == 0)) {
            return 0;
        }
        // Oldest matching event, in arrival order. Events for other instances
        // stay where they are (they used to be rotated to the back, reordering
        // them behind newer events).
        for (size_t i = 0; i < text_q_.size(); ++i) {
            TextEvent& event = text_q_[i];
            if (!event.live) continue;
            if (event.instance_id == 0 || event.instance_id == instance_id) {
                // Each dequeue returns exactly one opaque queued record. The
                // payload may legally contain newlines, so callers must treat
                // the returned bytes as a single event and never split on '\n'.
                // Need room for the bytes plus the NUL terminator. If it does
                // not fit, return the required size as a NEGATIVE value and
                // leave the event queued — the caller grows its buffer and
                // retries. (Previously the event was copied truncated and
                // popped, silently losing the tail of a long file path.)
                const int n = CopyPayloadOrReturnRequiredCapacity(event.line, buf, len);
                if (n < 0) return n;
                remove_locked(i);
                return n;
            }
        }
        return 0;
    }
    // Drop everything still queued for `instance_id` (text and custom) —
    // called when its session ends. Without it a record nobody polled stayed
    // in the process-wide queue, and the next account to init on that same
    // instance id could receive it. The epoch stamp is the belt (poll rejects
    // stale records even if a teardown path forgot to call this); this is the
    // braces, and it also releases the memory immediately.
    void purge_instance(int64_t instance_id) {
        std::lock_guard<std::mutex> lock(m_);
        purge_locked(instance_id, text_queue::kSessionEpochNone);
        text_polled_epoch_.erase(instance_id);
        std::queue<std::pair<int64_t, std::vector<unsigned char>>> kept;
        while (!custom_q_.empty()) {
            auto entry = std::move(custom_q_.front());
            custom_q_.pop();
            if (entry.first == instance_id) continue;
            kept.push(std::move(entry));
        }
        custom_q_.swap(kept);
    }
    int poll_custom(int64_t instance_id, unsigned char* buf, int len) {
        std::lock_guard<std::mutex> lock(m_);
        const size_t qsize = custom_q_.size();
        for (size_t i = 0; i < qsize; ++i) {
            auto& front = custom_q_.front();
            if (front.first == 0 || front.first == instance_id) {
                auto data = std::move(front.second);
                custom_q_.pop();
                const int n = static_cast<int>(
                    std::min(data.size(), static_cast<size_t>(len)));
                if (n > 0) memcpy(buf, data.data(), n);
                return n;
            }
            auto entry = std::move(front);
            custom_q_.pop();
            custom_q_.push(std::move(entry));
        }
        return 0;
    }
private:
    // One queued text event. `live` is false once it has been polled or
    // evicted (a tombstone: line freed, slot kept so sequence numbers stay
    // stable and arrival order is preserved).
    struct TextEvent {
        int64_t instance_id;
        std::string line;
        text_queue::EventClass cls;
        bool live;
        // Session that produced it (see CurrentSessionEpochForInstance).
        // text_queue::kSessionEpochUnknown when it could not be determined.
        int64_t session_epoch;
    };

    bool over_caps_locked(size_t incoming_bytes, size_t max_events, size_t max_bytes) const {
        return text_live_events_ + 1 > max_events ||
               text_live_bytes_ + incoming_bytes > max_bytes;
    }

    size_t live_count_for_locked(int64_t instance_id) const {
        const auto it = text_live_per_instance_.find(instance_id);
        return it == text_live_per_instance_.end() ? 0 : it->second;
    }

    // Evict the oldest live event of `cls`. False when there is none.
    bool evict_oldest_locked(text_queue::EventClass cls) {
        auto& index = text_evictable_[cls];
        while (!index.empty()) {
            const uint64_t seq = index.front();
            index.pop_front();
            if (seq < text_q_front_seq_) continue;  // already gone
            const size_t pos = static_cast<size_t>(seq - text_q_front_seq_);
            if (pos >= text_q_.size() || !text_q_[pos].live) continue;  // polled
            text_queue::RecordDrop(cls, text_q_[pos].instance_id, text_q_[pos].line,
                                   "over soft cap");
            remove_locked(pos);
            return true;
        }
        return false;
    }

    // Tombstone the live event at `pos`, then trim / compact. Invalidates
    // references into text_q_.
    void remove_locked(size_t pos) {
        TextEvent& event = text_q_[pos];
        text_live_bytes_ -= event.line.size();
        --text_live_events_;
        auto count = text_live_per_instance_.find(event.instance_id);
        if (count != text_live_per_instance_.end() && --count->second == 0) {
            text_live_per_instance_.erase(count);
        }
        std::string().swap(event.line);
        event.live = false;
        ++text_tombstones_;
        while (!text_q_.empty() && !text_q_.front().live) {
            text_q_.pop_front();
            ++text_q_front_seq_;
            --text_tombstones_;
        }
        for (auto& index : text_evictable_) {
            while (!index.empty() && index.front() < text_q_front_seq_) index.pop_front();
        }
        // Tombstones pinned behind an old live event (e.g. one for an
        // instance nobody polls any more) would otherwise accumulate.
        if (text_tombstones_ >= text_queue::kCompactMinTombstones &&
            text_tombstones_ > text_live_events_) {
            compact_locked();
        }
    }

    void compact_locked() {
        purge_locked(text_queue::kSessionEpochUnknown, 0);
    }

    // One rebuild pass: keeps live records, drops tombstones, and drops the
    // live records of `instance_id` that do not belong to `keep_epoch`
    // (kSessionEpochNone keeps none of them). instance_id ==
    // kSessionEpochUnknown (-1, never a real id) means "purge nothing", which
    // is exactly compaction. Returns how many live records were dropped.
    size_t purge_locked(int64_t instance_id, int64_t keep_epoch) {
        std::deque<TextEvent> live;
        for (auto& index : text_evictable_) index.clear();
        size_t dropped = 0;
        for (auto& event : text_q_) {
            if (!event.live) continue;
            const bool mine = instance_id != text_queue::kSessionEpochUnknown &&
                              event.instance_id == instance_id;
            // A record with no provenance (kSessionEpochUnknown) is never
            // rejected by epoch; an explicit purge still drops it.
            const bool stale =
                keep_epoch == text_queue::kSessionEpochNone ||
                (event.session_epoch > 0 && event.session_epoch != keep_epoch);
            if (mine && stale) {
                text_live_bytes_ -= event.line.size();
                --text_live_events_;
                auto count = text_live_per_instance_.find(event.instance_id);
                if (count != text_live_per_instance_.end() &&
                    --count->second == 0) {
                    text_live_per_instance_.erase(count);
                }
                ++dropped;
                continue;
            }
            const uint64_t seq = text_q_front_seq_ + live.size();
            if (event.cls != text_queue::kState) text_evictable_[event.cls].push_back(seq);
            live.push_back(std::move(event));
        }
        text_q_.swap(live);
        text_tombstones_ = 0;
        return dropped;
    }

    std::mutex m_;
    // Bounded text-event queue (see text_queue above). Sequence number of
    // text_q_[i] is text_q_front_seq_ + i.
    std::deque<TextEvent> text_q_;
    uint64_t text_q_front_seq_ = 0;
    // Sequence numbers of queued kLossy / kChat events, oldest first. May hold
    // stale entries (already polled); those are skipped when evicting.
    std::deque<uint64_t> text_evictable_[2];
    size_t text_live_events_ = 0;
    size_t text_live_bytes_ = 0;
    size_t text_tombstones_ = 0;
    std::unordered_map<int64_t, size_t> text_live_per_instance_;
    // Session epoch each instance was last polled with. A change means a new
    // session took over that instance id, which is when the records the
    // previous one left behind are purged (see poll_text).
    std::unordered_map<int64_t, int64_t> text_polled_epoch_;
    std::queue<std::pair<int64_t, std::vector<unsigned char>>> custom_q_;
};

// GlobalState - moved outside namespace so it can be accessed from FFI functions
// R-08: inited state is per-instance (g_inited_instance_ids), not stored here
struct FileCloser {
    void operator()(FILE* file) const noexcept {
        if (file != nullptr) fclose(file);
    }
};

struct SendContext {
    std::unique_ptr<FILE, FileCloser> file{nullptr};
    std::vector<uint8_t> memory;
    uint64_t size = 0;
    int64_t transfer_id = 0;
    std::mutex read_mutex;

    size_t Read(uint64_t position, uint8_t* output, size_t length) {
        if (output == nullptr || position > size || length > size - position) {
            return 0;
        }
        std::lock_guard<std::mutex> lock(read_mutex);
        if (file != nullptr) {
            return tim2tox::file_io::ReadAt64(
                file.get(), position, output, length);
        }
        if (memory.size() != size || position > memory.size() ||
            length > memory.size() - static_cast<size_t>(position)) {
            return 0;
        }
        if (length > 0) {
            std::memcpy(output, memory.data() + static_cast<size_t>(position),
                        length);
        }
        return length;
    }
};

struct GlobalState {
    SDKListenerImpl sdk_listener;
    SimpleMsgListenerImpl simple_listener;
    std::string file_recv_dir = "/tmp/tim2tox_recv"; // Default directory, can be changed via tim2tox_ffi_set_file_recv_dir
    // file sending contexts: instance_id -> (friend/file key -> owned source)
    std::mutex send_mtx;
    std::map<int64_t,
             std::unordered_map<uint64_t, std::shared_ptr<SendContext>>>
        send_files;
    struct RecvCtx { FILE* fp; uint64_t size; uint64_t received; std::string path; std::string sender_hex; uint32_t kind; bool io_failed; };
    // file receiving contexts: instance_id -> (key (friend_no<<32 | file_no) -> RecvCtx)
    std::map<int64_t, std::unordered_map<uint64_t, RecvCtx>> recv_files; // instance_id -> file map
} G;

static void StoreSendContext(int64_t instance_id, uint64_t key,
                             std::shared_ptr<SendContext> context) {
    std::lock_guard<std::mutex> lock(G.send_mtx);
    G.send_files[instance_id].insert_or_assign(key, std::move(context));
}

static std::shared_ptr<SendContext> FindSendContext(int64_t instance_id,
                                                    uint64_t key) {
    std::lock_guard<std::mutex> lock(G.send_mtx);
    const auto instance_it = G.send_files.find(instance_id);
    if (instance_it == G.send_files.end()) return nullptr;
    const auto context_it = instance_it->second.find(key);
    return context_it == instance_it->second.end() ? nullptr
                                                    : context_it->second;
}

static void EnqueueSendProgress(Tox* tox, int64_t instance_id,
                                uint32_t friend_number,
                                const SendContext& context, uint64_t sent) {
    if (context.transfer_id != 0) {
        G.simple_listener.enqueue_text_line_for_instance(
            instance_id, "file_send_progress:" + std::to_string(instance_id) +
                             ":" + std::to_string(context.transfer_id) +
                             ":" + std::to_string(sent) +
                             ":" + std::to_string(context.size));
        return;
    }
    if (!context.file) return;  // Avatars have no outgoing chat row.

    // Keep the event shape for clients of the legacy ABI.
    uint8_t pubkey[TOX_PUBLIC_KEY_SIZE];
    if (!tox_friend_get_public_key(tox, friend_number, pubkey, nullptr)) return;
    const std::string uid = ToxUtil::tox_bytes_to_hex(pubkey, sizeof(pubkey));
    G.simple_listener.enqueue_text_line("progress_send:" + uid + ":" +
                                       std::to_string(sent) + ":" +
                                       std::to_string(context.size));
}

static void EnqueueTrackedSendFailure(int64_t instance_id,
                                      const std::shared_ptr<SendContext>& context) {
    if (!context || context->transfer_id == 0) return;
    G.simple_listener.enqueue_text_line_for_instance(
        instance_id, "file_send_failed:" + std::to_string(instance_id) +
                         ":" + std::to_string(context->transfer_id));
}

// Closes an unfinished receive, deletes its data file and its
// ".<name>.t2t-receiving" marker, and forgets the context (checklist M5: a failed or
// cancelled receive must not leave a partial file filling the disk). Returns
// false when there was no such receive. Must be called WITHOUT G.send_mtx.
static bool DiscardReceive(int64_t instance_id, uint64_t key,
                           std::string* sender_hex_out = nullptr,
                           uint32_t* kind_out = nullptr) {
    std::string path;
    {
        std::lock_guard<std::mutex> lock(G.send_mtx);
        auto instance_it = G.recv_files.find(instance_id);
        if (instance_it == G.recv_files.end()) return false;
        auto it = instance_it->second.find(key);
        if (it == instance_it->second.end()) return false;
        if (it->second.fp) {
            fclose(it->second.fp);
            path = it->second.path;
        }
        if (sender_hex_out) *sender_hex_out = it->second.sender_hex;
        if (kind_out) *kind_out = it->second.kind;
        instance_it->second.erase(it);
        if (instance_it->second.empty()) G.recv_files.erase(instance_it);
    }
    // An unopened offer has no file and can reuse a previous receive's name.
    if (!path.empty()) {
        tim2tox::file_io::RemoveUtf8(path);
        tim2tox::file_io::RemoveUtf8(tim2tox::file_io::ReceiveMarkerPath(path));
    }
    return true;
}

// Reports a receive that failed locally to Dart. Routed by instance id
// (event_line_parser kRoutedPrefixes). Format:
//   file_recv_failed:<instance_id>:<sender_hex>:<file_number>:<reason>
// reason: "no_space" (ENOSPC / EDQUOT), "io", or "disconnected".
static void EnqueueReceiveFailed(int64_t instance_id, const std::string& sender_hex,
                                 uint32_t file_number, const char* reason) {
    std::string line = "file_recv_failed:" + std::to_string(instance_id) + ":" +
                       sender_hex + ":" + std::to_string(file_number) + ":" + reason;
    G.simple_listener.enqueue_text_line(line);
}

// A receive that cannot continue locally (write failure): drop it (close,
// delete data + marker), ask the peer to stop sending (best effort — toxcore
// may fail to send the control packet; nothing more is written either way
// because the context is gone), and tell Dart why.
static void FailReceive(Tox* tox, int64_t instance_id, uint64_t key,
                        uint32_t friend_number, uint32_t file_number,
                        const char* reason) {
    std::string sender_hex;
    if (!DiscardReceive(instance_id, key, &sender_hex)) return;
    TOX_ERR_FILE_CONTROL cancel_err = TOX_ERR_FILE_CONTROL_OK;
    if (tox == nullptr ||
        !tox_file_control(tox, friend_number, file_number,
                          TOX_FILE_CONTROL_CANCEL, &cancel_err)) {
        V2TIM_LOG(kWarning,
                  "[ffi] file_receive: type=file status=cancel_failed count={}",
                  static_cast<int>(cancel_err));
    }
    EnqueueReceiveFailed(instance_id, sender_hex, file_number, reason);
}

// Startup cleanup of receives that were never finalized (checklist M5): a
// ".<data>.t2t-receiving" marker still on disk means the app died (or the transfer
// failed) before the data file was completed AND handed over to Dart, whose
// history row was pending and is dropped at startup — so the data file is
// unreachable. Only this directory is scanned (non-recursive), only files
// whose sidecar marker exists are touched, and live receives are skipped.
static void SweepUnfinishedReceives(const std::string& dir) {
    std::set<std::string> active;
    {
        std::lock_guard<std::mutex> lock(G.send_mtx);
        for (const auto& instance : G.recv_files) {
            for (const auto& entry : instance.second) active.insert(entry.second.path);
        }
    }
    std::error_code ec;
    const std::filesystem::path root(dir);
    int swept = 0;
    for (auto it = std::filesystem::directory_iterator(root, ec);
         !ec && it != std::filesystem::directory_iterator(); it.increment(ec)) {
        std::error_code type_ec;
        if (!it->is_regular_file(type_ec) || type_ec) continue;
        const auto u8name = it->path().filename().u8string();
        const std::string name(u8name.begin(), u8name.end());
        const std::string data_name = tim2tox::file_io::DataNameForMarker(name);
        if (data_name.empty()) continue;
        const std::string data_path = dir + "/" + data_name;
        if (active.count(data_path) != 0) continue;
        tim2tox::file_io::RemoveUtf8(data_path);
        tim2tox::file_io::RemoveUtf8(dir + "/" + name);
        ++swept;
    }
    if (swept > 0) {
        V2TIM_LOG(kInfo, "[ffi] set_file_recv_dir: type=file status=swept_unfinished count={}", swept);
    }
}

static void EraseSendContext(int64_t instance_id, uint64_t key) {
    std::lock_guard<std::mutex> lock(G.send_mtx);
    const auto instance_it = G.send_files.find(instance_id);
    if (instance_it == G.send_files.end()) return;
    instance_it->second.erase(key);
    if (instance_it->second.empty()) G.send_files.erase(instance_it);
}

static void EraseSendContextsForInstance(int64_t instance_id) {
    std::lock_guard<std::mutex> lock(G.send_mtx);
    G.send_files.erase(instance_id);
}

static void FailSendContextsForPeer(int64_t instance_id, uint32_t friend_number) {
    std::vector<std::shared_ptr<SendContext>> interrupted;
    {
        std::lock_guard<std::mutex> lock(G.send_mtx);
        const auto instance = G.send_files.find(instance_id);
        if (instance == G.send_files.end()) return;
        auto& transfers = instance->second;
        for (auto it = transfers.begin(); it != transfers.end();) {
            if ((it->first >> 32) == friend_number) {
                interrupted.push_back(std::move(it->second));
                it = transfers.erase(it);
            } else {
                ++it;
            }
        }
        if (transfers.empty()) G.send_files.erase(instance);
    }
    for (const auto& context : interrupted) {
        EnqueueTrackedSendFailure(instance_id, context);
    }
}

static void FailReceiveContextsForPeer(int64_t instance_id,
                                       uint32_t friend_number) {
    std::vector<uint64_t> interrupted;
    {
        std::lock_guard<std::mutex> lock(G.send_mtx);
        const auto instance = G.recv_files.find(instance_id);
        if (instance == G.recv_files.end()) return;
        for (const auto& transfer : instance->second) {
            if ((transfer.first >> 32) == friend_number) {
                interrupted.push_back(transfer.first);
            }
        }
    }
    for (const uint64_t key : interrupted) {
        std::string sender_hex;
        uint32_t kind = 0;
        if (DiscardReceive(instance_id, key, &sender_hex, &kind) &&
            kind != TOX_FILE_KIND_AVATAR) {
            EnqueueReceiveFailed(instance_id, sender_hex,
                                 static_cast<uint32_t>(key), "disconnected");
        }
    }
}

static void EraseRecvContextsForInstance(int64_t instance_id) {
    std::lock_guard<std::mutex> lock(G.send_mtx);
    const auto instance_it = G.recv_files.find(instance_id);
    if (instance_it == G.recv_files.end()) return;

    V2TIM_LOG(kInfo,
              "[ffi] file_receive: type=context status=teardown count={}",
              instance_it->second.size());
    for (auto it = instance_it->second.begin();
         it != instance_it->second.end(); ++it) {
        if (it->second.fp != nullptr) {
            fclose(it->second.fp);
            it->second.fp = nullptr;
        }
        if (it->second.received < it->second.size) {
            tim2tox::file_io::RemoveUtf8(it->second.path);
        }
    }
    G.recv_files.erase(instance_id);
}

// R-08: Per-instance inited state (replaces global G.inited for instance-aware checks)
static std::mutex g_inited_mutex;
static std::unordered_set<int64_t> g_inited_instance_ids;

static void MarkInstanceInited(int64_t id) {
    std::lock_guard<std::mutex> lk(g_inited_mutex);
    g_inited_instance_ids.insert(id);
}
static void MarkInstanceUninited(int64_t id) {
    std::lock_guard<std::mutex> lk(g_inited_mutex);
    g_inited_instance_ids.erase(id);
}
static bool IsInstanceInited(int64_t id) {
    std::lock_guard<std::mutex> lk(g_inited_mutex);
    return g_inited_instance_ids.count(id) != 0;
}

// Helper function implementation - defined after G is complete
void enqueue_conn_event(const char* event) {
    G.simple_listener.enqueue_text_line(event);
}

void PublishMessageAnnotation(int64_t instance_id, int64_t session_epoch, const std::string& group,
                              const std::string& sender, const std::string& id,
                              std::string_view data) {
    if (instance_id == kInstanceIdDestroyed || session_epoch <= 0) return;
    std::string line = "annotation:" + group + "|" + sender + "|" + id + ":";
    line.append(data);
    G.simple_listener.enqueue_text_line_for_instance(instance_id, line, session_epoch);
}

ToxManager::FileControlCallback ToxManager::getFileControlCallback() const {
    std::lock_guard<std::mutex> lock(mutex_);
    return file_control_cb_;
}

// Register file/typing callbacks on a given instance's ToxManager.
// Must be called for each instance (default in tim2tox_ffi_init, test instances in create_test_instance_ex)
// so that file receive and progress callbacks run with the correct manager_impl for instance routing.
// Rendezvous event lines are instance-stamped at the source: installed on the
// manager BEFORE InitSDK so the restore sweep's lines are not lost (the
// manager buffers a bounded number of lines produced before this runs).
static void InstallRendezvousEventSink(V2TIMManagerImpl* manager_impl) {
    if (!manager_impl) return;
    manager_impl->SetRendezvousEventSink([manager_impl](const std::string& line) {
        const int64_t instance_id = GetInstanceIdFromManager(manager_impl);
        if (instance_id == kInstanceIdDestroyed) return;
        G.simple_listener.enqueue_text_line_for_instance(instance_id, line);
    });
}

static void RegisterToxManagerFileCallbacks(V2TIMManagerImpl* manager_impl) {
    if (!manager_impl) return;
    ToxManager* tox_manager = manager_impl->GetToxManager();
    if (!tox_manager) return;
    tox_manager->setFilePeerDisconnectedCallback([manager_impl](uint32_t friend_number) {
        // toxcore clears the peer's file slots without file-control callbacks.
        const int64_t instance_id = GetInstanceIdFromManager(manager_impl);
        if (instance_id != kInstanceIdDestroyed) {
            FailSendContextsForPeer(instance_id, friend_number);
            FailReceiveContextsForPeer(instance_id, friend_number);
        }
    });
    tox_manager->setFriendTypingCallback([manager_impl](uint32_t friend_number, bool typing) {
        ToxManager* tm = manager_impl->GetToxManager();
        if (!tm) return;
        Tox* tox = tm->getTox();
        if (!tox) return;
        uint8_t pubkey[TOX_PUBLIC_KEY_SIZE];
        TOX_ERR_FRIEND_GET_PUBLIC_KEY err;
        if (tox_friend_get_public_key(tox, friend_number, pubkey, &err) && err == TOX_ERR_FRIEND_GET_PUBLIC_KEY_OK) {
            std::string uid = ToxUtil::tox_bytes_to_hex(pubkey, TOX_PUBLIC_KEY_SIZE);
            std::string line = std::string("typing:") + uid + ":" + (typing ? "1" : "0");
            G.simple_listener.enqueue_text_line(line);
        }
    });
    const auto previous_file_control_callback =
        tox_manager->getFileControlCallback();
    tox_manager->setFileControlCallback(
        [manager_impl, previous_file_control_callback](
            uint32_t friend_number, uint32_t file_number,
            TOX_FILE_CONTROL control) {
            const int64_t instance_id = GetInstanceIdFromManager(manager_impl);
            if (instance_id == kInstanceIdDestroyed) return;
            ToxManager* tm = manager_impl->GetToxManager();
            Tox* tox = tm ? tm->getTox() : nullptr;
            const uint64_t key = (static_cast<uint64_t>(friend_number) << 32) |
                                 file_number;
            const char* event_name = nullptr;
            switch (control) {
                case TOX_FILE_CONTROL_RESUME:
                    event_name = "file_resumed";
                    break;
                case TOX_FILE_CONTROL_PAUSE:
                    event_name = "file_paused";
                    break;
                case TOX_FILE_CONTROL_CANCEL:
                    event_name = "file_canceled";
                    break;
                default:
                    return;
            }
            uint8_t pubkey[TOX_PUBLIC_KEY_SIZE];
            TOX_ERR_FRIEND_GET_PUBLIC_KEY err;
            std::string sender_hex = "unknown";
            if (tox && tox_friend_get_public_key(tox, friend_number, pubkey, &err) &&
                err == TOX_ERR_FRIEND_GET_PUBLIC_KEY_OK) {
                sender_hex = ToxUtil::tox_bytes_to_hex(pubkey, TOX_PUBLIC_KEY_SIZE);
            }
            std::string line = std::string(event_name) + ":" + sender_hex + ":" +
                               std::to_string(file_number);
            G.simple_listener.enqueue_text_line_for_instance(instance_id, line);
            if (control == TOX_FILE_CONTROL_CANCEL) {
                EnqueueTrackedSendFailure(instance_id,
                                          FindSendContext(instance_id, key));
                EraseSendContext(instance_id, key);
                // A peer-cancelled RECEIVE: close it and delete the partial
                // data + marker right away (checklist M5).
                DiscardReceive(instance_id, key);
            }
            if (previous_file_control_callback) {
                previous_file_control_callback(friend_number, file_number,
                                               control);
            }
        });
    tox_manager->setFileChunkRequestCallback([manager_impl](uint32_t friend_number, uint32_t file_number, uint64_t position, size_t length) {
        ToxManager* tm = manager_impl->GetToxManager();
        if (!tm) return;
        Tox* tox = tm->getTox();
        if (!tox) return;
        int64_t instance_id = GetInstanceIdFromManager(manager_impl);
        if (instance_id == kInstanceIdDestroyed) return;
        uint64_t key = (static_cast<uint64_t>(friend_number) << 32) | file_number;
        const std::shared_ptr<SendContext> context =
            FindSendContext(instance_id, key);
        if (!context) return;
        if (length == 0) {
            EnqueueSendProgress(tox, instance_id, friend_number, *context,
                                context->size);
            EraseSendContext(instance_id, key);
            return;
        }
        std::vector<uint8_t> buf(length);
        const size_t nread = context->Read(position, buf.data(), length);
        if (nread != length) {
            tox_file_control(tox, friend_number, file_number,
                             TOX_FILE_CONTROL_CANCEL, nullptr);
            EnqueueTrackedSendFailure(instance_id, context);
            EraseSendContext(instance_id, key);
            V2TIM_LOG(kError,
                      "[ffi] file_chunk: type=send status=read_failed count={}",
                      length);
            return;
        }
        if (!tox_file_send_chunk(tox, friend_number, file_number, position,
                                 buf.data(), nread, nullptr)) {
            return;
        }
        const uint64_t sent = position + nread;
        // The final queued chunk still requires the peer's acknowledgment.
        if (sent < context->size) {
            EnqueueSendProgress(tox, instance_id, friend_number, *context, sent);
        }
    });
    tox_manager->setFileRecvCallback([manager_impl](uint32_t friend_number, uint32_t file_number, uint32_t kind, uint64_t file_size, const uint8_t* filename, size_t filename_length) {
        int64_t recv_instance_id = GetInstanceIdFromManager(manager_impl);
        if (recv_instance_id == kInstanceIdDestroyed) return;
        V2TIM_LOG(kInfo,
                  "[ffi] file_receive: type={} status=requested count={}",
                  kind, (unsigned long long)file_size);
        ToxManager* tm = manager_impl->GetToxManager();
        if (!tm) {
            V2TIM_LOG(kError,
                      "[ffi] file_receive: type=file status=manager_unavailable count=0");
            return;
        }
        Tox* tox = tm->getTox();
        if (!tox) {
            V2TIM_LOG(kError,
                      "[ffi] file_receive: type=file status=tox_unavailable count=0");
            return;
        }
        uint8_t pubkey[TOX_PUBLIC_KEY_SIZE];
        TOX_ERR_FRIEND_GET_PUBLIC_KEY err;
        std::string sender_hex;
        if (tox_friend_get_public_key(tox, friend_number, pubkey, &err) && err == TOX_ERR_FRIEND_GET_PUBLIC_KEY_OK) {
            sender_hex = ToxUtil::tox_bytes_to_hex(pubkey, TOX_PUBLIC_KEY_SIZE);
        } else {
            sender_hex = "unknown";
        }
        std::string avatar_file_id_hex;
        if (kind == TOX_FILE_KIND_AVATAR) {
            std::array<uint8_t, TOX_FILE_ID_LENGTH> file_id{};
            TOX_ERR_FILE_GET file_id_error;
            if (!tox_file_get_file_id(tox, friend_number, file_number,
                                      file_id.data(), &file_id_error) ||
                file_id_error != TOX_ERR_FILE_GET_OK) {
                tox_file_control(tox, friend_number, file_number,
                                 TOX_FILE_CONTROL_CANCEL, nullptr);
                V2TIM_LOG(kError,
                          "[ffi] avatar_receive: type=avatar status=file_id_failed count={}",
                          (unsigned long long)file_size);
                return;
            }
            avatar_file_id_hex = LowerHex(file_id.data(), file_id.size());
        }
        std::string dir = G.file_recv_dir;
        int mkdir_result = tim2tox_mkdir(dir.c_str(), 0755);
        if (mkdir_result != 0 && errno != EEXIST) {
            V2TIM_LOG(kError,
                      "[ffi] file_receive: type=file status=directory_failed count=0");
        }
        std::string name;
        if (filename != nullptr && filename_length > 0) {
            name.assign(reinterpret_cast<const char*>(filename),
                        filename_length);
        }
        bool has_invalid_chars = false;
        for (size_t i = 0; i < name.length(); i++) {
            unsigned char c = static_cast<unsigned char>(name[i]);
            if (c < 32 && c != 9 && c != 10 && c != 13) { has_invalid_chars = true; break; }
            if (c == '/' || c == '\\') name[i] = '_';
        }
        if (has_invalid_chars || name.empty()) {
            if (kind == 1) {
                char default_name[64];
                snprintf(default_name, sizeof(default_name), "avatar_%u_%u", friend_number, file_number);
                name = default_name;
            } else {
                char default_name[64];
                snprintf(default_name, sizeof(default_name), "file_%u_%u", friend_number, file_number);
                name = default_name;
            }
        }
        char fname_buf[64];
        snprintf(fname_buf, sizeof(fname_buf), "_%u_%u", friend_number, file_number);
        const std::string storage_prefix = sender_hex + fname_buf + "_";
        const std::string safe_storage_name =
            tim2tox::file_io::ComposeStorageBasename(storage_prefix, name);
        std::string full = dir + "/" + safe_storage_name;
        int64_t instance_id = GetInstanceIdFromManager(manager_impl);
        if (instance_id == kInstanceIdDestroyed) return;
        uint64_t key = (static_cast<uint64_t>(friend_number) << 32) | file_number;
        const bool is_avatar_deletion =
            kind == TOX_FILE_KIND_AVATAR && file_size == 0;
        if (!is_avatar_deletion) {
            std::lock_guard<std::mutex> lk(G.send_mtx);
            G.recv_files[instance_id][key] = {nullptr, file_size, 0, full, sender_hex, kind, false};
        }
        // PROTOCOL LIMITATION (tracked for the framing redesign): this event is a ':'-delimited
        // string parsed by Dart via split(':'). A filename/path containing ':' will mis-parse on
        // the Dart side. A correct fix needs delimiter escaping or a length-prefixed/JSON reframe,
        // which is a breaking ABI change and out of scope here. Do not "fix" by changing delimiters.
        // Build the event with std::string (no fixed buffer) so a long filename/path is never
        // silently truncated by the encoder. Field order/delimiters unchanged:
        //   file_request:<instance_id>:<sender_hex>:<file_number>:<file_size>:<kind>:<name>
        if (kind == TOX_FILE_KIND_AVATAR) {
            std::string line = "avatar_request:" + std::to_string(instance_id) +
                               ":" + sender_hex + ":" +
                               std::to_string(file_number) + ":" +
                               std::to_string(file_size) + ":" +
                               avatar_file_id_hex;
            G.simple_listener.enqueue_text_line(line);
        } else {
            std::string line = "file_request:" + std::to_string(instance_id) +
                               ":" + sender_hex + ":" +
                               std::to_string(file_number) + ":" +
                               std::to_string(file_size) + ":" +
                               std::to_string(kind) + ":" + name;
            G.simple_listener.enqueue_text_line(line);
        }
        // File messages are handled solely by FfiChatService via file_request polling.
        // Do NOT call NotifyAdvancedListenersReceivedMessage here - it causes duplicate
        // messages in chat UI (C++ msgID differs from FfiChatService msgID, so dedup fails).
    });
    tox_manager->setFileRecvChunkCallback([manager_impl](uint32_t friend_number, uint32_t file_number, uint64_t position, const uint8_t* data, size_t length) {
        ToxManager* tm = manager_impl->GetToxManager();
        if (!tm) {
            V2TIM_LOG(kError,
                      "[ffi] file_receive: type=file status=manager_unavailable count=0");
            return;
        }
        Tox* tox = tm->getTox();
        if (!tox) {
            V2TIM_LOG(kError,
                      "[ffi] file_receive: type=file status=tox_unavailable count=0");
            return;
        }
        int64_t instance_id = GetInstanceIdFromManager(manager_impl);
        if (instance_id == kInstanceIdDestroyed) return;
        uint64_t key = (static_cast<uint64_t>(friend_number) << 32) | file_number;
        const auto mark_io_failed = [instance_id, key]() {
            std::lock_guard<std::mutex> lk(G.send_mtx);
            auto instance_it = G.recv_files.find(instance_id);
            if (instance_it == G.recv_files.end()) return;
            auto it = instance_it->second.find(key);
            if (it != instance_it->second.end()) it->second.io_failed = true;
        };
        FILE* fp = nullptr;
        std::string full, sender_hex;
        uint32_t file_kind = 0;
        uint64_t expected_size = 0;
        {
            std::lock_guard<std::mutex> lk(G.send_mtx);
            auto instance_it = G.recv_files.find(instance_id);
            if (instance_it == G.recv_files.end()) {
                V2TIM_LOG(kError,
                          "[ffi] file_receive: type=file status=context_missing count=0");
                return;
            }
            auto it = instance_it->second.find(key);
            if (it == instance_it->second.end()) {
                V2TIM_LOG(kError,
                          "[ffi] file_receive: type=file status=context_missing count=0");
                return;
            }
            fp = it->second.fp;
            full = it->second.path;
            sender_hex = it->second.sender_hex;
            file_kind = it->second.kind;
            expected_size = it->second.size;
        }
        if (length == 0) {
            uint64_t final_size = 0;
            bool io_failed = false;
            bool close_ok = true;
            int close_errno = 0;
            {
                std::lock_guard<std::mutex> lk(G.send_mtx);
                auto instance_it = G.recv_files.find(instance_id);
                if (instance_it != G.recv_files.end()) {
                    auto it = instance_it->second.find(key);
                    if (it != instance_it->second.end()) {
                        final_size = it->second.size;
                        io_failed = it->second.io_failed;
                    }
                }
                if (fp) {
                    // A deferred write error (ENOSPC) can surface only here.
                    errno = 0;
                    if (fflush(fp) != 0) { close_ok = false; close_errno = errno; }
                    errno = 0;
                    if (fclose(fp) != 0 && close_ok) { close_ok = false; close_errno = errno; }
                }
                if (instance_it != G.recv_files.end()) instance_it->second.erase(key);
            }
            if (io_failed || !close_ok ||
                !tim2tox::file_io::HasExactFileSize(full, final_size)) {
                tim2tox::file_io::RemoveUtf8(full);
                tim2tox::file_io::RemoveUtf8(tim2tox::file_io::ReceiveMarkerPath(full));
                const char* reason = close_ok ? "io" : tim2tox::file_io::ClassifyWriteErrno(close_errno);
                V2TIM_LOG(kError,
                          "[ffi] file_receive: type={} status=incomplete reason={} count={}",
                          file_kind, reason, (unsigned long long)final_size);
                EnqueueReceiveFailed(instance_id, sender_hex, file_number, reason);
                return;
            }
            /* Send final progress_recv (100%) so Dart progress listener gets transferComplete */
            if (final_size > 0) {
                // PROTOCOL LIMITATION (tracked for the framing redesign): ':'-delimited; a path
                // containing ':' mis-parses on the Dart split(':') side (Dart mitigates by re-joining
                // the trailing path with ':', but a ':' inside an earlier field would still break).
                // Escaping/reframing is a breaking ABI change and out of scope. Build with std::string
                // so the path is never silently truncated by the encoder. Field order/delimiters
                // unchanged: progress_recv:<instance_id>:<uid>:<received>:<total>:<path>
                char hdr[160];
                snprintf(hdr, sizeof(hdr), "progress_recv:%lld:%s:%llu:%llu:", (long long)instance_id,
                         sender_hex.c_str(), (unsigned long long)final_size, (unsigned long long)final_size);
                std::string line;
                line.reserve(strlen(hdr) + full.size());
                line.append(hdr).append(full);
                G.simple_listener.enqueue_text_line(line);
            }
            if (final_size > 0) {
                // PROTOCOL LIMITATION (tracked for the framing redesign): ':'-delimited; a path
                // containing ':' will mis-parse on the Dart split(':') side. Escaping/reframing is
                // a breaking ABI change and out of scope. Build with std::string so the path is
                // never silently truncated by the encoder. Field order/delimiters unchanged:
                //   file_done:<instance_id>:<sender_hex>:<kind>:<path>
                char hdr[128];
                snprintf(hdr, sizeof(hdr), "file_done:%lld:%s:%u:", (long long)instance_id,
                         sender_hex.c_str(), file_kind);
                std::string line;
                line.reserve(strlen(hdr) + full.size());
                line.append(hdr).append(full);
                V2TIM_LOG(kInfo,
                          "[ffi] file_receive: type={} status=completed count={}",
                          file_kind, (unsigned long long)final_size);
                G.simple_listener.enqueue_text_line(line);
            } else {
                V2TIM_LOG(kError,
                          "[ffi] file_receive: type={} status=empty count=0",
                          file_kind);
            }
            return;
        }
        uint64_t requested_end = 0;
        if (!tim2tox::file_io::CheckedWriteRange(
                position, length, expected_size, &requested_end)) {
            mark_io_failed();
            V2TIM_LOG(kError,
                      "[ffi] file_receive: type={} status=range_rejected count={}",
                      file_kind, length);
            return;
        }
        if (!fp) {
            V2TIM_LOG(kError,
                      "[ffi] file_receive: type={} status=not_open count={}",
                      file_kind, length);
            return;
        }
        errno = 0;
        size_t written = tim2tox::file_io::WriteAt64(
            fp, position, data, length);
        int write_errno = errno;
        bool write_ok = written == length;
        if (write_ok) {
            // stdio buffers: ENOSPC usually surfaces at the flush, and an
            // ignored flush error used to let a transfer "succeed" with a
            // zero-filled hole. Either failure ends the receive now.
            errno = 0;
            if (fflush(fp) != 0) {
                write_ok = false;
                write_errno = errno;
            }
        }
        if (!write_ok) {
            const char* reason = tim2tox::file_io::ClassifyWriteErrno(write_errno);
            V2TIM_LOG(kError,
                      "[ffi] file_receive: type={} status=write_failed reason={} count={}",
                      file_kind, reason, written);
            // Cancel + delete partial data + tell Dart, instead of silently
            // swallowing every remaining chunk of the file (checklist M5).
            FailReceive(tox, instance_id, key, friend_number, file_number, reason);
            return;
        }
        uint64_t received_end = 0;
        if (!tim2tox::file_io::CheckedEndPosition(position, written,
                                                  &received_end)) {
            mark_io_failed();
            V2TIM_LOG(kError,
                      "[ffi] file_receive: type={} status=position_overflow count={}",
                      file_kind, written);
            return;
        }
        {
            std::lock_guard<std::mutex> lk(G.send_mtx);
            auto instance_it = G.recv_files.find(instance_id);
            if (instance_it != G.recv_files.end()) {
                auto it = instance_it->second.find(key);
                if (it != instance_it->second.end()) {
                    it->second.received = received_end;
                    // EOF below publishes 100% only after flush, close and
                    // file-size verification. The host moves the file at 100%.
                    if (received_end == it->second.size) return;
                    // PROTOCOL LIMITATION (tracked for the framing redesign): ':'-delimited; a path
                    // containing ':' mis-parses on the Dart split(':') side. Escaping/reframing is a
                    // breaking ABI change and out of scope. Build with std::string so the path is
                    // never silently truncated by the encoder. Field order/delimiters unchanged:
                    //   progress_recv:<instance_id>:<uid>:<received>:<total>:<path>
                    char hdr[160];
                    snprintf(hdr, sizeof(hdr), "progress_recv:%lld:%s:%llu:%llu:", (long long)instance_id,
                             sender_hex.c_str(), (unsigned long long)it->second.received,
                             (unsigned long long)it->second.size);
                    std::string line;
                    line.reserve(strlen(hdr) + it->second.path.size());
                    line.append(hdr).append(it->second.path);
                    G.simple_listener.enqueue_text_line(line);
                }
            }
        }
    });
}

// Test instance management functions - defined outside namespace so they can be called from C/Dart

// Shared body of tim2tox_ffi_create_test_instance_ex and
// tim2tox_ffi_create_bootstrap_instance.
//
// `headless` distinguishes a DHT-only helper (a LAN bootstrap node) from a
// full chat peer. A headless instance is registered, InitSDK'd and iterated
// exactly like a test peer, but it is wired to NO process-wide listener:
//   - not G.sdk_listener   → its self-connection transitions never become
//                            `conn:success` / `conn:failed` text events. Those
//                            lines carry no instance id (event_line_parser.cpp
//                            routes only file/avatar prefixes) and the
//                            receiver override is unset on a connection
//                            callback, so they would land in the BROADCAST
//                            (id 0) queue and flip the user session's
//                            _isConnected in Dart (toxee LAN review 2026-09-15).
//   - not G.simple_listener / file callbacks → nothing to receive anyway.
//   - no ReplayListenersForNewInstance → the Dart-side SDK/NetworkStatus
//                            listeners are not mirrored onto it either (the
//                            second leak path, via the singleton globalCallback).
// Everything a bootstrap node needs (tox_iterate on event_thread_, UDP port,
// DHT id, destroy) is unaffected.
static int64_t CreateManagedInstance(const char* init_path,
                                     const TestInstanceOptions& options,
                                     bool headless,
                                     const char* tag) {
    if (!init_path) {
        V2TIM_LOG(kError, "[ffi] {}: event=entry status=invalid_init_path init_path_length=0", tag);
        return 0;
    }

    V2TIM_LOG(kInfo,
              "[ffi] {}: event=entry status=start init_path_length={} local_discovery_enabled={} ipv6_enabled={} udp_port_range={}..{} headless={}",
              tag, SafeCStringLength(init_path), BoolMetadata(options.local_discovery_enabled != 0),
              BoolMetadata(options.ipv6_enabled != 0), options.udp_start_port, options.udp_end_port,
              BoolMetadata(headless));

    auto instance_owner = std::make_shared<V2TIMManagerImpl>();
    auto* instance = instance_owner.get();
    V2TIM_LOG(kInfo, "[ffi] {}: event=allocate status=success", tag);

    // CRITICAL: Register instance BEFORE InitSDK so that GetInstanceIdFromManager can find it
    // This ensures that InitSDK can correctly identify which instance it's initializing
    int64_t instance_id;
    {
        std::lock_guard<std::mutex> lock(g_test_instances_mutex);
        instance_id = g_next_instance_id++;
        g_test_instances[instance_id] = instance;
        g_live_location_instance_owners.emplace(instance_id, instance_owner);
        g_instance_to_id[instance] = instance_id; // Update reverse map
        V2TIM_LOG(kInfo,
                  "[ffi] {}: event=register status=success total_instances={}",
                  tag, g_test_instances.size());
    }

    {
        std::lock_guard<std::mutex> lock(g_test_instance_options_mutex);
        g_test_instance_options[instance_id] = options;
        V2TIM_LOG(kInfo,
                  "[ffi] {}: event=store_options status=success option_count={}",
                  tag, g_test_instance_options.size());
    }

    V2TIMSDKConfig cfg;
    cfg.initPath = V2TIMString(init_path);

    if (!headless) {
        instance->AddSDKListener(&G.sdk_listener);
        InstallRendezvousEventSink(instance);
    }
    V2TIM_LOG(kInfo, "[ffi] {}: event=init_sdk status=start", tag);
    bool ok = instance->InitSDK(0, cfg);
    if (!ok) {
        V2TIM_LOG(kError, "[ffi] {}: event=init_sdk status=failure", tag);
        // Clean up registration on failure
        {
            std::lock_guard<std::mutex> lock(g_test_instances_mutex);
            g_test_instances.erase(instance_id);
            g_live_location_instance_owners.erase(instance_id);
            g_instance_to_id.erase(instance);
        }
        {
            std::lock_guard<std::mutex> lock(g_test_instance_options_mutex);
            g_test_instance_options.erase(instance_id);
        }
        return 0;
    }
    if (!headless) {
        instance->AddSimpleMsgListener(&G.simple_listener);
        RegisterToxManagerFileCallbacks(instance);
    }

    V2TIM_LOG(kInfo, "[ffi] {}: event=init_sdk status=success", tag);

    MarkInstanceInited(instance_id);

    if (headless) {
        return instance_id;
    }

    // Replay any previously-registered listener callbacks on this new instance.
    // The Tencent SDK's TIMManager.initSDK early-returns when _isInitSDK is true, so
    // the second-and-later test instances never reach setGroupListener / setFriendshipListener
    // again. Without this, the second instance's V2TIMManagerImpl.group_listeners_ is
    // empty, and multi-node tests that wait for onGroupInvited / onMemberInvited time
    // out (the Tox group invite arrives on the second instance, the C++ side fires the
    // callback, but there is no Dart-side listener to receive it).
    // Defined in dart_compat_listeners.cpp; declared here to avoid pulling in
    // dart_compat_internal.h (which depends on full Dart listener class definitions).
    extern void ReplayListenersForNewInstance(int64_t instance_id, V2TIMManagerImpl* manager);
    ReplayListenersForNewInstance(instance_id, instance);

    return instance_id;
}

// Extended version with options support
int64_t tim2tox_ffi_create_test_instance_ex(const char* init_path, int local_discovery_enabled, int ipv6_enabled) {
    TestInstanceOptions options;
    options.local_discovery_enabled = local_discovery_enabled;
    options.ipv6_enabled = ipv6_enabled;
    return CreateManagedInstance(init_path, options, /*headless=*/false, "create_test_instance_ex");
}

// Backward compatibility version (uses default options)
int64_t tim2tox_ffi_create_test_instance(const char* init_path) {
    // Default: local_discovery_enabled=1, ipv6_enabled=1
    return tim2tox_ffi_create_test_instance_ex(init_path, 1, 1);
}

// Headless DHT-only instance for a LAN bootstrap node. See CreateManagedInstance.
// udp_start_port: preferred UDP port; the node binds the first free port in
// [udp_start_port, udp_start_port + 100] (toxcore semantics), 0 = default range.
// Rejecting an exact-port bind outright would make the default (33445) fail
// every time the user's own session already holds it in this process.
int64_t tim2tox_ffi_create_bootstrap_instance(const char* init_path, int udp_start_port) {
    TestInstanceOptions options;
    options.local_discovery_enabled = 1;
    options.ipv6_enabled = 1;
    if (udp_start_port > 0 && udp_start_port <= 65535) {
        options.udp_start_port = udp_start_port;
        options.udp_end_port = static_cast<int>(std::min<long>(static_cast<long>(udp_start_port) + 100, 65535));
    } else if (udp_start_port != 0) {
        V2TIM_LOG(kWarning, "[ffi] create_bootstrap_instance: ignoring out-of-range udp_start_port={} (want 0 or 1..65535)", udp_start_port);
    }
    return CreateManagedInstance(init_path, options, /*headless=*/true, "create_bootstrap_instance");
}

// Per-instance UDP bind range chosen at creation (see TestInstanceOptions).
// Returns true when the instance has an explicit range, false to keep defaults.
extern "C" bool GetTestInstanceUdpPortRange(int64_t instance_id, int* out_start_port, int* out_end_port) {
    std::lock_guard<std::mutex> lock(g_test_instance_options_mutex);
    auto it = g_test_instance_options.find(instance_id);
    if (it == g_test_instance_options.end() || it->second.udp_start_port <= 0) {
        return false;
    }
    if (out_start_port) *out_start_port = it->second.udp_start_port;
    if (out_end_port) *out_end_port = it->second.udp_end_port;
    return true;
}

// Helper function to get test instance options (for V2TIMManagerImpl access)
// Returns true if options found and filled, false otherwise
// Made extern "C" so it can be called from V2TIMManagerImpl.cpp
extern "C" bool GetTestInstanceOptions(int64_t instance_id, int* out_local_discovery, int* out_ipv6) {
    std::lock_guard<std::mutex> lock(g_test_instance_options_mutex);
    auto it = g_test_instance_options.find(instance_id);
    if (it != g_test_instance_options.end()) {
        if (out_local_discovery) *out_local_discovery = it->second.local_discovery_enabled;
        if (out_ipv6) *out_ipv6 = it->second.ipv6_enabled;
        return true;
    }
    return false;
}

int tim2tox_ffi_set_current_instance(int64_t instance_handle) {
    std::lock_guard<std::mutex> lock(g_test_instances_mutex);

    if (instance_handle == 0) {
        g_current_instance_id = 0;
        V2TIM_LOG(kInfo, "[ffi] set_current_instance: event=switch status=default");
        return 1;
    }

    auto it = g_test_instances.find(instance_handle);
    if (it == g_test_instances.end()) {
        V2TIM_LOG(kError,
                  "[ffi] set_current_instance: event=switch status=not_found total_instances={}",
                  g_test_instances.size());
        return 0;
    }

    g_current_instance_id = instance_handle;
    V2TIM_LOG(kInfo,
              "[ffi] set_current_instance: event=switch status=success total_instances={}",
              g_test_instances.size());
    return 1;
}

// Thread-local receiver instance override (file recv path sets so OnRecvNewMessage uses receiver)
static thread_local int64_t g_receiver_instance_override = 0;
int64_t GetReceiverInstanceOverride(void) { return g_receiver_instance_override; }
void SetReceiverInstanceOverride(int64_t id) { g_receiver_instance_override = id; }
void ClearReceiverInstanceOverride(void) { g_receiver_instance_override = 0; }
static thread_local int g_receiver_custom_route_override = -1;
int GetReceiverCustomRouteOverride(void) { return g_receiver_custom_route_override; }
void SetReceiverCustomRouteOverride(uint8_t route) { g_receiver_custom_route_override = route; }
void ClearReceiverCustomRouteOverride(void) { g_receiver_custom_route_override = -1; }
static thread_local int g_receiver_text_kind_override = -1;
int GetReceiverTextKindOverride(void) { return g_receiver_text_kind_override; }
void SetReceiverTextKindOverride(int kind) { g_receiver_text_kind_override = kind; }
void ClearReceiverTextKindOverride(void) { g_receiver_text_kind_override = -1; }
static thread_local int64_t g_receiver_group_msgid_override = -1;
int64_t GetReceiverGroupMessageIdOverride(void) { return g_receiver_group_msgid_override; }
void SetReceiverGroupMessageIdOverride(int64_t id) { g_receiver_group_msgid_override = id; }
void ClearReceiverGroupMessageIdOverride(void) { g_receiver_group_msgid_override = -1; }
static thread_local int64_t g_last_group_send_msgid = -1;
void SetLastGroupSendMessageId(int64_t id) { g_last_group_send_msgid = id; }
static thread_local std::string g_last_group_send_self_key;
void SetLastGroupSendSelfKey(const char* hex) {
    g_last_group_send_self_key = hex ? hex : "";
}

// Get current instance ID (for listener management)
int64_t GetCurrentInstanceId() {
    std::lock_guard<std::mutex> lock(g_test_instances_mutex);
    int64_t instance_id = g_current_instance_id;
    return instance_id;
}

int64_t tim2tox_ffi_get_current_instance_id(void) {
    return GetCurrentInstanceId();
}

int tim2tox_ffi_is_instance_initialized(int64_t instance_id) {
    return IsInstanceInited(instance_id) ? 1 : 0;
}

// Get V2TIMManager for a given instance_id. Used by dart_compat when request includes instance_id
// (e.g. inviteUserToGroup) so the operation runs on the correct instance even if "current" changed.
// Returns nullptr if instance_id not found.
V2TIMManager* GetManagerForInstanceId(int64_t instance_id) {
    if (instance_id == 0) {
        return V2TIMManagerImpl::GetInstance();
    }
    std::lock_guard<std::mutex> lock(g_test_instances_mutex);
    auto it = g_test_instances.find(instance_id);
    if (it != g_test_instances.end()) {
        return static_cast<V2TIMManager*>(it->second);
    }
    return nullptr;
}

int tim2tox_ffi_is_instance_event_loop_running(int64_t instance_id) {
    if (instance_id == 0) {
        auto* manager = V2TIMManagerImpl::GetInstance();
        return manager && manager->IsEventThreadRunning() ? 1 : 0;
    }
    std::lock_guard<std::mutex> lock(g_test_instances_mutex);
    auto it = g_test_instances.find(instance_id);
    return it != g_test_instances.end() && it->second->IsEventThreadRunning() ? 1 : 0;
}

int64_t tim2tox_ffi_get_session_epoch(int64_t instance_id) {
    if (instance_id == 0) {
        auto* manager = V2TIMManagerImpl::GetInstance();
        return manager ? manager->GetSessionEpoch() : 0;
    }
    std::lock_guard<std::mutex> lock(g_test_instances_mutex);
    auto it = g_test_instances.find(instance_id);
    return it != g_test_instances.end() && it->second ? it->second->GetSessionEpoch() : 0;
}

// Same value as tim2tox_ffi_get_session_epoch, but callable from the ENQUEUE
// side, which runs on toxcore's event thread inside listener callbacks and may
// already hold locks of its own. The default instance (the only one a
// production account switch reuses) is resolved lock-free; for an auxiliary
// test instance the registry lock is only TRIED, and a miss stamps
// kSessionEpochUnknown, which poll treats as "provenance unknown" and never
// rejects. Blocking here could deadlock a callback chain, and a stale record
// on an auxiliary instance is not the cross-account hazard this guards
// (auxiliary handles are not reused across accounts).
int64_t CurrentSessionEpochForInstance(int64_t instance_id) {
    if (instance_id == 0) {
        auto* manager = V2TIMManagerImpl::GetInstance();
        return manager ? manager->GetSessionEpoch() : 0;
    }
    std::unique_lock<std::mutex> lock(g_test_instances_mutex, std::try_to_lock);
    if (!lock.owns_lock()) return text_queue::kSessionEpochUnknown;
    auto it = g_test_instances.find(instance_id);
    return it != g_test_instances.end() && it->second
               ? it->second->GetSessionEpoch()
               : text_queue::kSessionEpochUnknown;
}

// Get instance ID from V2TIMManagerImpl pointer
// Returns 0 for default instance, positive for test instances, kInstanceIdDestroyed if not in map (teardown).
int64_t GetInstanceIdFromManager(V2TIMManagerImpl* manager) {
    if (!manager) {
        return 0;
    }
    std::lock_guard<std::mutex> lock(g_test_instances_mutex);
    auto it = g_instance_to_id.find(manager);
    if (it != g_instance_to_id.end()) {
        return it->second;
    }
    
    // Not found - check if this is the default instance
    V2TIMManagerImpl* default_instance = V2TIMManagerImpl::GetInstance();
    if (manager == default_instance) {
        g_instance_to_id[manager] = 0;
        return 0;
    }
    
    // Manager not in map: instance was destroyed or teardown race. Return sentinel
    // so callers do not mis-route to instance 0. No WARNING log to avoid tearDown spam.
    return kInstanceIdDestroyed;
}

// R-08: Whether the "current" instance has been inited (for FFI that don't take instance_id).
static bool IsCurrentInstanceInited() {
    V2TIMManagerImpl* m = GetCurrentInstance();
    if (!m) return false;
    return IsInstanceInited(GetInstanceIdFromManager(m));
}

// Iterate all (instance_id, manager) pairs. Used by dart_compat to register
// group/friendship listeners with every instance when addGroupListener is called
// (avoids race where only "current" instance gets the listener when logins run in parallel).
// IMPORTANT: Do NOT hold g_test_instances_mutex while invoking the callback. The callback
// calls manager->AddGroupListener(), which calls GetInstanceIdFromManager() and would
// try to take g_test_instances_mutex again -> deadlock. Copy under lock, then invoke outside lock.
extern "C" void Tim2ToxFfiForEachInstanceManager(void (*cb)(int64_t id, void* manager, void* user), void* user) {
    if (!cb) return;
    std::vector<std::pair<int64_t, void*>> copy;
    {
        std::lock_guard<std::mutex> lock(g_test_instances_mutex);
        copy.reserve(g_test_instances.size());
        for (const auto& kv : g_test_instances) {
            copy.push_back({kv.first, static_cast<void*>(kv.second)});
        }
    }
    for (const auto& p : copy) {
        cb(p.first, p.second, user);
    }
}

int tim2tox_ffi_destroy_test_instance(int64_t instance_handle) {
    if (instance_handle == 0) {
        V2TIM_LOG(kError, "[ffi] destroy_test_instance: cannot destroy default instance (handle=0)");
        return 0;
    }

    std::shared_ptr<V2TIMManagerImpl> instance_owner;
    V2TIMManagerImpl* instance = nullptr;
    {
        std::lock_guard<std::mutex> lock(g_test_instances_mutex);
        auto it = g_test_instances.find(instance_handle);
        if (it == g_test_instances.end()) {
            V2TIM_LOG(kError, "[ffi] destroy_test_instance: instance {} not found", (long long)instance_handle);
            return 0;
        }
        instance = it->second;
        auto owner = g_live_location_instance_owners.find(instance_handle);
        if (owner == g_live_location_instance_owners.end()) return 0;  // already closing
        instance_owner = std::move(owner->second);
        g_live_location_instance_owners.erase(owner);
        // Don't erase yet - we need it for CleanupInstanceListeners
        
        // If this was the current instance, switch to default
        if (g_current_instance_id == instance_handle) {
            g_current_instance_id = 0;
        }
    }
    
    // Cleanup listeners for this instance BEFORE UnInitSDK so no listener
    // callbacks use this instance during teardown.
    extern void CleanupInstanceListeners(int64_t instance_id);
    CleanupInstanceListeners(instance_handle);
    
    // UnInitSDK MUST run while the instance is still in g_instance_to_id:
    // UnInitSDK() calls GetInstanceIdFromManager(this) for save path. If we
    // erase first, that lookup fails and triggers "Manager not found" WARNING.
    if (instance) {
        instance->UnInitSDK();
    }
    EraseRecvContextsForInstance(instance_handle);
    EraseSendContextsForInstance(instance_handle);
    G.simple_listener.purge_instance(instance_handle);

    // Remove from maps only AFTER UnInitSDK so no code path (including
    // UnInitSDK and any callbacks it joins) sees the manager as "not found".
    MarkInstanceUninited(instance_handle);
    {
        std::lock_guard<std::mutex> lock(g_test_instances_mutex);
        g_test_instances.erase(instance_handle);
        g_instance_to_id.erase(instance);
    }
    
    return 1;
}

// Helper function to get current instance (for use in other FFI functions and dart_compat layer)
// Defined outside namespace so it can be called from FFI functions and dart_compat_utils.cpp
// Made non-static so it can be accessed from dart_compat layer for multi-instance support
V2TIMManagerImpl* GetCurrentInstance() {
    std::lock_guard<std::mutex> lock(g_test_instances_mutex);
    if (g_current_instance_id == 0) {
        V2TIMManagerImpl* default_instance = V2TIMManagerImpl::GetInstance();
        // Register default instance in g_instance_to_id if not already registered
        // This ensures GetInstanceIdFromManager can find it
        if (default_instance && g_instance_to_id.find(default_instance) == g_instance_to_id.end()) {
            g_instance_to_id[default_instance] = 0;
            V2TIM_LOG(kInfo, "[ffi] GetCurrentInstance: event=register_default status=success");
        }
        return default_instance;
    }
    auto it = g_test_instances.find(g_current_instance_id);
    if (it != g_test_instances.end()) {
        return it->second;
    }
    V2TIMManagerImpl* default_instance = V2TIMManagerImpl::GetInstance();
    if (default_instance && g_instance_to_id.find(default_instance) == g_instance_to_id.end()) {
        g_instance_to_id[default_instance] = 0;
        V2TIM_LOG(kInfo, "[ffi] GetCurrentInstance: event=register_default status=fallback_success");
    }
    return default_instance;
}

// R-08: Get manager for instance_id; no fallback to default (return nullptr if not found).
static V2TIMManagerImpl* GetInstanceFromId(int64_t instance_id) {
    if (instance_id == 0) return GetCurrentInstance();
    std::lock_guard<std::mutex> lock(g_test_instances_mutex);
    auto it = g_test_instances.find(instance_id);
    if (it != g_test_instances.end()) return it->second;
    return nullptr;
}

static V2TIMManagerImpl* GetExactInstanceFromId(int64_t instance_id) {
    if (instance_id == 0) return V2TIMManagerImpl::GetInstance();
    std::lock_guard<std::mutex> lock(g_test_instances_mutex);
    auto it = g_test_instances.find(instance_id);
    if (it != g_test_instances.end()) return it->second;
    return nullptr;
}

// Serializes default-instance lifecycle transitions (detach vs init):
// without it a concurrent init could pass the inited check, re-mark the
// instance, and then have detach tear its fresh manager down (codex HIGH).
static std::mutex g_default_lifecycle_mutex;
// Session EPOCH for the default instance: bumped by every successful init
// and by tim2tox_ffi_claim_default_epoch. Quarantine authorization is BOUND
// to the epoch of the session being condemned, so a late quarantine from an
// old session can never condemn a newer healthy one, and a stale flag dies
// with its epoch (codex HIGH: unversioned-flag ABC race).
static std::atomic<uint64_t> g_default_epoch{1};
static std::atomic<uint64_t> g_default_quarantined_epoch{0};

int tim2tox_ffi_debug_sdk_listener_count(void) {
    V2TIMManagerImpl* manager = V2TIMManagerImpl::GetInstance();
    if (!manager) return -1;
    return (int)manager->DebugSDKListenerCountForTest();
}

int tim2tox_ffi_debug_sdk_listener_count_for_instance(int64_t instance_id) {
    V2TIMManagerImpl* manager = static_cast<V2TIMManagerImpl*>(GetManagerForInstanceId(instance_id));
    if (!manager) return -1;
    return (int)manager->DebugSDKListenerCountForTest();
}

uint64_t tim2tox_ffi_default_epoch(void) {
    return g_default_epoch.load();
}

uint64_t tim2tox_ffi_claim_default_epoch(void) {
    // Adopt path: a service that proceeds onto an existing inited instance
    // claims a fresh epoch so any quarantine recorded for the PREVIOUS
    // session becomes stale.
    return g_default_epoch.fetch_add(1) + 1;
}

int tim2tox_ffi_quarantine_default_instance(uint64_t epoch) {
    const uint64_t current = g_default_epoch.load();
    if (epoch != current) {
        V2TIM_LOG(kWarning,
                  "[ffi] quarantine_default_instance: stale epoch — the "
                  "condemned session is already gone; ignoring");
        return 0;
    }
    g_default_quarantined_epoch.store(epoch);
    V2TIM_LOG(kWarning,
              "[ffi] quarantine_default_instance: default instance flagged "
              "(an undrained task outlived dispose)");
    return 1;
}

int tim2tox_ffi_detach_default_instance(void) {
    std::lock_guard<std::mutex> lifecycle(g_default_lifecycle_mutex);
    if (!IsInstanceInited(0)) {
        g_default_quarantined_epoch.store(0);
        return 1;
    }
    if (g_default_quarantined_epoch.load() != g_default_epoch.load()) {
        V2TIM_LOG(kWarning,
                  "[ffi] detach_default_instance: refused — instance 0 is "
                  "inited but not quarantined for THIS session epoch");
        return 0;
    }
    // Close the init gate FIRST so nothing new attaches mid-teardown (init
    // takes the same lifecycle mutex, so gate+teardown are atomic to it).
    MarkInstanceUninited(0);
    V2TIMManagerImpl* manager = V2TIMManagerImpl::GetInstance();
    // REALLY unregister the per-instance listeners from the retained
    // singleton's managers (map-erasure alone leaves dangling pointers that
    // would double-fire after re-init), plus the two init-added globals.
    extern void DetachDefaultInstanceListeners();
    DetachDefaultInstanceListeners();
    if (manager) {
        manager->RemoveSDKListener(&G.sdk_listener);
        manager->RemoveSimpleMsgListener(&G.simple_listener);
        manager->UnInitSDK();
    }
    EraseRecvContextsForInstance(0);
    EraseSendContextsForInstance(0);
    // Same reason as in tim2tox_ffi_uninit: instance 0 is the singleton every
    // account switch reuses, so its unpolled backlog must not outlive it.
    G.simple_listener.purge_instance(0);
    g_default_quarantined_epoch.store(0);
    g_default_epoch.fetch_add(1);
    V2TIM_LOG(kWarning,
              "[ffi] detach_default_instance: quarantined default instance "
              "detached (UnInitSDK on the retained singleton); a fresh init "
              "may now proceed");
    return 1;
}

int tim2tox_ffi_init(void) {
    return tim2tox_ffi_init_with_path(nullptr);
}

int tim2tox_ffi_init_with_path(const char* init_path) {
    std::lock_guard<std::mutex> lifecycle(g_default_lifecycle_mutex);
    if (IsInstanceInited(0)) {
        // Already-inited short-circuit: this never reaches InitSDK, so it must
        // consume the staged passphrase itself. Leaving it staged would let the
        // NEXT account's init (after this session is uninited) pick up THIS
        // account's password and key the wrong profile with it. Staging is
        // single-use by contract -- one init attempt, success or no-op.
        if (V2TIMManagerImpl* impl = GetCurrentInstance()) {
            impl->ClearStagedProfilePassphrase();
        }
        return 1;
    }
    V2TIMSDKConfig cfg;
    if (init_path && init_path[0] != '\0') {
        cfg.initPath = V2TIMString(init_path);
        V2TIM_LOG(kInfo,
                  "[ffi] tim2tox_ffi_init_with_path: event=configure status=has_init_path init_path_length={}",
                  SafeCStringLength(init_path));
    }
    V2TIMManagerImpl* manager_impl = GetCurrentInstance();
    manager_impl->AddSDKListener(&G.sdk_listener);
    InstallRendezvousEventSink(manager_impl);
    bool ok = manager_impl->InitSDK(0, cfg);
    if (!ok) return 0;
    manager_impl->AddSimpleMsgListener(&G.simple_listener);
    // Hook typing and file callbacks on this instance's ToxManager (per-instance so file recv routes correctly)
    RegisterToxManagerFileCallbacks(manager_impl);
    MarkInstanceInited(0);
    g_default_epoch.fetch_add(1);
    return 1;
}

int tim2tox_ffi_login(const char* user_id, const char* user_sig) {
    V2TIM_LOG(kInfo,
              "[ffi] tim2tox_ffi_login: event=entry status=start user_id_length={} has_user_sig={} inited={}",
              SafeCStringLength(user_id), HasCStringValue(user_sig),
              BoolMetadata(IsCurrentInstanceInited()));

    if (!IsCurrentInstanceInited()) {
        V2TIM_LOG(kError, "[ffi] tim2tox_ffi_login: event=entry status=not_inited");
        return 0;
    }

    static struct Cb : public V2TIMCallback {
        void OnSuccess() override {
            V2TIM_LOG(kInfo, "[ffi] tim2tox_ffi_login: event=callback status=success");
        }
        void OnError(int code, const V2TIMString& msg) override {
            const char* message = msg.CString();
            V2TIM_LOG(kError,
                      "[ffi] tim2tox_ffi_login: event=callback status=error code={} message_length={}",
                      code, SafeCStringLength(message));
        }
    } cb;

    V2TIM_LOG(kInfo, "[ffi] tim2tox_ffi_login: event=dispatch status=start");

    GetCurrentInstance()->Login(user_id ? user_id : "", user_sig ? user_sig : "", &cb);

    V2TIM_LOG(kInfo, "[ffi] tim2tox_ffi_login: event=exit status=success");
    return 1;
}

int tim2tox_ffi_login_async(int64_t instance_id, const char* user_id, const char* user_sig, tim2tox_login_callback_t callback, void* user_data) {
    int64_t id = (instance_id == 0) ? GetCurrentInstanceId() : instance_id;
    V2TIM_LOG(kInfo,
              "[ffi] tim2tox_ffi_login_async: event=entry status=start requested_default={} resolved_default={} has_callback={} has_user_data={} user_id_length={} has_user_sig={}",
              BoolMetadata(instance_id == 0), BoolMetadata(id == 0),
              BoolMetadata(callback != nullptr), BoolMetadata(user_data != nullptr),
              SafeCStringLength(user_id), HasCStringValue(user_sig));

    V2TIMManagerImpl* manager = GetInstanceFromId(instance_id);
    if (!manager) {
        V2TIM_LOG(kError,
                  "[ffi] tim2tox_ffi_login_async: event=entry status=no_manager requested_default={} has_callback={}",
                  BoolMetadata(instance_id == 0), BoolMetadata(callback != nullptr));
        if (callback) callback(0, -1, "instance not found", user_data);
        return 0;
    }
    if (!IsInstanceInited(id)) {
        V2TIM_LOG(kError,
                  "[ffi] tim2tox_ffi_login_async: event=entry status=not_inited resolved_default={} has_callback={}",
                  BoolMetadata(id == 0), BoolMetadata(callback != nullptr));
        if (callback) callback(0, -2, "instance not inited", user_data);
        return 0;
    }
    if (!user_id || !user_id[0]) {
        V2TIM_LOG(kError,
                  "[ffi] tim2tox_ffi_login_async: event=entry status=empty_user_id has_callback={} user_id_length={}",
                  BoolMetadata(callback != nullptr), SafeCStringLength(user_id));
        if (callback) callback(0, -3, "user_id empty", user_data);
        return 0;
    }
    struct LoginCb : public V2TIMCallback {
        tim2tox_login_callback_t cb = nullptr;
        void* ud = nullptr;

        explicit LoginCb(tim2tox_login_callback_t callback, void* user_data)
            : cb(callback), ud(user_data) {}

        void OnSuccess() override {
            V2TIM_LOG(kInfo,
                      "[ffi] tim2tox_ffi_login_async: event=callback status=success has_callback={} has_user_data={}",
                      BoolMetadata(cb != nullptr), BoolMetadata(ud != nullptr));
            if (cb) cb(1, 0, "", ud);
            delete this;
        }
        void OnError(int code, const V2TIMString& msg) override {
            const char* message = msg.CString();
            V2TIM_LOG(kError,
                      "[ffi] tim2tox_ffi_login_async: event=callback status=error code={} has_callback={} has_user_data={} message_length={}",
                      code, BoolMetadata(cb != nullptr), BoolMetadata(ud != nullptr),
                      SafeCStringLength(message));
            if (cb) {
                std::string msg_copy(message ? message : "");
                cb(0, code, msg_copy.c_str(), ud);
            }
            delete this;
        }
    };
    auto* login_cb = new LoginCb(callback, user_data);
    manager->Login(user_id ? user_id : "", user_sig ? user_sig : "", login_cb);
    V2TIM_LOG(kInfo,
              "[ffi] tim2tox_ffi_login_async: event=dispatch status=invoked requested_default={} resolved_default={} user_id_length={} has_user_sig={}",
              BoolMetadata(instance_id == 0), BoolMetadata(id == 0),
              SafeCStringLength(user_id), HasCStringValue(user_sig));
    return 1;
}

// Emits a `friendAddResult` callback to Dart via SendCallbackToDart. This
// surfaces the async V2TIMFriendOperationResult (resultCode + resultInfo) so
// the UI can distinguish "dispatched" from "actually succeeded" — without
// this, callers only see the synchronous 1/0 return and any non-zero async
// failure (e.g. result_code=6770 "Friend add requires full Tox address") is
// silently dropped. Routed on the Dart side by NativeLibraryManager's
// customCallbackHandler dispatch (callback name not in
// {globalCallback, apiCallback} → custom handler).
static void EmitFriendAddResultCallback(const std::string& user_id,
                                         int result_code,
                                         const std::string& result_info) {
    std::ostringstream json;
    json << "{";
    json << "\"callback\":\"friendAddResult\",";
    json << "\"user_id\":\"" << EscapeJsonString(user_id) << "\",";
    json << "\"result_code\":" << result_code << ",";
    json << "\"result_info\":\"" << EscapeJsonString(result_info) << "\"";
    json << "}";
    try {
        SendCallbackToDart("friendAddResult", json.str(), nullptr);
    } catch (...) {
        V2TIM_LOG(kError, "[ffi] EmitFriendAddResultCallback: EXCEPTION in SendCallbackToDart");
    }
}

int tim2tox_ffi_add_friend(const char* user_id, const char* wording) {
    V2TIM_LOG(kInfo,
              "[ffi] tim2tox_ffi_add_friend: event=entry status=start user_id_length={} wording_length={} has_wording={} inited={}",
              SafeCStringLength(user_id), SafeCStringLength(wording),
              HasCStringValue(wording), BoolMetadata(IsCurrentInstanceInited()));

    if (!IsCurrentInstanceInited() || !user_id) {
        V2TIM_LOG(kError,
                  "[ffi] tim2tox_ffi_add_friend: event=entry status=invalid_state has_user_id={} user_id_length={} inited={}",
                  BoolMetadata(user_id != nullptr), SafeCStringLength(user_id),
                  BoolMetadata(IsCurrentInstanceInited()));
        // Emit a synthetic failure so the Dart-side Completer doesn't hang on
        // a sync-dispatch failure. user_id may be null here.
        EmitFriendAddResultCallback(user_id ? user_id : "",
                                    /*result_code=*/-1,
                                    "SDK not initialized or user_id null");
        return 0;
    }

    V2TIMFriendAddApplication app;
    app.userID = user_id;
    if (wording) app.addWording = wording;
    // Heap-allocated callback that emits a friendAddResult Dart callback then
    // self-deletes. Was previously a stack object, which only worked because
    // V2TIMFriendshipManagerImpl::AddFriend currently invokes the callback
    // synchronously — switching to `new`+`delete this` makes the lifecycle
    // explicit and matches the LoginCb pattern above.
    struct AddCb : public V2TIMValueCallback<V2TIMFriendOperationResult> {
        std::string requested_user_id;
        explicit AddCb(std::string uid) : requested_user_id(std::move(uid)) {}
        void OnSuccess(const V2TIMFriendOperationResult& r) override {
            // V2TIM routes all AddFriend results through OnSuccess(result) and
            // distinguishes success/failure via resultCode. A non-zero
            // resultCode is a failure even though the callback is named
            // OnSuccess — log accordingly so the log line doesn't mislead
            // readers (e.g. result_code=6770 = ERR_INVALID_PARAMETERS).
            const char* result_info = r.resultInfo.CString();
            if (r.resultCode == 0) {
                V2TIM_LOG(kInfo,
                          "[ffi] tim2tox_ffi_add_friend: event=callback status=success result_code={} result_info_length={}",
                          r.resultCode, SafeCStringLength(result_info));
            } else {
                V2TIM_LOG(kError,
                          "[ffi] tim2tox_ffi_add_friend: event=callback status=failure result_code={} result_info_length={}",
                          r.resultCode, SafeCStringLength(result_info));
            }
            // Prefer the requested user_id (full Tox address as the caller
            // typed it) over r.userID (which the manager normalizes to the
            // 64-char public key) so Dart can match the Completer it
            // registered against the same key the caller used.
            EmitFriendAddResultCallback(requested_user_id, r.resultCode,
                                        result_info ? result_info : "");
            delete this;
        }
        void OnError(int code, const V2TIMString& msg) override {
            const char* message = msg.CString();
            V2TIM_LOG(kError,
                      "[ffi] tim2tox_ffi_add_friend: event=callback status=error code={} message_length={}",
                      code, SafeCStringLength(message));
            EmitFriendAddResultCallback(requested_user_id, code,
                                        message ? message : "");
            delete this;
        }
    };
    auto* addcb = new AddCb(std::string(user_id));
    V2TIMManagerImpl* manager_impl = GetCurrentInstance();
    manager_impl->GetFriendshipManager()->AddFriend(app, addcb);
    return 1;
}

int tim2tox_ffi_send_c2c_text(const char* user_id, const char* text) {
    V2TIM_LOG(kInfo,
              "[ffi] tim2tox_ffi_send_c2c_text: event=entry status=start user_id_length={} text_length={} inited={}",
              SafeCStringLength(user_id), SafeCStringLength(text),
              BoolMetadata(IsCurrentInstanceInited()));

    if (!IsCurrentInstanceInited() || !user_id || !text) {
        V2TIM_LOG(kError,
                  "[ffi] tim2tox_ffi_send_c2c_text: event=entry status=invalid_state has_user_id={} has_text={} text_length={} inited={}",
                  BoolMetadata(user_id != nullptr), BoolMetadata(text != nullptr),
                  SafeCStringLength(text), BoolMetadata(IsCurrentInstanceInited()));
        return 0;
    }

    struct SendCb : public V2TIMSendCallback {
        void OnSuccess(const V2TIMMessage& m) override {
            const char* message_id = m.msgID.CString();
            V2TIM_LOG(kInfo,
                      "[ffi] tim2tox_ffi_send_c2c_text: event=callback status=success message_id_length={}",
                      SafeCStringLength(message_id));
        }
        void OnError(int code, const V2TIMString& msg) override {
            const char* message = msg.CString();
            V2TIM_LOG(kError,
                      "[ffi] tim2tox_ffi_send_c2c_text: event=callback status=error code={} message_length={}",
                      code, SafeCStringLength(message));
        }
        void OnProgress(uint32_t p) override {
            (void)p;
        }
    } sendcb;

    V2TIM_LOG(kInfo, "[ffi] tim2tox_ffi_send_c2c_text: Calling SendC2CTextMessage()");

    V2TIMManagerImpl* manager_impl = GetCurrentInstance();
    if (!manager_impl) {
        V2TIM_LOG(kError, "[ffi] tim2tox_ffi_send_c2c_text: ERROR - manager is null, returning 0");
        return 0;
    }
    V2TIMString msg_id = manager_impl->SendC2CTextMessage(text, user_id, &sendcb);
    if (msg_id.Empty()) {
        V2TIM_LOG(kError, "[ffi] tim2tox_ffi_send_c2c_text: event=exit status=empty_message_id");
        return 0;
    }

    V2TIM_LOG(kInfo,
              "[ffi] tim2tox_ffi_send_c2c_text: event=exit status=success message_id_length={}",
              SafeCStringLength(msg_id.CString()));
    return 1;
}

int tim2tox_ffi_send_c2c_action(const char* user_id, const char* text) {
    if (!IsCurrentInstanceInited() || !user_id || !text) return 0;
    struct SendCb : public V2TIMSendCallback {
        void OnSuccess(const V2TIMMessage&) override {}
        void OnError(int, const V2TIMString&) override {}
        void OnProgress(uint32_t) override {}
    } sendcb;
    V2TIMManagerImpl* manager_impl = GetCurrentInstance();
    if (!manager_impl) return 0;
    const V2TIMString msg_id =
        manager_impl->SendC2CActionMessage(text, user_id, &sendcb);
    return msg_id.Empty() ? 0 : 1;
}

// Copy a native message id into a caller buffer (always NUL-terminated;
// truncates silently — ids are ~40 chars, callers pass 128).
static void CopyMsgIdOut(const V2TIMString& msg_id, char* out, int out_len) {
    if (!out || out_len <= 0) return;
    const char* src = msg_id.CString();
    if (!src) { out[0] = '\0'; return; }
    size_t n = strlen(src);
    if (n > static_cast<size_t>(out_len - 1)) n = static_cast<size_t>(out_len - 1);
    memcpy(out, src, n);
    out[n] = '\0';
}

int tim2tox_ffi_send_annotated_text(const char* target, const char* text, const char* annotation,
                                  int group, int action, char* msg_id_out, int msg_id_out_len) {
    if (msg_id_out && msg_id_out_len > 0) msg_id_out[0] = '\0';
    if (!IsCurrentInstanceInited() || !target || !text || !annotation) return 0;
    auto* manager = GetCurrentInstance();
    if (!manager) return 0;
    bool annotation_queued = false;
    const V2TIMBuffer data(reinterpret_cast<const uint8_t*>(annotation), strlen(annotation));
    const auto id = manager->SendAnnotatedText(text, target, data, group != 0, action != 0,
                                              annotation_queued);
    if (id.Empty()) return 0;
    CopyMsgIdOut(id, msg_id_out, msg_id_out_len);
    return annotation_queued ? 2 : 1;
}

// _ex variants: same send as the non-_ex exports but surface the NATIVE
// msg_id (previously discarded), so Dart can alias its row to the id the
// toxcore delivery-ACK path reports. NEW exports — the existing symbols and
// the Dart* compat ABI are untouched.
int tim2tox_ffi_send_c2c_text_ex(
    const char* user_id, const char* text, char* msg_id_out, int msg_id_out_len) {
    if (msg_id_out && msg_id_out_len > 0) msg_id_out[0] = '\0';
    if (!IsCurrentInstanceInited() || !user_id || !text) return 0;
    struct SendCb : public V2TIMSendCallback {
        void OnSuccess(const V2TIMMessage&) override {}
        void OnError(int, const V2TIMString&) override {}
        void OnProgress(uint32_t) override {}
    } sendcb;
    V2TIMManagerImpl* manager_impl = GetCurrentInstance();
    if (!manager_impl) return 0;
    const V2TIMString msg_id =
        manager_impl->SendC2CTextMessage(text, user_id, &sendcb);
    if (msg_id.Empty()) return 0;
    CopyMsgIdOut(msg_id, msg_id_out, msg_id_out_len);
    return 1;
}

int tim2tox_ffi_send_c2c_action_ex(
    const char* user_id, const char* text, char* msg_id_out, int msg_id_out_len) {
    if (msg_id_out && msg_id_out_len > 0) msg_id_out[0] = '\0';
    if (!IsCurrentInstanceInited() || !user_id || !text) return 0;
    struct SendCb : public V2TIMSendCallback {
        void OnSuccess(const V2TIMMessage&) override {}
        void OnError(int, const V2TIMString&) override {}
        void OnProgress(uint32_t) override {}
    } sendcb;
    V2TIMManagerImpl* manager_impl = GetCurrentInstance();
    if (!manager_impl) return 0;
    const V2TIMString msg_id =
        manager_impl->SendC2CActionMessage(text, user_id, &sendcb);
    if (msg_id.Empty()) return 0;
    CopyMsgIdOut(msg_id, msg_id_out, msg_id_out_len);
    return 1;
}

int tim2tox_ffi_send_c2c_custom(const char* user_id, const unsigned char* data, int data_len) {
    if (!IsCurrentInstanceInited() || !user_id || !data || data_len <= 0) return 0;
    struct SendCb : public V2TIMSendCallback {
        void OnSuccess(const V2TIMMessage& m) override {
        }
        void OnError(int code, const V2TIMString& msg) override {
            // Error logged via V2TIM_LOG
        }
        void OnProgress(uint32_t p) override {
            (void)p;
        }
    } sendcb;
    V2TIMBuffer buffer(data, data_len);
    V2TIMManagerImpl* manager_impl = GetCurrentInstance();
    if (!manager_impl) return 0;
    const V2TIMString msg_id =
        manager_impl->SendC2CCustomMessage(buffer, user_id, &sendcb);
    return msg_id.Empty() ? 0 : 1;
}

int tim2tox_ffi_send_c2c_control(
    const char* user_id,
    const unsigned char* data,
    int data_len,
    int control_type) {
    if (!IsCurrentInstanceInited() || !user_id || !data || data_len <= 0 ||
        (control_type != 1 && control_type != 2)) {
        return 0;
    }
    struct SendCb : public V2TIMSendCallback {
        void OnSuccess(const V2TIMMessage&) override {}
        void OnError(int, const V2TIMString&) override {}
        void OnProgress(uint32_t) override {}
    } sendcb;
    V2TIMManagerImpl* manager_impl = GetCurrentInstance();
    if (!manager_impl) return 0;
    V2TIMBuffer buffer(data, data_len);
    const V2TIMString msg_id = manager_impl->SendC2CControlMessage(
        buffer,
        user_id,
        static_cast<uint8_t>(control_type),
        &sendcb);
    return msg_id.Empty() ? 0 : 1;
}

int tim2tox_ffi_poll_text(int64_t instance_id, char* buffer, int buffer_len) {
    int64_t id = (instance_id == 0) ? GetCurrentInstanceId() : instance_id;
    if (!IsInstanceInited(id) || !buffer || buffer_len <= 0) return 0;
    // Resolved outside the queue lock; identifies THIS session, so records
    // queued by a previous account on the same instance id are not delivered.
    const int64_t session_epoch = tim2tox_ffi_get_session_epoch(id);
    return G.simple_listener.poll_text(id, session_epoch, buffer, buffer_len);
}

int64_t tim2tox_ffi_get_text_queue_drop_count(int32_t event_class) {
    using namespace text_queue;
    if (event_class >= 0 && event_class < kClassCount) {
        return g_drops[event_class].load(std::memory_order_relaxed);
    }
    if (event_class != -1) return 0;
    int64_t total = 0;
    for (const auto& drops : g_drops) total += drops.load(std::memory_order_relaxed);
    return total;
}

int tim2tox_ffi_poll_custom(unsigned char* buffer, int buffer_len) {
    if (!IsCurrentInstanceInited() || !buffer || buffer_len <= 0) return 0;
    return G.simple_listener.poll_custom(
        GetCurrentInstanceId(), buffer, buffer_len);
}

int tim2tox_ffi_get_login_user(char* buffer, int buffer_len) {
    if (!IsCurrentInstanceInited() || !buffer || buffer_len <= 0) return 0;
    V2TIMManagerImpl* manager_impl = GetCurrentInstance();
    auto uid = manager_impl->GetLoginUser();
    std::string s = uid.CString();
    int n = (int)std::min(s.size(), (size_t)(buffer_len - 1));
    if (n > 0) memcpy(buffer, s.data(), n);
    buffer[n] = 0;
    return n;
}

// Returns the self Tox address (76-hex public key + nospam + checksum) for
// the current instance, written into `buffer` as a NUL-terminated string.
// Returns the number of bytes written (excluding NUL), or 0 if the address
// is not yet populated (e.g. before the first DHT connection establishes).
// Use this — not tim2tox_ffi_get_login_user — when a caller actually needs
// the Tox identity (e.g. auto_tests passing it to AddFriend).
int tim2tox_ffi_get_self_tox_id(char* buffer, int buffer_len) {
    if (!IsCurrentInstanceInited() || !buffer || buffer_len <= 0) return 0;
    V2TIMManagerImpl* manager_impl = GetCurrentInstance();
    auto addr = manager_impl->GetSelfToxAddress();
    std::string s = addr.CString();
    int n = (int)std::min(s.size(), (size_t)(buffer_len - 1));
    if (n > 0) memcpy(buffer, s.data(), n);
    buffer[n] = 0;
    return n;
}

void tim2tox_ffi_uninit(void) {
    // Serialised with tim2tox_ffi_init_with_path: two overlapping uninits
    // could both pass the inited check, and the slower one would then tear
    // down (and zero the session epoch of) a session the next init had
    // already published.
    std::lock_guard<std::mutex> lifecycle(g_default_lifecycle_mutex);
    V2TIMManagerImpl* manager_impl = GetCurrentInstance();
    if (!manager_impl) return;
    int64_t instance_id = GetInstanceIdFromManager(manager_impl);
    if (instance_id == kInstanceIdDestroyed || !IsInstanceInited(instance_id)) return;
    manager_impl->UnInitSDK();
    EraseRecvContextsForInstance(instance_id);
    EraseSendContextsForInstance(instance_id);
    // Whatever this session queued and Dart never polled dies with it; the
    // next account to init on this instance id must not receive it.
    G.simple_listener.purge_instance(instance_id);
    MarkInstanceUninited(instance_id);
}

void tim2tox_ffi_save_tox_profile(void) {
    if (!IsCurrentInstanceInited()) return;
    V2TIMManagerImpl* manager_impl = GetCurrentInstance();
    if (manager_impl) {
        manager_impl->SaveToxProfile();
    }
}

int tim2tox_ffi_set_profile_passphrase(const uint8_t* passphrase, size_t passphrase_len) {
    // Deliberately NOT gated on IsCurrentInstanceInited(): the whole point is
    // to be callable BEFORE tim2tox_ffi_init_with_path(), so the very first
    // load and the very first save already use it. GetCurrentInstance()
    // returns the default V2TIMManagerImpl whether or not InitSDK has run.
    V2TIMManagerImpl* manager_impl = GetCurrentInstance();
    if (!manager_impl) return 0;
    V2TIM_LOG(kInfo,
              "[ffi] tim2tox_ffi_set_profile_passphrase: event=configure status={}",
              (passphrase && passphrase_len > 0) ? "set" : "cleared");
    manager_impl->SetProfilePassphrase(
        (passphrase && passphrase_len > 0) ? passphrase : nullptr,
        (passphrase && passphrase_len > 0) ? passphrase_len : 0);
    return 1;
}

int tim2tox_ffi_get_profile_passphrase_state(void) {
    V2TIMManagerImpl* manager_impl = GetCurrentInstance();
    if (!manager_impl) return -1;
    return manager_impl->HasProfilePassphrase() ? 1 : 0;
}

int tim2tox_ffi_prepare_profile_storage(int64_t instance_id, int64_t session_epoch) {
    auto* manager = GetExactInstanceFromId(instance_id);
    if (!manager) return -1;
    try {
        return manager->PrepareLiveProfileStorage(session_epoch);
    } catch (...) {
        return -1;
    }
}

int tim2tox_ffi_crypt_profile_storage(int64_t instance_id, int64_t session_epoch,
                                     uint8_t kind, int encrypt,
                                     const uint8_t* input, size_t input_size,
                                     uint8_t* output, size_t output_capacity) {
    auto* manager = GetExactInstanceFromId(instance_id);
    if (!manager) return -1;
    try {
        return manager->CryptLiveProfileStorage(session_epoch, kind, encrypt != 0, input,
                                                input_size, output, output_capacity);
    } catch (...) {
        return -1;
    }
}

int tim2tox_ffi_rekey_live_profile_passphrase(const uint8_t* passphrase, size_t passphrase_len,
                                              int64_t session_epoch) {
    // The dangerous one: it must never reach a quarantined predecessor
    // account's manager, nor the NEXT account's if a switch is in flight. The
    // binding is the session epoch the host captured after ITS init
    // (tim2tox_ffi_get_session_epoch(0)); the manager checks it against the
    // live session atomically with taking that session's manager and path.
    V2TIMManagerImpl* manager_impl = GetCurrentInstance();
    if (!manager_impl) return 0;
    const bool has_pass = (passphrase && passphrase_len > 0);
    // Re-key and persist are one step in the manager: 1 only when the re-keyed
    // bytes reached disk; on 0 the previous passphrase is back in force and the
    // file is unchanged, so the host may safely keep the old password.
    return manager_impl->ReKeyLiveProfilePassphrase(has_pass ? passphrase : nullptr,
                                                    has_pass ? passphrase_len : 0, session_epoch)
               ? 1
               : 0;
}

void tim2tox_ffi_set_callback(tim2tox_event_cb cb, void* user_data) {
    g_cb.store(cb);
    g_cb_user.store(user_data);
}

// Peer-chosen text (a request's wording, a nickname) inside a tab/newline
// framed list: a tab, CR or LF in it would add a field or a whole fake line
// (e.g. a forged applicant with any public key). Flattened to spaces, the way
// tim2tox_ffi_get_pending_group_invites treats group names.
static void AppendListField(std::string& out, const char* text) {
    const std::size_t start = out.size();
    out.append(text ? text : "");
    for (std::size_t i = start; i < out.size(); ++i) {
        char& c = out[i];
        if (c == '\t' || c == '\n' || c == '\r') c = ' ';
    }
}

int tim2tox_ffi_get_friend_list(char* buffer, int buffer_len) {
    if (!IsCurrentInstanceInited() || !buffer || buffer_len <= 0) return 0;
    struct LCb : public V2TIMValueCallback<V2TIMFriendInfoVector> {
        std::string out;
        std::mutex m;
        std::condition_variable cv;
        bool done = false;
        void OnSuccess(const V2TIMFriendInfoVector& v) override {
            std::string s;
            for (size_t i = 0; i < v.Size(); ++i) {
                const auto& fi = v[i];
                std::string uid = fi.userID.CString();
                std::string nick = fi.friendRemark.CString(); // may be empty
                // online flag from role storage, see impl mapping
                int online = (fi.userFullInfo.role == V2TIM_USER_STATUS_ONLINE) ? 1 : 0;
                AppendListField(s, uid.c_str());
                s.push_back('\t');
                AppendListField(s, nick.c_str());
                s.push_back('\t');
                s.append(online ? "1" : "0");
                s.push_back('\n');
            }
            {
                std::lock_guard<std::mutex> lk(m);
                out.swap(s);
                done = true;
            }
            cv.notify_one();
        }
        void OnError(int, const V2TIMString&) override {
            std::lock_guard<std::mutex> lk(m);
            done = true;
            cv.notify_one();
        }
    } lcb;
    GetCurrentInstance()->GetFriendshipManager()->GetFriendList(&lcb);
    // wait for callback
    {
        std::unique_lock<std::mutex> lk(lcb.m);
        lcb.cv.wait_for(lk, std::chrono::seconds(3), [&]{ return lcb.done; });
        if (!lcb.done) return 0;
        int n = (int)std::min(lcb.out.size(), (size_t)(buffer_len - 1));
        if (n > 0) memcpy(buffer, lcb.out.data(), n);
        buffer[n] = 0;
        return n;
    }
}

int tim2tox_ffi_set_self_info(const char* nickname, const char* status_message) {
    if (!IsCurrentInstanceInited()) return 0;
    V2TIMUserFullInfo info;
    if (nickname) info.nickName = nickname;
    if (status_message) info.selfSignature = status_message;
    struct Cb : public V2TIMCallback {
        void OnSuccess() override {}
        void OnError(int code, const V2TIMString& msg) override {
            // Error logged via V2TIM_LOG
        }
    } cb;
    GetCurrentInstance()->SetSelfInfo(info, &cb);
    return 1;
}

int tim2tox_ffi_save_friend_nickname(const char* friend_id, const char* nickname) {
    // This function is called from C++ to notify Flutter layer to save friend nickname
    // Route via polling queue to avoid FFI callback from background thread
    // Flutter will poll and handle this event in its isolate
    // DO NOT call FFI callback directly from background thread - it will crash
    if (!IsCurrentInstanceInited() || !friend_id || !nickname) return 0;
    
    // Enqueue event via polling queue: "nickname_changed:<friend_id>:<nickname>"
    std::string line = std::string("nickname_changed:") + friend_id + ":" + nickname;
    G.simple_listener.enqueue_text_line(line);
    return 1;
}

int tim2tox_ffi_save_friend_status_message(const char* friend_id, const char* status_message) {
    // This function is called from C++ to notify Flutter layer to save friend status message
    // Route via polling queue to avoid FFI callback from background thread
    // Flutter will poll and handle this event in its isolate
    // DO NOT call FFI callback directly from background thread - it will crash
    if (!IsCurrentInstanceInited() || !friend_id || !status_message) return 0;
    
    // Enqueue event via polling queue: "status_changed:<friend_id>:<status_message>"
    std::string line = std::string("status_changed:") + friend_id + ":" + status_message;
    G.simple_listener.enqueue_text_line(line);
    return 1;
}

static int get_friend_applications_impl(V2TIMManager* manager, char* buffer, int buffer_len,
                                        int32_t* unread_count = nullptr) {
    if (!manager) return 0;
    struct RCb : public V2TIMValueCallback<V2TIMFriendApplicationResult> {
        std::string out; std::mutex m; std::condition_variable cv; bool done=false;
        int32_t unread = 0;
        void OnSuccess(const V2TIMFriendApplicationResult& r) override {
            std::string s;
            for (size_t i = 0; i < r.applicationList.Size(); ++i) {
                const auto& a = r.applicationList[i];
                AppendListField(s, a.userID.CString());
                s.push_back('\t');
                AppendListField(s, a.addWording.CString());
                s.push_back('\n');
            }
            {
                std::lock_guard<std::mutex> lk(m);
                out.swap(s);
                unread = static_cast<int32_t>(r.unreadCount);
                done = true;
            }
            cv.notify_one();
        }
        void OnError(int, const V2TIMString&) override { std::lock_guard<std::mutex> lk(m); done=true; cv.notify_one(); }
    } rcb;
    manager->GetFriendshipManager()->GetFriendApplicationList(&rcb);
    std::unique_lock<std::mutex> lk(rcb.m);
    rcb.cv.wait_for(lk, std::chrono::seconds(3), [&]{return rcb.done;});
    if (unread_count) *unread_count = rcb.unread;
    return CopyPayloadOrReturnRequiredCapacity(rcb.out, buffer, buffer_len);
}

int tim2tox_ffi_get_friend_applications(char* buffer, int buffer_len) {
    if (!IsCurrentInstanceInited()) return 0;
    return get_friend_applications_impl(GetCurrentInstance(), buffer, buffer_len);
}

int tim2tox_ffi_get_friend_applications_for_instance(int64_t instance_id, char* buffer, int buffer_len) {
    if (!IsInstanceInited(instance_id)) return 0;
    V2TIMManager* manager = GetManagerForInstanceId(instance_id);
    if (!manager) return 0;
    return get_friend_applications_impl(manager, buffer, buffer_len);
}

int tim2tox_ffi_get_friend_applications_with_unread_for_instance(
    int64_t instance_id, char* buffer, int buffer_len, int32_t* unread_count) {
    if (unread_count) *unread_count = 0;
    if (!IsInstanceInited(instance_id)) return 0;
    return get_friend_applications_impl(GetManagerForInstanceId(instance_id), buffer, buffer_len, unread_count);
}

int tim2tox_ffi_accept_friend(const char* user_id) {
    if (!IsCurrentInstanceInited() || !user_id) return 0;
    V2TIMFriendApplication app; app.userID = user_id;
    // AcceptFriendApplication reports its outcome through the callback
    // SYNCHRONOUSLY (V2TIMFriendshipManagerImpl invokes OnSuccess/OnError
    // inline before returning), so the callback's verdict is what this FFI
    // return code must carry. It used to be discarded: a failed
    // tox_friend_add_norequest (invalid public key, own key, malloc) came back
    // as rc=1, the Dart side treated the application as accepted, and the
    // "friend" existed only as a cached nickname — no Tox friend, so no
    // presence, no delivery, and a conversation titled with the raw key.
    struct Cb : public V2TIMValueCallback<V2TIMFriendOperationResult> {
        bool failed = false;
        int error_code = 0;
        void OnSuccess(const V2TIMFriendOperationResult& r) override {
            // A per-operation resultCode != 0 is a failure too (the
            // caller-visible contract is "the friend was added").
            if (r.resultCode != 0) { failed = true; error_code = r.resultCode; }
        }
        void OnError(int code, const V2TIMString& msg) override {
            failed = true;
            error_code = code;
        }
    } cb;
    GetCurrentInstance()->GetFriendshipManager()->AcceptFriendApplication(app, V2TIM_FRIEND_ACCEPT_AGREE_AND_ADD, &cb);
    if (cb.failed) {
        V2TIM_LOG(kError, "[tim2tox_ffi_accept_friend] accept failed for {} (code={})", user_id, cb.error_code);
        return 0;
    }
    return 1;
}

int tim2tox_ffi_delete_friend(const char* user_id) {
    if (!IsCurrentInstanceInited() || !user_id) return 0;
    V2TIMStringVector ids; ids.PushBack(user_id);
    struct Cb : public V2TIMValueCallback<V2TIMFriendOperationResultVector> {
        void OnSuccess(const V2TIMFriendOperationResultVector& v) override {
        }
        void OnError(int code, const V2TIMString& msg) override {
            // Error logged via V2TIM_LOG
        }
    } cb;
    GetCurrentInstance()->GetFriendshipManager()->DeleteFromFriendList(ids, V2TIM_FRIEND_TYPE_BOTH, &cb);
    return 1;
}

int tim2tox_ffi_set_typing(const char* user_id, int typing_on) {
    if (!IsCurrentInstanceInited() || !user_id) return 0;
    V2TIMManagerImpl* manager_impl = GetCurrentInstance();
    if (!manager_impl) return 0;
    // Pinned: this runs on the Dart thread, and UnInitSDK on another thread
    // may otherwise free the instance between the lookup and the set below.
    const auto session = manager_impl->AcquireToxSession();
    Tox* tox = session.tox();
    if (!tox) return 0;
    uint8_t pubkey[TOX_PUBLIC_KEY_SIZE] = {0};
    if (!ToxUtil::tox_hex_to_bytes(user_id, (int)strlen(user_id), pubkey, TOX_PUBLIC_KEY_SIZE)) return 0;
    TOX_ERR_FRIEND_BY_PUBLIC_KEY err;
    uint32_t friend_no = tox_friend_by_public_key(tox, pubkey, &err);
    if (err != TOX_ERR_FRIEND_BY_PUBLIC_KEY_OK) return 0;
    tox_self_set_typing(tox, friend_no, typing_on ? true : false, nullptr);
    return 1;
}

int tim2tox_ffi_create_group(const char* group_name, const char* group_type, char* out_group_id, int out_len) {
    if (!IsCurrentInstanceInited() || !out_group_id || out_len <= 0) {
        return 0;
    }
    struct Cb : public V2TIMValueCallback<V2TIMString> {
        std::string gid; std::mutex m; std::condition_variable cv; bool done=false; int err_code=0; std::string err_msg;
        void OnSuccess(const V2TIMString& id) override {
            gid = id.CString();
            done = true;
            cv.notify_one();
        }
        void OnError(int code, const V2TIMString& msg) override {
            err_code = code;
            err_msg = msg.CString();
            done = true;
            cv.notify_one();
        }
    } cb;
    
    // Get instance and verify it's valid before calling virtual function
    V2TIMManager* manager = GetCurrentInstance();
    if (!manager) {
        V2TIM_LOG(kError, "[ffi] CreateGroup: GetCurrentInstance() returned null");
        return 0;
    }
    
    // Verify object is still valid by checking if it's a V2TIMManagerImpl instance
    // Cast to implementation class to verify vtable is valid
    V2TIMManagerImpl* manager_impl = dynamic_cast<V2TIMManagerImpl*>(manager);
    if (!manager_impl) {
        V2TIM_LOG(kError, "[ffi] CreateGroup: dynamic_cast to V2TIMManagerImpl failed (vtable may be corrupted)");
        return 0;
    }
    
    // Verify object is running (initialized)
    if (!manager_impl->IsRunning()) {
        V2TIM_LOG(kError, "[ffi] CreateGroup: manager is not running (not initialized)");
        return 0;
    }
    
    
    // Use try-catch to handle any potential crashes from invalid vtable
    // Call through implementation class directly to avoid vtable issues
    try {
        // Call CreateGroup through implementation class directly (not through virtual function)
        // This avoids potential vtable corruption issues
        // group_type can be "group" (new API) or "conference" (old API), default to "group"
        V2TIMString groupTypeStr(group_type && strlen(group_type) > 0 ? group_type : "group");
        V2TIMString groupID("");
        V2TIMString groupName(group_name ? group_name : "");
        manager_impl->CreateGroup(groupTypeStr, groupID, groupName, &cb);
    } catch (const std::exception&) {
        V2TIM_LOG(kError, "[ffi] CreateGroup: exception caught when calling CreateGroup");
        return 0;
    } catch (...) {
        V2TIM_LOG(kError, "[ffi] CreateGroup: Unknown exception caught when calling CreateGroup (possible vtable corruption)");
        return 0;
    }
    std::unique_lock<std::mutex> lk(cb.m);
    bool timed_out = !cb.cv.wait_for(lk, std::chrono::seconds(5), [&]{return cb.done;});
    if (timed_out) {
        return 0;
    }
    if (cb.gid.empty()) {
        return 0;
    }
    int n = (int)std::min(cb.gid.size(), (size_t)(out_len - 1));
    if (n > 0) memcpy(out_group_id, cb.gid.data(), n);
    out_group_id[n] = 0;
    return n;
}

int tim2tox_ffi_join_group(const char* group_id, const char* request_msg) {
    if (!IsCurrentInstanceInited() || !group_id) return 0;
    // JoinGroup reports its outcome synchronously (every OnSuccess/OnError site
    // runs before it returns), so the result can be handed straight back. This
    // used to return 1 unconditionally, which made the Dart side persist a
    // failed join as a joined group.
    struct Cb : public V2TIMCallback {
        bool ok = false;
        int error_code = 0;
        void OnSuccess() override { ok = true; }
        void OnError(int code, const V2TIMString& msg) override {
            ok = false;
            error_code = code;
            V2TIM_LOG(kError, "[ffi] JoinGroup failed: code={}, msg={}", code, msg.CString());
        }
    } cb;
    const char* wording = request_msg ? request_msg : "";
    try {
        GetCurrentInstance()->JoinGroup(group_id, wording, &cb);
    } catch (...) {
        V2TIM_LOG(kError, "[ffi] JoinGroup: exception caught");
        return 0;
    }
    if (cb.ok) return 1;
    // 2 = already a member under another group ID (ERR_SVR_GROUP_ALLREADY_MEMBER):
    // nothing changed, and the caller should say so rather than "join failed".
    return cb.error_code == 10013 ? 2 : 0;
}

int tim2tox_ffi_join_group_with_password(const char* group_id, const char* password) {
    if (!IsCurrentInstanceInited() || !group_id) return 0;
    struct Cb : public V2TIMCallback {
        bool ok = false;
        int error_code = 0;
        void OnSuccess() override { ok = true; }
        void OnError(int code, const V2TIMString& msg) override {
            error_code = code;
            V2TIM_LOG(kError, "[ffi] JoinGroupWithPassword failed: code={}, msg={}", code, msg.CString());
        }
    } cb;
    try {
        GetCurrentInstance()->JoinGroupWithPassword(group_id, password ? password : "", &cb);
    } catch (...) {
        return 0;
    }
    if (cb.ok) return 1;
    return cb.error_code == 10013 ? 2 : 0;
}

int tim2tox_ffi_get_pending_group_invites(char* buffer, int buffer_len) {
    // Distinct from "no invites": the Dart side persists this list, and an
    // empty answer from a torn-down instance would erase the stored copy.
    if (!IsCurrentInstanceInited() || !buffer || buffer_len <= 0) {
        return TIM2TOX_FFI_PENDING_INVITES_UNAVAILABLE;
    }
    std::string out;
    for (const auto& invite : GetCurrentInstance()->GetPendingGroupInvites()) {
        std::string name = invite.group_name;
        for (char& c : name) {
            if (c == '\t' || c == '\n' || c == '\r') c = ' ';
        }
        const char* kind = invite.kind == PendingInviteKind::kConferenceAv
            ? "av_conference"
            : (invite.kind == PendingInviteKind::kConferenceText ? "conference" : "group");
        out.append(invite.id).push_back('\t');
        out.append(invite.inviter_userID).push_back('\t');
        out.append(kind).push_back('\t');
        out.append(name).push_back('\t');
        out.append(std::to_string(invite.received_ms)).push_back('\t');
        out.append(ToxUtil::tox_bytes_to_hex(invite.cookie.data(), invite.cookie.size())).push_back('\n');
    }
    if (out.empty()) {
        buffer[0] = 0;
        return 0;
    }
    if (out.size() + 1 > static_cast<size_t>(buffer_len)) {
        buffer[0] = 0;
        return -static_cast<int>(out.size() + 1);
    }
    memcpy(buffer, out.data(), out.size());
    buffer[out.size()] = 0;
    return static_cast<int>(out.size());
}

int tim2tox_ffi_restore_group_invite(const char* invite_id, const char* inviter_pubkey_hex,
                                     const char* kind, const char* group_name,
                                     int64_t received_ms, const char* cookie_hex) {
    if (!IsCurrentInstanceInited() || !invite_id || !inviter_pubkey_hex || !kind || !cookie_hex) return 0;
    V2TIMManagerImpl::PendingGroupInviteInfo invite;
    invite.id = invite_id;
    invite.inviter_userID = inviter_pubkey_hex;
    const std::string kind_str(kind);
    invite.kind = kind_str == "av_conference"
        ? PendingInviteKind::kConferenceAv
        : (kind_str == "conference" ? PendingInviteKind::kConferenceText
                                    : PendingInviteKind::kGroupInvite);
    invite.group_name = group_name ? group_name : "";
    invite.received_ms = received_ms;
    const std::string cookie_str(cookie_hex);
    if (cookie_str.empty() || cookie_str.size() % 2 != 0) return 0;
    invite.cookie.resize(cookie_str.size() / 2);
    if (!ToxUtil::tox_hex_to_bytes(cookie_str.c_str(), cookie_str.size(),
                                   invite.cookie.data(), invite.cookie.size())) {
        return 0;
    }
    return GetCurrentInstance()->RestorePendingGroupInvite(invite) ? 1 : 0;
}

int tim2tox_ffi_reject_group_invite(const char* invite_id) {
    if (!IsCurrentInstanceInited() || !invite_id) return 0;
    return GetCurrentInstance()->RejectPendingGroupInvite(invite_id) ? 1 : 0;
}

// Cross-peer id of the group message most recently sent from THIS thread.
// Returns -1 when the last send had none (conference route, send failure), or
// when nothing has been sent yet. The value is only meaningful immediately
// after a successful tim2tox_ffi_send_group_text/action on the same thread —
// the send is synchronous, so there is no window for another send to overwrite
// it. Fragmented messages report the FIRST fragment's id: that is the fragment
// the receiver renders as the first row, which is the one receipts reference.
extern "C" int64_t tim2tox_ffi_last_group_send_message_id(void) {
    return g_last_group_send_msgid;
}

// Companion to the id above: the author's per-group public key (hex) for the
// group it just sent to, or "" when unavailable. The pointer is owned by a
// thread_local string and stays valid until the next group send on this
// thread — copy it immediately.
extern "C" const char* tim2tox_ffi_last_group_send_self_key(void) {
    return g_last_group_send_self_key.c_str();
}

int tim2tox_ffi_send_group_text(const char* group_id, const char* text) {
    if (!IsCurrentInstanceInited() || !group_id || !text) return 0;
    struct SendCb : public V2TIMSendCallback {
        void OnSuccess(const V2TIMMessage& m) override {}
        void OnError(int code, const V2TIMString& msg) override {
            // Error logged via V2TIM_LOG
        }
        void OnProgress(uint32_t) override {}
    } sendcb;
    V2TIMManagerImpl* manager_impl = GetCurrentInstance();
    if (!manager_impl) return 0;
    V2TIMString msg_id = manager_impl->SendGroupTextMessage(text, group_id, V2TIMMessagePriority::V2TIM_PRIORITY_NORMAL, &sendcb);
    return msg_id.Empty() ? 0 : 1;
}

int tim2tox_ffi_group_wire_ready(const char* group_id) {
    if (!IsCurrentInstanceInited() || !group_id) return -1;
    V2TIMManagerImpl* manager_impl = GetCurrentInstance();
    if (!manager_impl) return -1;
    // Pinned: the old shape null-CHECKED GetToxManager() and then DEREFERENCED
    // a second, independent lookup, so a logout landing between the two was a
    // null deref (and, once past it, a use-after-free on the manager).
    const auto session = manager_impl->AcquireToxSession();
    if (!session) return -1;
    Tox_Group_Number group_number = UINT32_MAX;
    if (!manager_impl->GetGroupNumberFromID(group_id, group_number)) return -1;
    // Conferences have no per-peer delivery confirmation: always "ready". The
    // map key decides the kind, not a (possibly stale) type label.
    if (IsConferenceMapKey(group_number)) return 1;
    Tox_Err_Group_Is_Connected err_conn;
    const bool connected = session.manager()->isGroupConnected(group_number, &err_conn);
    if (err_conn != TOX_ERR_GROUP_IS_CONNECTED_OK) return -1;
    if (!connected) return 0;
    // tox_group_is_connected() is also true for CS_CONNECTING (a rejoin, a
    // restored group), where gc_send_message() reports success and reaches
    // nobody. Ready means synced AND at least one confirmed peer.
    return manager_impl->IsGroupWireReady(group_number) ? 1 : 0;
}

// TEST SEAM (auto_tests only): the toxcore group number an NGC group id maps
// to on the current instance, or -1. Lets a scenario prove a slot was reused.
int tim2tox_ffi_debug_group_number(const char* group_id) {
    if (!IsCurrentInstanceInited() || !group_id) return -1;
    V2TIMManagerImpl* manager_impl = GetCurrentInstance();
    if (!manager_impl) return -1;
    Tox_Group_Number group_number = UINT32_MAX;
    if (!manager_impl->GetGroupNumberFromID(group_id, group_number)) return -1;
    if (group_number == UINT32_MAX || IsConferenceMapKey(group_number)) return -1;
    return static_cast<int>(group_number);
}

// TEST SEAM (auto_tests only): founder sets (or, with "", clears) an NGC
// group's join password on the current instance, so a scenario can make a
// join be refused. Tim2Tox has no product API for this.
//   1 = set, 0 = toxcore refused (not founder, too long, ...),
//  -1 = no session / unknown or non-NGC group.
int tim2tox_ffi_debug_group_set_password(const char* group_id, const char* password) {
    if (!IsCurrentInstanceInited() || !group_id) return -1;
    V2TIMManagerImpl* manager_impl = GetCurrentInstance();
    if (!manager_impl) return -1;
    const auto session = manager_impl->AcquireToxSession();
    if (!session) return -1;
    Tox_Group_Number group_number = UINT32_MAX;
    if (!manager_impl->GetGroupNumberFromID(group_id, group_number)) return -1;
    if (group_number == UINT32_MAX || IsConferenceMapKey(group_number)) return -1;
    const std::string pw = password ? password : "";
    Tox_Err_Group_Set_Password err = TOX_ERR_GROUP_SET_PASSWORD_OK;
    const bool ok = session.manager()->setGroupPassword(
        group_number,
        pw.empty() ? nullptr : reinterpret_cast<const uint8_t*>(pw.data()), pw.size(), &err);
    return ok && err == TOX_ERR_GROUP_SET_PASSWORD_OK ? 1 : 0;
}

int tim2tox_ffi_send_group_action(const char* group_id, const char* text) {
    if (!IsCurrentInstanceInited() || !group_id || !text) return 0;
    struct SendCb : public V2TIMSendCallback {
        void OnSuccess(const V2TIMMessage&) override {}
        void OnError(int, const V2TIMString&) override {}
        void OnProgress(uint32_t) override {}
    } sendcb;
    V2TIMManagerImpl* manager_impl = GetCurrentInstance();
    if (!manager_impl) return 0;
    const V2TIMString msg_id = manager_impl->SendGroupActionMessage(
        text,
        group_id,
        V2TIMMessagePriority::V2TIM_PRIORITY_NORMAL,
        &sendcb);
    return msg_id.Empty() ? 0 : 1;
}

int32_t tim2tox_ffi_dismiss_group(int64_t instance_id, const char* group_id) {
    try {
        if (group_id == nullptr || group_id[0] == '\0' ||
            !IsInstanceInited(instance_id)) {
            return 0;
        }

        V2TIMManagerImpl* manager = dynamic_cast<V2TIMManagerImpl*>(
            GetManagerForInstanceId(instance_id));
        if (manager == nullptr || !manager->IsRunning()) return 0;

        struct DismissGroupCallback final : public V2TIMCallback {
            int terminal_count = 0;
            bool success = false;

            void OnSuccess() override {
                ++terminal_count;
                success = true;
            }

            void OnError(int, const V2TIMString&) override {
                ++terminal_count;
                success = false;
            }
        } callback;

        manager->DismissGroup(V2TIMString(group_id), &callback);
        return callback.terminal_count == 1 && callback.success ? 1 : 0;
    } catch (...) {
        return 0;
    }
}

// R-07: Update known groups in Core (FFI forwards to manager)
int tim2tox_ffi_update_known_groups(int64_t instance_id, const char* groups_str) {
    if (!groups_str) return 0;
    if (instance_id == 0) instance_id = GetCurrentInstanceId();
    V2TIMManagerImpl* manager = GetInstanceFromId(instance_id);
    if (!manager) return 0;
    std::vector<std::string> list;
    std::istringstream iss(groups_str);
    std::string line;
    while (std::getline(iss, line)) {
        if (!line.empty() && line.back() == '\n') line.pop_back();
        if (!line.empty()) list.push_back(line);
    }
    manager->SetKnownGroupIDs(list);
    return (int)list.size();
}

extern "C" {
// R-07: Read known groups from Core (FFI forwards to manager)
int tim2tox_ffi_get_known_groups(int64_t instance_id, char* buffer, int buffer_len) {
    if (!buffer || buffer_len <= 0) return 0;
    if (instance_id == 0) instance_id = GetCurrentInstanceId();
    V2TIMManagerImpl* manager = GetInstanceFromId(instance_id);
    if (!manager) { if (buffer_len > 0) buffer[0] = 0; return 0; }
    std::vector<std::string> groups = manager->GetKnownGroupIDs();
    std::string result;
    for (const auto& group_id : groups) {
        if (!group_id.empty()) { result.append(group_id); result.push_back('\n'); }
    }
    int n = (int)std::min(result.size(), (size_t)(buffer_len - 1));
    if (n > 0) { memcpy(buffer, result.data(), n); buffer[n] = 0; } else { buffer[0] = 0; }
    return n;
}

// Get full tox group chat_id from groupID
// group_id: group ID like "tox_6"
// out_chat_id: output buffer for chat_id (64-char hex string, TOX_GROUP_CHAT_ID_SIZE * 2)
// out_len: size of output buffer (should be at least 65 for null terminator)
// Returns: 1 on success, 0 on error
int tim2tox_ffi_get_group_chat_id(int64_t instance_id, const char* group_id, char* out_chat_id, int out_len) {
    int64_t id = (instance_id == 0) ? GetCurrentInstanceId() : instance_id;
    if (!IsInstanceInited(id) || !group_id || !out_chat_id || out_len < 65) {
        return 0;
    }
    if (instance_id == 0) instance_id = GetCurrentInstanceId();
    V2TIMManagerImpl* manager_impl = GetInstanceFromId(instance_id);
    if (!manager_impl) {
        return 0;
    }
    
    V2TIMString groupIDStr(group_id);
    Tox_Group_Number group_number = UINT32_MAX;
    if (!manager_impl->GetGroupNumberFromID(groupIDStr, group_number)) {
        // R-07: rebuild the mapping from the stored identity, resolved by the
        // stored KIND (a conference identity only via tox_conference_by_id).
        // A read never binds an unrelated unmapped group.
        group_number = manager_impl->RecoverGroupMapping(std::string(group_id),
                                                         /*allow_unmapped_ngc_bind=*/false);
    }

    // Live identity with the API matching the key's kind: the conference id for
    // a conference map key (a tagged key handed to the NGC query only failed),
    // the NGC chat id otherwise.
    uint8_t chat_id[TOX_GROUP_CHAT_ID_SIZE];
    if (group_number != UINT32_MAX &&
        manager_impl->GetLiveGroupIdentity(group_number, chat_id)) {
        // Convert to hex string (64 characters: 32 bytes * 2)
        std::ostringstream oss;
        for (size_t i = 0; i < TOX_GROUP_CHAT_ID_SIZE; ++i) {
            oss << std::hex << std::setw(2) << std::setfill('0') << static_cast<int>(chat_id[i]);
        }
        std::string hex_str = oss.str();

        // Copy to output buffer
        int copy_len = (int)std::min((size_t)(out_len - 1), hex_str.length());
        memcpy(out_chat_id, hex_str.c_str(), copy_len);
        out_chat_id[copy_len] = '\0';
        return 1;
    }

    // Unmapped (R-07: the stored identity is still the answer), or the live
    // query is unavailable even though the group IS mapped (the group's state
    // isn't queryable this tick — e.g. right after create, before the group is
    // fully self-connected). The public NGC chat_id is IMMUTABLE, so the value
    // stored at create time (tim2tox_ffi_set_group_chat_id) is authoritative — a
    // peer joins by it. Fall back to it instead of returning empty. Without this,
    // a mapped-group live-query miss returned 0 with the chat_id known, which was
    // the root of "public group chat-id comes back empty" in the join-by-id path.
    char stored_chat_id[65];
    if (manager_impl->GetGroupChatIdFromStorage(std::string(group_id), stored_chat_id, sizeof(stored_chat_id)) &&
        strlen(stored_chat_id) == 64) {
        int copy_len = (int)std::min((size_t)(out_len - 1), strlen(stored_chat_id));
        memcpy(out_chat_id, stored_chat_id, copy_len);
        out_chat_id[copy_len] = '\0';
        return 1;
    }
    return 0;
}

// R-07: Store group chat_id in Core (FFI forwards to manager); optionally notify Dart for persistence
int tim2tox_ffi_set_group_chat_id(int64_t instance_id, const char* group_id, const char* chat_id) {
    if (!group_id || !chat_id) return 0;
    if (instance_id == 0) instance_id = GetCurrentInstanceId();
    V2TIMManagerImpl* manager = GetInstanceFromId(instance_id);
    if (!manager) return 0;
    // Replayed FROM Dart: recorded as already known there, not echoed back.
    manager->SetGroupChatIdInStorage(std::string(group_id), std::string(chat_id), /*from_dart=*/true);
    return 1;
}

// R-07: Get group chat_id from Core metadata (FFI forwards to manager)
int tim2tox_ffi_get_group_chat_id_from_storage(int64_t instance_id, const char* group_id, char* out_chat_id, int out_len) {
    if (!group_id || !out_chat_id || out_len < 65) return 0;
    if (instance_id == 0) instance_id = GetCurrentInstanceId();
    V2TIMManagerImpl* manager = GetInstanceFromId(instance_id);
    if (!manager) return 0;
    return manager->GetGroupChatIdFromStorage(std::string(group_id), out_chat_id, out_len) ? 1 : 0;
}

// R-07: Store group type in Core (FFI forwards to manager); notify Dart for persistence
int tim2tox_ffi_set_group_type(int64_t instance_id, const char* group_id, const char* group_type) {
    if (!group_id || !group_type) return 0;
    if (instance_id == 0) instance_id = GetCurrentInstanceId();
    V2TIMManagerImpl* manager = GetInstanceFromId(instance_id);
    if (!manager) return 0;
    // Replayed FROM Dart: recorded as already known there, not echoed back.
    manager->SetGroupTypeInStorage(std::string(group_id), std::string(group_type), /*from_dart=*/true);
    return 1;
}

// R-07: Get group type from Core metadata (FFI forwards to manager)
int tim2tox_ffi_get_group_type_from_storage(int64_t instance_id, const char* group_id, char* out_group_type, int out_len) {
    if (!group_id || !out_group_type || out_len < 16) return 0;
    if (instance_id == 0) instance_id = GetCurrentInstanceId();
    V2TIMManagerImpl* manager = GetInstanceFromId(instance_id);
    if (!manager) return 0;
    return manager->GetGroupTypeFromStorage(std::string(group_id), out_group_type, out_len) ? 1 : 0;
}

// Pull side of groupChatIdStored / groupTypeStored (see the header).
int tim2tox_ffi_get_group_identity_snapshot(int64_t instance_id, char* buffer, int buffer_len) {
    if (instance_id == 0) instance_id = GetCurrentInstanceId();
    V2TIMManagerImpl* manager = GetInstanceFromId(instance_id);
    if (!manager) return 0;
    const std::string snapshot = manager->SnapshotGroupIdentitiesForClient();
    if (snapshot.empty()) return 0;
    return CopyPayloadOrReturnRequiredCapacity(snapshot, buffer, buffer_len);
}

// R-07: Auto-accept setting in Core (FFI forwards to manager)
int tim2tox_ffi_set_auto_accept_group_invites(int64_t instance_id, int enabled) {
    if (instance_id == 0) instance_id = GetCurrentInstanceId();
    V2TIMManagerImpl* manager = GetInstanceFromId(instance_id);
    if (!manager) return 0;
    manager->SetAutoAcceptGroupInvites(enabled != 0);
    return 1;
}

// field: 1 = name, 3 = notification (the GroupChangeInfoType values).
// Returns 1 on success, -2 when the group does not allow us to change it
// (NGC topic lock), 0 on any other failure. See V2TIMGroupManagerImpl::
// SetGroupInfo for how each field maps onto the Tox wire.
int tim2tox_ffi_set_group_info_field(int64_t instance_id, const char* group_id,
                                     int field, const char* value) {
    if (!group_id || !value) return 0;
    if (instance_id == 0) instance_id = GetCurrentInstanceId();
    V2TIMManagerImpl* manager = GetInstanceFromId(instance_id);
    if (!manager || !manager->GetToxManager()) return 0;
    return manager->PublishGroupInfoField(group_id, field, value);
}

// 1 = we may set the NGC topic (announcement) now, 0 = toxcore would refuse
// (topic lock / observer), -1 = unknown. See V2TIMManagerImpl::CanSetGroupTopic.
int tim2tox_ffi_can_set_group_topic(int64_t instance_id, const char* group_id) {
    if (!group_id) return -1;
    if (instance_id == 0) instance_id = GetCurrentInstanceId();
    V2TIMManagerImpl* manager = GetInstanceFromId(instance_id);
    if (!manager || !manager->GetToxManager()) return -1;
    return manager->CanSetGroupTopic(group_id);
}

// The group's shared name: NGC name / conference title, or the cached
// name when it is a real one. Writes a NUL-terminated UTF-8 string.
// Returns bytes written (without NUL), 0 when unknown.
int tim2tox_ffi_get_group_name(int64_t instance_id, const char* group_id,
                               char* out, int out_len) {
    if (!group_id || !out || out_len <= 1) return 0;
    if (instance_id == 0) instance_id = GetCurrentInstanceId();
    V2TIMManagerImpl* manager = GetInstanceFromId(instance_id);
    if (!manager || !manager->GetToxManager()) return 0;
    const std::string name = manager->ResolveSharedGroupName(group_id);
    if (name.empty()) return 0;
    const int n = static_cast<int>(std::min(name.size(), static_cast<size_t>(out_len - 1)));
    memcpy(out, name.data(), n);
    out[n] = '\0';
    return n;
}

int tim2tox_ffi_send_group_receipt(int64_t instance_id, const char* group_id,
                                   const char* author_key_hex, const char* msg_id,
                                   const char* receipt_type) {
    if (!group_id || !author_key_hex || !msg_id || !receipt_type) return 0;
    if (instance_id == 0) instance_id = GetCurrentInstanceId();
    V2TIMManagerImpl* manager = GetInstanceFromId(instance_id);
    if (!manager || !manager->GetToxManager()) return 0;
    return manager->SendGroupReceipt(group_id, author_key_hex, msg_id, receipt_type);
}

int tim2tox_ffi_get_group_member_friend(const char* member_key, char* out, int out_len) {
    if (!IsCurrentInstanceInited() || !member_key || !out || out_len <= 1) return 0;
    const std::string friend_key = GetCurrentInstance()->FriendForGroupMemberKey(member_key);
    if (friend_key.empty()) return 0;
    const int n = static_cast<int>(std::min(friend_key.size(), static_cast<size_t>(out_len - 1)));
    memcpy(out, friend_key.data(), n);
    out[n] = '\0';
    return n;
}

int tim2tox_ffi_get_mm6_diag(int64_t instance_id, char* out, int out_len) {
    if (!out || out_len <= 1) return 0;
    if (instance_id == 0) instance_id = GetCurrentInstanceId();
    V2TIMManagerImpl* manager = GetInstanceFromId(instance_id);
    if (!manager) return 0;
    const std::string json = manager->Mm6DiagJson();
    if (json.empty()) return 0;
    const int n = static_cast<int>(std::min(json.size(), static_cast<size_t>(out_len - 1)));
    memcpy(out, json.data(), n);
    out[n] = '\0';
    return n;
}

#ifdef TIM2TOX_ENABLE_TEST_HOOKS
// TEST-ONLY hook, gated behind -DTIM2TOX_ENABLE_TEST_HOOKS=ON (OFF by default;
// only `build_ffi.sh`, which builds the library the auto_tests run against,
// turns it on). It forges the one MM-6 identity-challenge shape the honest API
// cannot produce — a member claiming ANOTHER member's per-group key — so
// scenario_group_receipt_control_row_test can prove the answer comes back as an
// unreadable box to the member it names. In a shipping library it would be
// purely an attack primitive, which is why it is not compiled by default.
int tim2tox_ffi_mm6_send_crafted_challenge(int64_t instance_id, const char* group_id,
                                           const char* friend_key_hex,
                                           const char* claimed_member_key_hex) {
    if (!group_id || !friend_key_hex || !claimed_member_key_hex) return 0;
    if (instance_id == 0) instance_id = GetCurrentInstanceId();
    V2TIMManagerImpl* manager = GetInstanceFromId(instance_id);
    if (!manager || !manager->GetToxManager()) return 0;
    return manager->Mm6SendCraftedChallenge(group_id, friend_key_hex, claimed_member_key_hex);
}

// TEST-ONLY, in the SAME guarded region as the hook above (one region per file:
// that is what the pin test checks, and what keeps the C++ half from surviving
// in libtim2tox.a after the C half is compiled out). Lowers or restores this
// instance's inbound group-receipt budgets so the auto_tests can drive the
// refusal path the caps exist for; <= 0 restores a default. Never in a shipping
// library — shrinking the flood budget of the library that enforces it is a
// denial-of-service knob, not an observability one.
int tim2tox_ffi_mm6_set_group_receipt_budgets(int64_t instance_id, int32_t per_sender_limit,
                                             int32_t global_limit) {
    if (instance_id == 0) instance_id = GetCurrentInstanceId();
    V2TIMManagerImpl* manager = GetInstanceFromId(instance_id);
    if (!manager) return 0;
    manager->Mm6SetGroupReceiptBudgets(per_sender_limit, global_limit);
    return 1;
}
#endif  // TIM2TOX_ENABLE_TEST_HOOKS

int tim2tox_ffi_set_retired_group_id_max(int64_t instance_id, uint64_t max_id) {
    if (instance_id == 0) instance_id = GetCurrentInstanceId();
    V2TIMManagerImpl* manager = GetInstanceFromId(instance_id);
    if (!manager) return 0;
    manager->SetRetiredGroupIdMax(max_id);
    return 1;
}

int tim2tox_ffi_get_auto_accept_group_invites(int64_t instance_id) {
    if (instance_id == 0) instance_id = GetCurrentInstanceId();
    V2TIMManagerImpl* manager = GetInstanceFromId(instance_id);
    if (!manager) return 0;
    return manager->GetAutoAcceptGroupInvites() ? 1 : 0;
}

// Get count of conferences restored from savedata (for Dart to discover and assign group_ids)
int tim2tox_ffi_get_restored_conference_count(int64_t instance_id) {
    if (instance_id == 0) instance_id = GetCurrentInstanceId();
    V2TIMManagerImpl* manager_impl = GetInstanceFromId(instance_id);
    if (!manager_impl) return -1;
    ToxManager* tox_manager = manager_impl->GetToxManager();
    if (!tox_manager) return -1;
    size_t count = tox_manager->getConferenceListSize();
    return static_cast<int>(count);
}

// Get list of conference numbers restored from savedata
int tim2tox_ffi_get_restored_conference_list(int64_t instance_id, uint32_t* out_list, int max_count) {
    if (!out_list || max_count <= 0) return -1;
    if (instance_id == 0) instance_id = GetCurrentInstanceId();
    V2TIMManagerImpl* manager_impl = GetInstanceFromId(instance_id);
    if (!manager_impl) return -1;
    ToxManager* tox_manager = manager_impl->GetToxManager();
    if (!tox_manager) return -1;
    size_t count = tox_manager->getConferenceListSize();
    if (count == 0) return 0;
    size_t to_copy = std::min(static_cast<size_t>(max_count), count);
    tox_manager->getConferenceList(out_list, to_copy);
    return static_cast<int>(to_copy);
}

int tim2tox_ffi_rejoin_known_groups(void) {
    if (!IsCurrentInstanceInited()) {
        V2TIM_LOG(kError, "[ffi] rejoin_known_groups: SDK not initialized");
        return 0;
    }
    
    V2TIMManagerImpl* manager_impl = GetCurrentInstance();
    if (!manager_impl) {
        V2TIM_LOG(kError, "[ffi] rejoin_known_groups: manager_impl is null");
        return 0;
    }
    
    manager_impl->RejoinKnownGroups();
    return 1;
}

// Get number of peers in a specific conference
int tim2tox_ffi_get_conference_peer_count(int64_t instance_id, uint32_t conference_number) {
    if (instance_id == 0) instance_id = GetCurrentInstanceId();
    V2TIMManagerImpl* manager_impl = GetInstanceFromId(instance_id);
    if (!manager_impl) return -1;
    const auto session = manager_impl->AcquireToxSession();
    Tox* tox = session.tox();
    if (!tox) return -1;
    TOX_ERR_CONFERENCE_PEER_QUERY err;
    uint32_t count = tox_conference_peer_count(tox, conference_number, &err);
    if (err != TOX_ERR_CONFERENCE_PEER_QUERY_OK) return -1;
    return static_cast<int>(count);
}

// Get comma-separated hex public keys of all peers in a conference
int tim2tox_ffi_get_conference_peer_pubkeys(int64_t instance_id, uint32_t conference_number, char* out_buf, int buf_size) {
    if (!out_buf || buf_size <= 0) return -1;
    if (instance_id == 0) instance_id = GetCurrentInstanceId();
    V2TIMManagerImpl* manager_impl = GetInstanceFromId(instance_id);
    if (!manager_impl) return -1;
    // Pinned across the whole peer-walk below.
    const auto session = manager_impl->AcquireToxSession();
    Tox* tox = session.tox();
    if (!tox) return -1;
    TOX_ERR_CONFERENCE_PEER_QUERY err;
    uint32_t peer_count = tox_conference_peer_count(tox, conference_number, &err);
    if (err != TOX_ERR_CONFERENCE_PEER_QUERY_OK) return -1;

    std::string result;
    int written = 0;
    for (uint32_t i = 0; i < peer_count; i++) {
        uint8_t pubkey[TOX_PUBLIC_KEY_SIZE];
        TOX_ERR_CONFERENCE_PEER_QUERY err_key;
        if (session.manager()->getConferencePeerPublicKey(conference_number, i, pubkey, &err_key) &&
            err_key == TOX_ERR_CONFERENCE_PEER_QUERY_OK) {
            if (!result.empty()) result += ',';
            result += ToxUtil::tox_bytes_to_hex(pubkey, TOX_PUBLIC_KEY_SIZE);
            written++;
        }
    }
    if (static_cast<int>(result.size()) >= buf_size) return -1; // buffer too small
    strncpy(out_buf, result.c_str(), buf_size);
    out_buf[buf_size - 1] = '\0';
    return written;
}
} // extern "C"

int tim2tox_ffi_send_group_custom(const char* group_id, const unsigned char* data, int data_len) {
    if (!IsCurrentInstanceInited() || !group_id || !data || data_len <= 0) return 0;
    struct SendCb : public V2TIMSendCallback {
        void OnSuccess(const V2TIMMessage&) override {}
        void OnError(int code, const V2TIMString&) override {
            V2TIM_LOG(kWarning, "[ffi] SendGroupCustom failed with code {}", code);
        }
        void OnProgress(uint32_t) override {}
    } sendcb;
    V2TIMBuffer buffer(data, data_len);
    V2TIMManagerImpl* manager_impl = GetCurrentInstance();
    if (!manager_impl) return 0;
    const V2TIMString msg_id = manager_impl->SendGroupCustomMessage(
        buffer,
        group_id,
        V2TIMMessagePriority::V2TIM_PRIORITY_NORMAL,
        &sendcb);
    return msg_id.Empty() ? 0 : 1;
}

// Shared ownership in the auxiliary registry keeps a concurrently destroyed
// test instance valid through the call. The process-wide default never dies.
static std::shared_ptr<V2TIMManagerImpl> PinLiveLocationInstance(int64_t instance_id) {
    if (instance_id == 0) {
        static const std::shared_ptr<V2TIMManagerImpl> process_instance(
            V2TIMManagerImpl::GetInstance(), [](V2TIMManagerImpl*) {});
        return process_instance;
    }
    std::lock_guard<std::mutex> lock(g_test_instances_mutex);
    const auto found = g_live_location_instance_owners.find(instance_id);
    return found == g_live_location_instance_owners.end() ? nullptr : found->second;
}

int tim2tox_ffi_live_location_send(int64_t instance_id, int64_t epoch, int group, const char* target,
                                    const char* recipient, const unsigned char* data, int len) {
    if ((group != 0 && group != 1) || !target || !recipient || !data || len <= 0 ||
        len > static_cast<int>(tim2tox::live_location::kMaxFrameBytes)) return 0;
    const auto manager = PinLiveLocationInstance(instance_id);
    return manager && manager->SendLiveLocation(
        epoch, group == 1, target, recipient,
        {reinterpret_cast<const char*>(data), static_cast<size_t>(len)});
}

int tim2tox_ffi_live_location_poll(int64_t instance_id, int64_t epoch, unsigned char* data, int capacity) {
    constexpr size_t max_event = 1 + 2 * tim2tox::live_location::kKeyLength + tim2tox::live_location::kMaxFrameBytes;
    if (!data || capacity < static_cast<int>(max_event)) return 0;
    const auto manager = PinLiveLocationInstance(instance_id);
    if (!manager) return 0;
    const auto event = manager->PollLiveLocation(epoch);
    if (!event.empty()) std::memcpy(data, event.data(), event.size());
    return static_cast<int>(event.size());
}

int tim2tox_ffi_live_location_chat_id(int64_t instance_id, int64_t epoch, const char* group_id,
                                       unsigned char* data, int capacity) {
    if (!group_id || !data || capacity < 65) return 0;
    const auto manager = PinLiveLocationInstance(instance_id);
    if (!manager) return 0;
    const auto id = manager->LiveLocationGroupId(epoch, group_id);
    if (id.size() != 64) return 0;
    std::memcpy(data, id.c_str(), 65);
    return 1;
}

int tim2tox_ffi_live_location_roster(int64_t instance_id, int64_t epoch, const char* chat_id,
                                      unsigned char* data, int capacity) {
    if (!chat_id || !data || capacity < 0) return -1;
    const auto manager = PinLiveLocationInstance(instance_id);
    if (!manager) return -1;
    const auto roster = manager->LiveLocationGroupRoster(epoch, chat_id);
    if (!roster) return -1;
    const auto size = static_cast<int>(roster->size());
    if (size > capacity) return -size;
    if (size > 0) std::memcpy(data, roster->data(), size);
    return size;
}

// --- Rendezvous groups (see tim2tox_ffi.h) ------------------------------------

int tim2tox_ffi_rendezvous_set_convention(const char* name_prefix, const char* seed_prefix) {
    if (!name_prefix || !seed_prefix || !name_prefix[0] || !seed_prefix[0]) return 0;
    V2TIMManagerImpl* manager_impl = GetCurrentInstance();
    if (!manager_impl) return 0;
    manager_impl->SetRendezvousConvention(name_prefix, seed_prefix);
    return 1;
}

int tim2tox_ffi_rendezvous_join(const unsigned char* seed32, const char* name, const char* nick) {
    if (!IsCurrentInstanceInited() || !seed32 || !name || !nick) return 0;
    V2TIMManagerImpl* manager_impl = GetCurrentInstance();
    if (!manager_impl) return 0;
    return manager_impl->RendezvousJoin(seed32, 32, name, nick);
}

int tim2tox_ffi_rendezvous_leave(const char* chat_id_hex) {
    if (!IsCurrentInstanceInited() || !chat_id_hex) return 0;
    V2TIMManagerImpl* manager_impl = GetCurrentInstance();
    if (!manager_impl) return 0;
    return manager_impl->RendezvousLeave(chat_id_hex);
}

int tim2tox_ffi_rendezvous_leave_all(void) {
    if (!IsCurrentInstanceInited()) return -1;
    V2TIMManagerImpl* manager_impl = GetCurrentInstance();
    if (!manager_impl) return -1;
    return manager_impl->RendezvousLeaveAll();
}

int tim2tox_ffi_rendezvous_send(const char* chat_id_hex, const char* peer_pk_hex, const unsigned char* data, int len) {
    // len == 0 (header-only frame) is valid; data may then be null.
    if (!IsCurrentInstanceInited() || !chat_id_hex || len < 0 || (len > 0 && !data)) return 0;
    V2TIMManagerImpl* manager_impl = GetCurrentInstance();
    if (!manager_impl) return 0;
    return manager_impl->RendezvousSend(chat_id_hex, peer_pk_hex, data, len);
}

int tim2tox_ffi_rendezvous_peer_count(const char* chat_id_hex) {
    if (!IsCurrentInstanceInited() || !chat_id_hex) return -1;
    V2TIMManagerImpl* manager_impl = GetCurrentInstance();
    if (!manager_impl) return -1;
    return manager_impl->RendezvousPeerCount(chat_id_hex);
}

int tim2tox_ffi_rendezvous_drop_count(void) {
    V2TIMManagerImpl* manager_impl = GetCurrentInstance();
    if (!manager_impl) return 0;
    const uint64_t drops = manager_impl->RendezvousDropCount();
    return drops > static_cast<uint64_t>(INT32_MAX) ? INT32_MAX : static_cast<int>(drops);
}

int tim2tox_ffi_dht_announce_capable_count(void) {
    if (!IsCurrentInstanceInited()) return -1;
    V2TIMManagerImpl* manager_impl = GetCurrentInstance();
    if (!manager_impl) return -1;
    const V2TIMManagerImpl::ToxSessionGuard session = manager_impl->AcquireToxSession();
    if (!session) return -1;
    return static_cast<int>(tox_dht_get_num_closelist_announce_capable(session.tox()));
}

namespace {

// Carries the pin, not a raw copy of the handle. ResolveFilePeer used to take
// the guard as a local and return only `Tox*`: the guard died with the return
// statement, leaving callers with an unpinned Tox pointer. Keep ownership
// here until the caller finishes or switches to the iterate lock to dispatch
// an offer and publish its send context as one operation.
struct ResolvedFilePeer {
    int64_t instance_id = 0;
    V2TIMManagerImpl::ToxSessionGuard session;
    uint32_t friend_number = UINT32_MAX;

    // Valid for as long as this object lives; never copied into a local that
    // could outlive it.
    Tox* tox() const { return session.tox(); }
    // The pin keeps the memory valid, it does not keep the session CURRENT.
    // Work finished after a logout must not be published as success.
    bool session_ended() const { return session.Expired(); }
};

bool DecodePeerPublicKey(
    const char* user_id,
    std::array<uint8_t, TOX_PUBLIC_KEY_SIZE>* public_key) {
    if (user_id == nullptr || public_key == nullptr) return false;
    const std::string_view target(user_id);
    if (target.size() != TOX_PUBLIC_KEY_SIZE * 2 &&
        target.size() != TOX_ADDRESS_SIZE * 2) {
        return false;
    }
    for (const char character : target) {
        if (!std::isxdigit(static_cast<unsigned char>(character))) return false;
    }
    return ToxUtil::tox_hex_to_bytes(target.data(), TOX_PUBLIC_KEY_SIZE * 2,
                                     public_key->data(), public_key->size());
}

int ResolveFilePeer(int64_t instance_id, const char* user_id,
                    const char* transfer_type, ResolvedFilePeer* peer) {
    const int64_t resolved_instance_id =
        instance_id == 0 ? GetCurrentInstanceId() : instance_id;
    if (!IsInstanceInited(resolved_instance_id) || user_id == nullptr ||
        peer == nullptr) {
        V2TIM_LOG(kError,
                  "[ffi] file_send: type={} status=invalid_arguments count=0",
                  transfer_type);
        return -1;
    }
    V2TIMManagerImpl* manager = GetInstanceFromId(resolved_instance_id);
    // Pin through friend lookup and transfer the guard to the caller.
    auto session = manager == nullptr
                       ? V2TIMManagerImpl::ToxSessionGuard()
                       : manager->AcquireToxSession();
    Tox* tox = session.tox();
    if (tox == nullptr) {
        V2TIM_LOG(kError,
                  "[ffi] file_send: type={} status=unavailable count=0",
                  transfer_type);
        return -1;
    }
    std::array<uint8_t, TOX_PUBLIC_KEY_SIZE> public_key{};
    if (!DecodePeerPublicKey(user_id, &public_key)) {
        V2TIM_LOG(kError,
                  "[ffi] file_send: type={} status=invalid_target count=0",
                  transfer_type);
        return -2;
    }
    TOX_ERR_FRIEND_BY_PUBLIC_KEY friend_error;
    const uint32_t friend_number =
        tox_friend_by_public_key(tox, public_key.data(), &friend_error);
    if (friend_error != TOX_ERR_FRIEND_BY_PUBLIC_KEY_OK) {
        V2TIM_LOG(kError,
                  "[ffi] file_send: type={} status=unknown_target count=0",
                  transfer_type);
        return -3;
    }
    TOX_ERR_FRIEND_QUERY query_error;
    const TOX_CONNECTION connection = tox_friend_get_connection_status(
        tox, friend_number, &query_error);
    if (query_error != TOX_ERR_FRIEND_QUERY_OK ||
        connection == TOX_CONNECTION_NONE) {
        V2TIM_LOG(kError,
                  "[ffi] file_send: type={} status=offline count=0",
                  transfer_type);
        return -4;
    }
    peer->instance_id = resolved_instance_id;
    peer->session = std::move(session);
    peer->friend_number = friend_number;
    return 1;
}

uint64_t FileTransferKey(uint32_t friend_number, uint32_t file_number) {
    return (static_cast<uint64_t>(friend_number) << 32) | file_number;
}

int DispatchFileOffer(ResolvedFilePeer& peer, uint32_t kind,
                      const uint8_t* file_id, const std::string& wire_name,
                      std::shared_ptr<SendContext> context) {
    if (peer.session_ended()) return -1;
    const auto manager = peer.session.manager_shared();
    // The offer and context must be published together before the next
    // disconnect or chunk callback. Drop the pin before waiting for iterate:
    // a profile save quiesces pins before taking the same iterate lock.
    peer.session = {};
    auto iterate_lock = manager->lockIterate();
    Tox* tox = manager->getTox();  // The iterate lock also excludes shutdown.
    if (!tox || manager->isAdmissionClosed()) return -1;
    TOX_ERR_FILE_SEND error;
    const uint32_t file_number = tox_file_send(
        tox, peer.friend_number, kind, context->size, file_id,
        reinterpret_cast<const uint8_t*>(wire_name.data()), wire_name.size(),
        &error);
    if (error == TOX_ERR_FILE_SEND_FRIEND_NOT_CONNECTED) return -4;
    if (error != TOX_ERR_FILE_SEND_OK) {
        V2TIM_LOG(kError, "[ffi] file_send: tox_file_send failed err={}", error);
        return -7;
    }
    if (manager->isAdmissionClosed()) return -1;
    StoreSendContext(peer.instance_id,
                     FileTransferKey(peer.friend_number, file_number),
                     std::move(context));
    return 1;
}

}

static int SendFile(int64_t instance_id, const char* user_id,
                    const char* file_path, int64_t transfer_id) {
    if (file_path == nullptr) return -1;
    ResolvedFilePeer peer;
    const int resolve_result =
        ResolveFilePeer(instance_id, user_id, "data", &peer);
    if (resolve_result < 0) return resolve_result;
    std::string path(file_path);
    uint64_t file_size = 0;
    if (!tim2tox::file_io::GetFileSizeUtf8(path, &file_size) ||
        file_size == 0) {
        V2TIM_LOG(kError, "[ffi] send_file: local file missing or empty");
        return -5;
    }
    auto context = std::make_shared<SendContext>();
    context->file.reset(tim2tox::file_io::OpenUtf8(path, "rb"));
    context->size = file_size;
    context->transfer_id = transfer_id;
    if (context->file == nullptr) {
        V2TIM_LOG(kError, "[ffi] send_file: failed to open local file");
        return -6;
    }
    std::string name = path;
    size_t pos = path.find_last_of("/\\");
    if (pos != std::string::npos) name = path.substr(pos + 1);
    const std::string wire_name =
        tim2tox::file_io::TruncateUtf8Filename(name);
    return DispatchFileOffer(peer, TOX_FILE_KIND_DATA, nullptr, wire_name,
                             std::move(context));
}

int tim2tox_ffi_send_file(int64_t instance_id, const char* user_id,
                         const char* file_path) {
    return SendFile(instance_id, user_id, file_path, 0);
}

int64_t tim2tox_ffi_send_file_tracked(int64_t instance_id, const char* user_id,
                                     const char* file_path) {
    static std::atomic<int64_t> next_transfer_id{1};
    const int64_t transfer_id =
        next_transfer_id.fetch_add(1, std::memory_order_relaxed);
    const int result = SendFile(instance_id, user_id, file_path, transfer_id);
    return result == 1 ? transfer_id : result;
}

int tim2tox_ffi_send_avatar(int64_t instance_id, const char* user_id, const uint8_t* avatar_data, size_t avatar_size) {
    if (avatar_size > kAvatarMaxBytes) {
        V2TIM_LOG(kError,
                  "[ffi] file_send: type=avatar status=oversized count={}",
                  avatar_size);
        return -8;
    }
    if (avatar_data == nullptr || avatar_size == 0) {
        V2TIM_LOG(kError,
                  "[ffi] file_send: type=avatar status=invalid_size count={}",
                  avatar_size);
        return -1;
    }
    ResolvedFilePeer peer;
    const int resolve_result =
        ResolveFilePeer(instance_id, user_id, "avatar", &peer);
    if (resolve_result < 0) return resolve_result;

    auto context = std::make_shared<SendContext>();
    context->memory = std::vector<uint8_t>(avatar_data,
                                           avatar_data + avatar_size);
    context->size = context->memory.size();
    std::array<uint8_t, TOX_HASH_LENGTH> file_id{};
    if (!tox_hash(file_id.data(), context->memory.data(),
                  context->memory.size())) {
        V2TIM_LOG(kError,
                  "[ffi] file_send: type=avatar status=hash_failed count={}",
                  avatar_size);
        return -5;
    }
    const std::string wire_name = LowerHex(file_id.data(), file_id.size());
    const int result = DispatchFileOffer(peer, TOX_FILE_KIND_AVATAR,
                                         file_id.data(), wire_name,
                                         std::move(context));
    if (result < 0) return result;
    V2TIM_LOG(kInfo, "[ffi] file_send: type=avatar status=sent count={}",
              avatar_size);
    return 1;
}

int tim2tox_ffi_delete_avatar(int64_t instance_id, const char* user_id) {
    ResolvedFilePeer peer;
    const int resolve_result =
        ResolveFilePeer(instance_id, user_id, "avatar_delete", &peer);
    if (resolve_result < 0) return resolve_result;
    if (peer.session_ended()) {
        V2TIM_LOG(kError,
                  "[ffi] file_send: type=avatar_delete status=session_ended count=0");
        return -1;
    }
    TOX_ERR_FILE_SEND send_error;
    tox_file_send(peer.tox(), peer.friend_number, TOX_FILE_KIND_AVATAR, 0, nullptr, nullptr, 0, &send_error);
    if (send_error != TOX_ERR_FILE_SEND_OK) {
        V2TIM_LOG(kError,
                  "[ffi] file_send: type=avatar_delete status=send_failed count=0");
        return -7;
    }
    // Same post-send check as the other two senders: a logout that landed
    // during tox_file_send queued the deletion on an instance that will never
    // iterate again, so it must not be reported as sent (codex 2026-09-26).
    if (peer.session_ended()) {
        V2TIM_LOG(kError,
                  "[ffi] file_send: type=avatar_delete status=session_ended count=0");
        return -1;
    }
    V2TIM_LOG(kInfo,
              "[ffi] file_send: type=avatar_delete status=sent count=0");
    return 1;
}

int tim2tox_ffi_iterate_current_instance(int count) {
    if (!IsCurrentInstanceInited() || count <= 0) return 0;
    V2TIMManagerImpl* manager_impl = GetCurrentInstance();
    if (!manager_impl) return 0;
    for (int i = 0; i < count; ++i) {
        // Re-taken every round: a callback may UnInitSDK, which runs (and drops
        // the ToxManager) when that iterate returns, so the NEXT round must not
        // drive a dead session.
        //
        // The Tox PIN is released before the iterate, deliberately. It bought
        // nothing — ToxManager::iterate() holds iterate_mutex_ across
        // tox_iterate() and re-checks tox_ under mutex_, which is what makes
        // the iterate safe — and holding it across the iterate put this loop on
        // the one forbidden lock order (pin, then wait for iterate_mutex_)
        // against a saver, so every profile save that overlapped a poll round
        // was skipped (codex 2026-09-26). The ToxManager itself stays alive
        // through the call: the guard's shared_ptr keeps it, and a teardown
        // reached from a callback is deferred to the end of the iterate.
        std::shared_ptr<ToxManager> manager;
        {
            const auto session = manager_impl->AcquireToxSession();
            if (!session) return i > 0 ? 1 : 0;
            manager = session.manager_shared();
        }
        if (!manager) return i > 0 ? 1 : 0;
        manager->iterate(0);
        // Test-mode pumps have no event thread: run the rendezvous planner here.
        manager_impl->RendezvousTick();
    }
    return 1;
}

// --- Test-mode virtual clock + manual iterate ---------------------------------
// Process-global virtual clock shared by all instances currently in test mode.
// Production callers never touch this; test_mode_ on V2TIMManagerImpl is the
// gate that decides whether mono_time reads from this value.
static std::atomic<uint64_t> g_virtual_time_ms{0};

extern "C" uint64_t tim2tox_virtual_time_cb(void* /*user_data*/) {
    return g_virtual_time_ms.load(std::memory_order_acquire);
}

int tim2tox_ffi_set_virtual_time_ms(uint64_t time_ms) {
    g_virtual_time_ms.store(time_ms, std::memory_order_release);
    return 1;
}

// Defined in V2TIMManagerImpl.cpp.
extern std::atomic<bool> g_default_test_mode;

int tim2tox_ffi_set_default_test_mode(int enabled) {
    g_default_test_mode.store(enabled != 0, std::memory_order_release);
    V2TIM_LOG(kInfo, "[ffi] set_default_test_mode: enabled={}", enabled);
    return 1;
}

int tim2tox_ffi_set_test_mode(int64_t instance_id, int enabled) {
    V2TIMManagerImpl* impl = nullptr;
    {
        std::lock_guard<std::mutex> lock(g_test_instances_mutex);
        auto it = g_test_instances.find(instance_id);
        if (it == g_test_instances.end()) {
            V2TIM_LOG(kError, "[ffi] set_test_mode: instance {} not found", (long long)instance_id);
            return 0;
        }
        impl = it->second;
    }
    if (!impl) return 0;
    impl->setTestMode(enabled != 0);
    V2TIM_LOG(kInfo, "[ffi] set_test_mode: instance_id={}, enabled={}", (long long)instance_id, enabled);
    return 1;
}

int tim2tox_ffi_iterate_instance(int64_t instance_id) {
    V2TIMManagerImpl* impl = nullptr;
    {
        std::lock_guard<std::mutex> lock(g_test_instances_mutex);
        auto it = g_test_instances.find(instance_id);
        if (it != g_test_instances.end()) impl = it->second;
    }
    if (!impl) return 0;
    // Drain task_queue first: in test mode there is no event_thread, so
    // PostToEventThread tasks (signaling dispatch etc.) only run when the
    // Dart-side tick loop pumps them through here.
    impl->DrainTaskQueue();
    ToxManager* tm = impl->GetToxManager();
    if (!tm || tm->isShuttingDown()) return 0;
    tm->iterate(0);
    // Rendezvous planner (join -> found timers etc.): in test mode nothing
    // else drives it, exactly like the signaling timeouts below.
    impl->RendezvousTick();
    // Iterate-driven signaling timeout dispatch. In test mode the deadline is
    // measured against the virtual clock, so OnInvitationTimeout fires when
    // pumpTestTick has advanced enough virtual ms — no wall-clock dependency.
    {
        V2TIMSignalingManager* sig = impl->GetSignalingManager();
        if (sig) {
            static_cast<V2TIMSignalingManagerImpl*>(sig)->CheckTimeouts();
        }
    }
    // Timed group mutes expire against the same (virtual) clock.
    if (V2TIMGroupManager* grp = impl->GetGroupManager()) {
        static_cast<V2TIMGroupManagerImpl*>(grp)->CheckMuteExpiries();
    }
    return 1;
}

int tim2tox_ffi_iterate_all_instances(int count) {
    if (!IsCurrentInstanceInited() || count <= 0) return 0;
    std::vector<V2TIMManagerImpl*> copy;
    {
        std::lock_guard<std::mutex> lock(g_test_instances_mutex);
        copy.reserve(g_test_instances.size());
        for (const auto& kv : g_test_instances) {
            if (kv.second) copy.push_back(kv.second);
        }
    }
    if (copy.empty()) return 0;
    for (int round = 0; round < count; ++round) {
        for (V2TIMManagerImpl* manager : copy) {
            // Same rule as tim2tox_ffi_iterate_current_instance: keep the
            // ToxManager, drop the Tox pin BEFORE the iterate, or a profile
            // save that overlaps this loop waits out its whole quiesce and is
            // skipped (codex 2026-09-26).
            std::shared_ptr<ToxManager> tox_manager;
            {
                const auto session = manager->AcquireToxSession();
                if (!session) continue;
                tox_manager = session.manager_shared();
            }
            if (tox_manager) tox_manager->iterate(0);
            // Test-mode pumps have no event thread: run the rendezvous planner here.
            manager->RendezvousTick();
        }
    }
    return static_cast<int>(copy.size());
}

int tim2tox_ffi_get_self_connection_status(void) {
    if (!IsCurrentInstanceInited()) return 0;
    V2TIMManagerImpl* manager_impl = GetCurrentInstance();
    if (!manager_impl) return 0;
    const auto session = manager_impl->AcquireToxSession();
    Tox* tox = session.tox();
    if (!tox) return 0;
    TOX_CONNECTION status = tox_self_get_connection_status(tox);
    return (int)status;
}

int tim2tox_ffi_get_udp_port(int64_t instance_id) {
    if (instance_id == 0) instance_id = GetCurrentInstanceId();
    V2TIMManagerImpl* manager_impl = GetInstanceFromId(instance_id);
    if (!manager_impl) {
        V2TIM_LOG(kError, "[ffi] get_udp_port: instance_id={} V2TIMManagerImpl instance is null", (long long)instance_id);
        return 0;
    }
    const auto session = manager_impl->AcquireToxSession();
    Tox* tox = session.tox();
    if (!tox) {
        V2TIM_LOG(kError, "[ffi] get_udp_port: Tox instance is null");
        return 0;
    }
    
    Tox_Err_Get_Port err;
    uint16_t port = tox_self_get_udp_port(tox, &err);

    if (err != TOX_ERR_GET_PORT_OK) {
        V2TIM_LOG(kError, "[ffi] get_udp_port: instance_id={} error {} (TOX_ERR_GET_PORT_OK={}, TOX_ERR_GET_PORT_NOT_BOUND={})",
                  (long long)instance_id, err, TOX_ERR_GET_PORT_OK, TOX_ERR_GET_PORT_NOT_BOUND);
        return 0;
    }

    V2TIM_LOG(kInfo, "[Bootstrap] get_udp_port instance_id={} port={}", (long long)instance_id, (unsigned)port);
    return (int)port;
}

int tim2tox_ffi_get_dht_id_for_instance(int64_t instance_id, char* out_dht_id, int out_len) {
    if (!out_dht_id || out_len < 65) return 0;
    V2TIMManagerImpl* manager_impl = static_cast<V2TIMManagerImpl*>(GetManagerForInstanceId(instance_id));
    if (!manager_impl) {
        V2TIM_LOG(kError, "[ffi] get_dht_id_for_instance: instance_id={} V2TIMManagerImpl instance is null", (long long)instance_id);
        return 0;
    }
    const auto session = manager_impl->AcquireToxSession();
    Tox* tox = session.tox();
    if (!tox) {
        V2TIM_LOG(kError, "[ffi] get_dht_id_for_instance: instance_id={} Tox instance is null", (long long)instance_id);
        return 0;
    }
    
    uint8_t dht_id[TOX_PUBLIC_KEY_SIZE];
    tox_self_get_dht_id(tox, dht_id);
    
    // Convert to hex string
    std::string dht_id_hex = ToxUtil::tox_bytes_to_hex(dht_id, TOX_PUBLIC_KEY_SIZE);
    
    if (dht_id_hex.length() >= (size_t)out_len) {
        V2TIM_LOG(kError, "[ffi] get_dht_id_for_instance: buffer too small (need {}, got {})", dht_id_hex.length(), out_len);
        return 0;
    }
    
    strncpy(out_dht_id, dht_id_hex.c_str(), out_len - 1);
    out_dht_id[out_len - 1] = '\0';
    
    return (int)dht_id_hex.length();
}

int tim2tox_ffi_get_dht_id(char* out_dht_id, int out_len) {
    V2TIMManagerImpl* manager_impl = GetCurrentInstance();
    if (!manager_impl) return 0;
    int64_t instance_id = GetInstanceIdFromManager(manager_impl);
    if (instance_id == kInstanceIdDestroyed) return 0;
    return tim2tox_ffi_get_dht_id_for_instance(instance_id, out_dht_id, out_len);
}

int tim2tox_ffi_add_bootstrap_node(int64_t instance_id, const char* host, int port, const char* public_key_hex) {
    if (!host || !public_key_hex) return 0;
    if (instance_id == 0) instance_id = GetCurrentInstanceId();
    V2TIMManagerImpl* manager_impl = GetInstanceFromId(instance_id);
    if (!manager_impl) {
        V2TIM_LOG(kError, "[ffi] add_bootstrap_node: instance_id={} V2TIMManagerImpl instance is null", (long long)instance_id);
        return 0;
    }
    // Pinned across the bootstrap + add_tcp_relay sequence below.
    const auto session = manager_impl->AcquireToxSession();
    Tox* tox = session.tox();
    if (!tox) {
        V2TIM_LOG(kError, "[ffi] add_bootstrap_node: Tox instance is null");
        return 0;
    }
    
    uint8_t key_bin[TOX_PUBLIC_KEY_SIZE];
    if (!ToxUtil::tox_hex_to_bytes(public_key_hex, strlen(public_key_hex), key_bin, TOX_PUBLIC_KEY_SIZE)) {
        V2TIM_LOG(kError, "[ffi] add_bootstrap_node: Failed to convert public key hex");
        return 0;
    }
    
    // Add bootstrap node
    // Reference: c-toxcore's tox_node_bootstrap only calls tox_bootstrap
    // We also add TCP relay for better connectivity
    //
    // IPv6-only / NAT64 (checklist N3): an IPv4 literal is expanded to its
    // NAT64-synthesized IPv6 address(es) FIRST, then the literal itself; on
    // any other network the candidate list is just {host}. toxcore keeps only
    // the first onion-bootstrap / TCP-relay address per public key, hence the
    // order. Success if ANY candidate bootstrapped. See source/Nat64Synthesis.h.
    const std::vector<std::string> candidates =
        tim2tox::nat64::BootstrapHostCandidates(host);
    bool bootstrap_ok = false;
    Tox_Err_Bootstrap bootstrap_err = TOX_ERR_BOOTSTRAP_BAD_HOST;
    for (size_t i = 0; i < candidates.size(); ++i) {
        const char* candidate = candidates[i].c_str();
        Tox_Err_Bootstrap candidate_err;
        const bool candidate_ok =
            tox_bootstrap(tox, candidate, (uint16_t)port, key_bin, &candidate_err);
        if (candidate_ok && candidate_err == TOX_ERR_BOOTSTRAP_OK) {
            bootstrap_ok = true;
            bootstrap_err = TOX_ERR_BOOTSTRAP_OK;
        } else {
            if (!bootstrap_ok) bootstrap_err = candidate_err;
            V2TIM_LOG(kError, "[ffi] add_bootstrap_node: tox_bootstrap failed with error {} (candidate {} of {})",
                      candidate_err, i + 1, candidates.size());
            // Continue anyway, as TCP relay might still work
        }

        // Add TCP relay on same port (helps with connectivity)
        Tox_Err_Bootstrap relay_err;
        tox_add_tcp_relay(tox, candidate, (uint16_t)port, key_bin, &relay_err);
        // Try common alternate ports
        tox_add_tcp_relay(tox, candidate, 443, key_bin, nullptr);
        tox_add_tcp_relay(tox, candidate, 3389, key_bin, nullptr);
    }

    V2TIM_LOG(kInfo, "[Bootstrap] add_bootstrap_node instance_id={} host={} port={} candidates={} bootstrap_ok={} err={} (0=OK)",
            (long long)instance_id, host, port, candidates.size(), bootstrap_ok ? 1 : 0, bootstrap_err);

    return bootstrap_ok ? 1 : 0;
}

// Flutter SDK binding functions
// These functions are called by Flutter SDK's native binding layer
// They need to be exported from the dynamic library

extern "C" {
// Note: Dart* functions (DartInitSDK, DartDeleteFromFriendList, DartFindMessages, etc.)
// are now implemented in dart_compat_layer.cpp to avoid duplicate symbols.
// The old implementations have been removed from this file.

int tim2tox_ffi_file_control(int64_t instance_id, const char* user_id, uint32_t file_number, int control) {
    int64_t id = (instance_id == 0) ? GetCurrentInstanceId() : instance_id;
    if (!IsInstanceInited(id) || !user_id) {
        V2TIM_LOG(kError,
                  "[ffi] file_control: type=file status=invalid_arguments count=0");
        return -1;
    }
    if (instance_id == 0) instance_id = GetCurrentInstanceId();
    V2TIMManagerImpl* manager_impl = GetInstanceFromId(instance_id);
    if (!manager_impl) {
        V2TIM_LOG(kError,
                  "[ffi] file_control: type=file status=manager_unavailable count=0");
        return -1;
    }
    // Pinned across the friend lookup + file_control sequence below.
    const auto session = manager_impl->AcquireToxSession();
    Tox* tox = session.tox();
    if (!tox) {
        V2TIM_LOG(kError,
                  "[ffi] file_control: type=file status=tox_unavailable count=0");
        return -1;
    }
    std::array<uint8_t, TOX_PUBLIC_KEY_SIZE> pubkey{};
    if (!DecodePeerPublicKey(user_id, &pubkey)) {
        V2TIM_LOG(kError,
                  "[ffi] file_control: type=file status=invalid_target count=0");
        return -2;
    }
    TOX_ERR_FRIEND_BY_PUBLIC_KEY err;
    uint32_t friend_no = tox_friend_by_public_key(tox, pubkey.data(), &err);
    if (err != TOX_ERR_FRIEND_BY_PUBLIC_KEY_OK) {
        V2TIM_LOG(kError,
                  "[ffi] file_control: type=file status=unknown_target count=0");
        return -2;
    }
    // Map control value to TOX_FILE_CONTROL
    TOX_FILE_CONTROL tox_control;
    switch (control) {
        case 0: tox_control = TOX_FILE_CONTROL_RESUME; break;
        case 1: tox_control = TOX_FILE_CONTROL_PAUSE; break;
        case 2: tox_control = TOX_FILE_CONTROL_CANCEL; break;
        default:
            V2TIM_LOG(kError,
                      "[ffi] file_control: type=file status=invalid_control count={}",
                      control);
            return -1;
    }
    FILE* opened_file = nullptr;
    std::string opened_path;
    if (control == 0) {
        const uint64_t key =
            (static_cast<uint64_t>(friend_no) << 32) | file_number;
        std::lock_guard<std::mutex> lk(G.send_mtx);
        auto instance_it = G.recv_files.find(instance_id);
        if (instance_it == G.recv_files.end()) {
            V2TIM_LOG(kError,
                      "[ffi] file_control: type=file status=context_missing count=0");
            return -3;
        }
        auto it = instance_it->second.find(key);
        if (it == instance_it->second.end()) {
            V2TIM_LOG(kError,
                      "[ffi] file_control: type=file status=context_missing count=0");
            return -3;
        }
        if (it->second.kind == TOX_FILE_KIND_AVATAR &&
            it->second.size > kAvatarMaxBytes) {
            V2TIM_LOG(kWarning,
                      "[ffi] file_control: type=avatar status=oversized count={}",
                      (unsigned long long)it->second.size);
            return -6;
        }
        if (it->second.fp == nullptr) {
            opened_path = it->second.path;
            std::string space_dir = G.file_recv_dir;
            const std::string::size_type last_slash =
                opened_path.find_last_of("/\\");
            if (last_slash != std::string::npos) {
                const std::string parent_dir = opened_path.substr(0, last_slash);
                if (!parent_dir.empty()) {
                    space_dir = parent_dir;
                    const int mkdir_result =
                        tim2tox_mkdir(parent_dir.c_str(), 0755);
                    if (mkdir_result != 0 && errno != EEXIST) {
                        V2TIM_LOG(kError,
                                  "[ffi] file_control: type=file status=directory_failed count=0");
                    }
                }
            }
            // Checklist M5 (low storage). Regular files only: avatar receives
            // are small (<= 10 MiB, checked above) and owned by the avatar flow.
            const bool track_receive = it->second.kind != TOX_FILE_KIND_AVATAR;
            uint64_t available = 0;
            if (track_receive && it->second.size != UINT64_MAX &&
                tim2tox::file_io::AvailableBytes(space_dir, &available) &&
                !tim2tox::file_io::HasRoomForReceive(
                    available, it->second.size,
                    tim2tox::file_io::kReceiveReserveBytes)) {
                // Refuse BEFORE accepting: nothing is opened, the offer stays
                // pending, and Dart can tell the user to free space.
                V2TIM_LOG(kWarning,
                          "[ffi] file_control: type=file status=insufficient_space count={}",
                          (unsigned long long)it->second.size);
                return -7;
            }
            const std::string marker_path =
                tim2tox::file_io::ReceiveMarkerPath(opened_path);
            if (track_receive) {
                // "Not finalized yet" sidecar: removed by Dart once the file is
                // finalized, by native on failure / cancel; a leftover one is
                // swept at the next set_file_recv_dir.
                errno = 0;
                FILE* marker = tim2tox::file_io::OpenUtf8(marker_path, "wb");
                int marker_errno = errno;
                bool marker_ok = marker != nullptr;
                if (marker_ok) {
                    errno = 0;
                    if (fclose(marker) != 0) {
                        marker_ok = false;
                        marker_errno = errno;
                    }
                }
                if (!marker_ok) {
                    V2TIM_LOG(kError,
                              "[ffi] file_control: type=file status=marker_failed count=0");
                    tim2tox::file_io::RemoveUtf8(marker_path);
                    if (tim2tox::file_io::IsNoSpaceErrno(marker_errno)) return -7;
                    return -5;
                }
            }
            errno = 0;
            opened_file = tim2tox::file_io::OpenUtf8(opened_path, "wb");
            if (opened_file == nullptr) {
                const int open_errno = errno;
                V2TIM_LOG(kError,
                          "[ffi] file_control: type=file status=open_failed count=0");
                if (track_receive) tim2tox::file_io::RemoveUtf8(marker_path);
                if (tim2tox::file_io::IsNoSpaceErrno(open_errno)) return -7;
                return -5;
            }
            it->second.fp = opened_file;
            V2TIM_LOG(kInfo,
                      "[ffi] file_control: type=file status=opened count={}",
                      opened_path.size());
        }
    }

    TOX_ERR_FILE_CONTROL f_err;
    bool success = tox_file_control(tox, friend_no, file_number, tox_control, &f_err);
    if (!success) {
        if (opened_file != nullptr) {
            const uint64_t key =
                (static_cast<uint64_t>(friend_no) << 32) | file_number;
            std::lock_guard<std::mutex> lk(G.send_mtx);
            auto instance_it = G.recv_files.find(instance_id);
            if (instance_it != G.recv_files.end()) {
                auto it = instance_it->second.find(key);
                if (it != instance_it->second.end() &&
                    it->second.fp == opened_file) {
                    fclose(opened_file);
                    it->second.fp = nullptr;
                    if (tim2tox::file_io::HasExactFileSize(opened_path, 0)) {
                        tim2tox::file_io::RemoveUtf8(opened_path);
                    }
                    tim2tox::file_io::RemoveUtf8(
                        tim2tox::file_io::ReceiveMarkerPath(opened_path));
                }
            }
        }
        V2TIM_LOG(kError,
                  "[ffi] file_control: type=file status=control_failed count={}",
                  control);
        return -4;
    }
    V2TIM_LOG(kInfo,
              "[ffi] file_control: type=file status=controlled count={}",
              control);
    if (control == 2) { // CANCEL
        // Clean up file context
        uint64_t key = (static_cast<uint64_t>(friend_no) << 32) | file_number;
        EnqueueTrackedSendFailure(instance_id, FindSendContext(instance_id, key));
        EraseSendContext(instance_id, key);
        {
            std::lock_guard<std::mutex> lk(G.send_mtx);
            auto instance_it = G.recv_files.find(instance_id);
            if (instance_it != G.recv_files.end()) {
                auto it = instance_it->second.find(key);
                if (it != instance_it->second.end()) {
                    if (it->second.fp) {
                        fclose(it->second.fp);
                    }
                    // Remove file (and its unfinished-receive marker) if it exists
                    tim2tox::file_io::RemoveUtf8(it->second.path);
                    tim2tox::file_io::RemoveUtf8(
                        tim2tox::file_io::ReceiveMarkerPath(it->second.path));
                    instance_it->second.erase(it);
                }
            }
        }
    }
    return 1; // success
}

int tim2tox_ffi_set_file_recv_dir(const char* dir_path) {
    if (!dir_path) return 0;
    G.file_recv_dir = std::string(dir_path);
    // Ensure directory exists
    int mkdir_result = tim2tox_mkdir(G.file_recv_dir.c_str(), 0755);
    if (mkdir_result != 0 && errno != EEXIST) {
        V2TIM_LOG(kError, "[ffi] set_file_recv_dir: failed to create receive directory (errno: {})", errno);
        return 0;
    }
    V2TIM_LOG(kInfo, "[ffi] set_file_recv_dir: configured path_length={}", G.file_recv_dir.size());
    SweepUnfinishedReceives(G.file_recv_dir);
    return 1;
}

void tim2tox_ffi_set_log_file(const char* path) {
    if (!path) return;
    V2TIMLog::getInstance().setLogFile(path);
    V2TIMLog::getInstance().enableConsoleOutput(false);
}

// IRC Dynamic Library Management Functions
int tim2tox_ffi_irc_load_library(const char* library_path) {
    std::lock_guard<std::mutex> lock(g_irc_lib_mutex);
    
    if (g_irc_lib_loaded) {
        V2TIM_LOG(kInfo, "[ffi] IRC library already loaded");
        return 1;
    }
    
    if (!library_path) {
        V2TIM_LOG(kError, "[ffi] irc_load_library: library_path is null");
        return 0;
    }
    
    V2TIM_LOG(kInfo, "[ffi] Loading IRC library from: {}", library_path);
    
    void* handle = dlopen(library_path, RTLD_LAZY);
    if (!handle) {
        V2TIM_LOG(kError, "[ffi] Failed to load IRC library: {}", dlerror());
        return 0;
    }
    
    // Load function symbols
    g_irc_init = (irc_init_t)dlsym(handle, "irc_client_init");
    g_irc_shutdown = (irc_shutdown_t)dlsym(handle, "irc_client_shutdown");
    g_irc_connect_channel = (irc_connect_channel_t)dlsym(handle, "irc_client_connect_channel");
    g_irc_disconnect_channel = (irc_disconnect_channel_t)dlsym(handle, "irc_client_disconnect_channel");
    g_irc_send_message = (irc_send_message_t)dlsym(handle, "irc_client_send_message");
    g_irc_is_connected = (irc_is_connected_t)dlsym(handle, "irc_client_is_connected");
    g_irc_set_message_callback = (irc_set_message_callback_t)dlsym(handle, "irc_client_set_message_callback");
    g_irc_set_tox_message_callback = (irc_set_tox_message_callback_t)dlsym(handle, "irc_client_set_tox_message_callback");
    g_irc_forward_tox_message = (irc_forward_tox_message_t)dlsym(handle, "irc_client_forward_tox_message");
    g_irc_set_connection_status_callback = (irc_set_connection_status_callback_t)dlsym(handle, "irc_client_set_connection_status_callback");
    g_irc_set_user_list_callback = (irc_set_user_list_callback_t)dlsym(handle, "irc_client_set_user_list_callback");
    g_irc_set_user_join_part_callback = (irc_set_user_join_part_callback_t)dlsym(handle, "irc_client_set_user_join_part_callback");
    
    // Check required symbols (new callbacks are optional)
    if (!g_irc_init || !g_irc_shutdown || !g_irc_connect_channel || !g_irc_disconnect_channel || 
        !g_irc_send_message || !g_irc_is_connected || !g_irc_set_message_callback || !g_irc_set_tox_message_callback || !g_irc_forward_tox_message) {
        V2TIM_LOG(kError, "[ffi] Failed to load required IRC library symbols: {}", dlerror());
        dlclose(handle);
        return 0;
    }
    
    if (!g_irc_set_connection_status_callback || !g_irc_set_user_list_callback ||
        !g_irc_set_user_join_part_callback) {
        V2TIM_LOG(kWarning, "[ffi] IRC status/user callbacks are unavailable in this libirc_client build");
    }
    
    g_irc_lib_handle = handle;
    
    // Initialize library
    if (g_irc_init() != 1) {
        V2TIM_LOG(kError, "[ffi] Failed to initialize IRC library");
        dlclose(handle);
        g_irc_lib_handle = nullptr;
        return 0;
    }
    
    // Set up callbacks
    g_irc_set_message_callback([](const char* group_id, const char* sender_nick, const char* message, void* user_data) {
        // Send message to Tox group via V2TIMManager
        V2TIMManagerImpl* manager_impl = GetCurrentInstance();
        V2TIMManager* manager = manager_impl;
        if (!manager) return;
        
        V2TIMString groupID(group_id);
        V2TIMString text(message);
        
        // Send message to group (async, no callback needed)
        manager->SendGroupTextMessage(text, groupID, V2TIM_PRIORITY_NORMAL, nullptr);
        
        V2TIM_LOG(kInfo, "[ffi] IRC message forwarded to Tox group {}: {}: {}", 
                group_id, sender_nick, message);
    }, nullptr);
    
    // Note: tox_message_callback is not needed here because forwarding happens
    // directly in IrcClientManager::onToxGroupMessage which is called from V2TIMManagerImpl
    // We just need to ensure the library is loaded and initialized
    
    // Set up connection status, user list, and join/part callbacks
    // These will be set from Flutter layer via FFI functions
    
    g_irc_lib_loaded = true;
    V2TIM_LOG(kInfo, "[ffi] IRC library loaded successfully");
    
    return 1;
}

int tim2tox_ffi_irc_unload_library(void) {
    std::lock_guard<std::mutex> lock(g_irc_lib_mutex);
    
    if (!g_irc_lib_loaded) {
        return 1; // Already unloaded
    }
    
    if (g_irc_shutdown) {
        g_irc_shutdown();
    }

    // Deliberately do NOT dlclose the library. connectToServer() runs DNS
    // resolution on detached helper threads that can still be executing
    // libirc_client code (getaddrinfo + the shared_ptr/thread unwind) after
    // shutdown() returns; unmapping the library out from under such a thread
    // would crash. Leaving the (small) library mapped is harmless — it is a
    // logical unload: we drop our handle + function pointers and mark it
    // unloaded, and a subsequent load re-dlopen()s the still-mapped image
    // (the loader just re-bumps its refcount) and re-resolves the symbols.
    g_irc_lib_handle = nullptr;

    // Clear function pointers
    g_irc_init = nullptr;
    g_irc_shutdown = nullptr;
    g_irc_connect_channel = nullptr;
    g_irc_disconnect_channel = nullptr;
    g_irc_send_message = nullptr;
    g_irc_is_connected = nullptr;
    g_irc_set_message_callback = nullptr;
    g_irc_set_tox_message_callback = nullptr;
    g_irc_forward_tox_message = nullptr;
    g_irc_set_connection_status_callback = nullptr;
    g_irc_set_user_list_callback = nullptr;
    g_irc_set_user_join_part_callback = nullptr;
    
    g_irc_lib_loaded = false;
    V2TIM_LOG(kInfo, "[ffi] IRC library unloaded");
    
    return 1;
}

int tim2tox_ffi_irc_is_library_loaded(void) {
    std::lock_guard<std::mutex> lock(g_irc_lib_mutex);
    return g_irc_lib_loaded ? 1 : 0;
}

void tim2tox_ffi_irc_set_connection_status_callback(tim2tox_irc_connection_status_callback_t callback, void* user_data) {
    std::lock_guard<std::mutex> lock(g_irc_lib_mutex);
    if (!g_irc_lib_loaded || !g_irc_set_connection_status_callback) {
        V2TIM_LOG(kWarning, "[ffi] IRC connection status callback setter unavailable");
        return;
    }
    {
        std::lock_guard<std::mutex> callback_lock(g_tim2tox_irc_callback_mutex);
        g_tim2tox_irc_connection_status_callback = callback;
        g_tim2tox_irc_connection_status_user_data = user_data;
    }
    g_irc_set_connection_status_callback(
        callback ? tim2tox_irc_connection_status_callback_bridge : nullptr,
        nullptr);
}

void tim2tox_ffi_irc_set_user_list_callback(tim2tox_irc_user_list_callback_t callback, void* user_data) {
    std::lock_guard<std::mutex> lock(g_irc_lib_mutex);
    if (!g_irc_lib_loaded || !g_irc_set_user_list_callback) {
        V2TIM_LOG(kWarning, "[ffi] IRC user list callback setter unavailable");
        return;
    }
    {
        std::lock_guard<std::mutex> callback_lock(g_tim2tox_irc_callback_mutex);
        g_tim2tox_irc_user_list_callback = callback;
        g_tim2tox_irc_user_list_user_data = user_data;
    }
    g_irc_set_user_list_callback(
        callback ? tim2tox_irc_user_list_callback_bridge : nullptr,
        nullptr);
}

void tim2tox_ffi_irc_set_user_join_part_callback(tim2tox_irc_user_join_part_callback_t callback, void* user_data) {
    std::lock_guard<std::mutex> lock(g_irc_lib_mutex);
    if (!g_irc_lib_loaded || !g_irc_set_user_join_part_callback) {
        V2TIM_LOG(kWarning, "[ffi] IRC user join/part callback setter unavailable");
        return;
    }
    {
        std::lock_guard<std::mutex> callback_lock(g_tim2tox_irc_callback_mutex);
        g_tim2tox_irc_user_join_part_callback = callback;
        g_tim2tox_irc_user_join_part_user_data = user_data;
    }
    g_irc_set_user_join_part_callback(
        callback ? tim2tox_irc_user_join_part_callback_bridge : nullptr,
        nullptr);
}

// IRC Channel Management Functions (delegate to dynamic library)
int tim2tox_ffi_irc_connect_channel(const char* server, int port, const char* channel, const char* password, const char* group_id, const char* sasl_username, const char* sasl_password, int use_ssl, const char* custom_nickname) {
    std::lock_guard<std::mutex> lock(g_irc_lib_mutex);
    if (!g_irc_lib_loaded || !g_irc_connect_channel) {
        V2TIM_LOG(kError, "[ffi] IRC library not loaded");
        return 0;
    }
    return g_irc_connect_channel(server, port, channel, password, group_id, sasl_username, sasl_password, use_ssl, custom_nickname);
}

int tim2tox_ffi_irc_disconnect_channel(const char* channel) {
    std::lock_guard<std::mutex> lock(g_irc_lib_mutex);
    if (!g_irc_lib_loaded || !g_irc_disconnect_channel) {
        return 0;
    }
    return g_irc_disconnect_channel(channel);
}

int tim2tox_ffi_irc_send_message(const char* channel, const char* message) {
    std::lock_guard<std::mutex> lock(g_irc_lib_mutex);
    if (!g_irc_lib_loaded || !g_irc_send_message) {
        return 0;
    }
    return g_irc_send_message(channel, message);
}

int tim2tox_ffi_irc_is_connected(const char* channel) {
    std::lock_guard<std::mutex> lock(g_irc_lib_mutex);
    if (!g_irc_lib_loaded || !g_irc_is_connected) {
        return 0;
    }
    return g_irc_is_connected(channel);
}

int tim2tox_ffi_irc_forward_tox_message(const char* group_id, const char* sender, const char* message) {
    std::lock_guard<std::mutex> lock(g_irc_lib_mutex);
    if (!g_irc_lib_loaded || !g_irc_forward_tox_message) {
        return 0; // Library not loaded
    }
    return g_irc_forward_tox_message(group_id, sender, message);
}

// ============================================================================
// Signaling (Call Invitation) Implementation
// ============================================================================

namespace {
    // Signaling callback storage
    struct SignalingCallbacks {
        tim2tox_signaling_invitation_callback_t on_invitation = nullptr;
        tim2tox_signaling_cancel_callback_t on_cancel = nullptr;
        tim2tox_signaling_accept_callback_t on_accept = nullptr;
        tim2tox_signaling_reject_callback_t on_reject = nullptr;
        tim2tox_signaling_timeout_callback_t on_timeout = nullptr;
        void* user_data = nullptr;
    } g_signaling_callbacks;
    std::mutex g_signaling_callbacks_mutex;
    
    // Signaling listener implementation
    class SignalingListenerImpl : public V2TIMSignalingListener {
    public:
        void OnReceiveNewInvitation(const V2TIMString& inviteID, const V2TIMString& inviter,
                                     const V2TIMString& groupID, const V2TIMStringVector& inviteeList,
                                     const V2TIMString& data) override {
            std::lock_guard<std::mutex> lock(g_signaling_callbacks_mutex);
            if (g_signaling_callbacks.on_invitation) {
                g_signaling_callbacks.on_invitation(
                    inviteID.CString(), inviter.CString(), groupID.CString(),
                    data.CString(), g_signaling_callbacks.user_data);
            }
        }
        
        void OnInvitationCancelled(const V2TIMString& inviteID, const V2TIMString& inviter,
                                    const V2TIMString& data) override {
            std::lock_guard<std::mutex> lock(g_signaling_callbacks_mutex);
            if (g_signaling_callbacks.on_cancel) {
                g_signaling_callbacks.on_cancel(
                    inviteID.CString(), inviter.CString(), data.CString(),
                    g_signaling_callbacks.user_data);
            }
        }
        
        void OnInviteeAccepted(const V2TIMString& inviteID, const V2TIMString& invitee,
                                const V2TIMString& data) override {
            std::lock_guard<std::mutex> lock(g_signaling_callbacks_mutex);
            if (g_signaling_callbacks.on_accept) {
                g_signaling_callbacks.on_accept(
                    inviteID.CString(), invitee.CString(), data.CString(),
                    g_signaling_callbacks.user_data);
            }
        }
        
        void OnInviteeRejected(const V2TIMString& inviteID, const V2TIMString& invitee,
                                const V2TIMString& data) override {
            std::lock_guard<std::mutex> lock(g_signaling_callbacks_mutex);
            if (g_signaling_callbacks.on_reject) {
                g_signaling_callbacks.on_reject(
                    inviteID.CString(), invitee.CString(), data.CString(),
                    g_signaling_callbacks.user_data);
            }
        }
        
        void OnInvitationTimeout(const V2TIMString& inviteID, const V2TIMStringVector& inviteeList) override {
            std::lock_guard<std::mutex> lock(g_signaling_callbacks_mutex);
            if (g_signaling_callbacks.on_timeout) {
                // Get inviter from active invites if available
                // For simplicity, we'll pass empty string if not found
                g_signaling_callbacks.on_timeout(
                    inviteID.CString(), "", g_signaling_callbacks.user_data);
            }
        }
    };
    
    SignalingListenerImpl g_tim2tox_signaling_listener;  // Renamed to avoid conflict with dart_compat_utils.cpp
}

int tim2tox_ffi_signaling_add_listener(
    tim2tox_signaling_invitation_callback_t on_invitation,
    tim2tox_signaling_cancel_callback_t on_cancel,
    tim2tox_signaling_accept_callback_t on_accept,
    tim2tox_signaling_reject_callback_t on_reject,
    tim2tox_signaling_timeout_callback_t on_timeout,
    void* user_data) {
    
    if (!IsCurrentInstanceInited()) return 0;
    
    std::lock_guard<std::mutex> lock(g_signaling_callbacks_mutex);
    g_signaling_callbacks.on_invitation = on_invitation;
    g_signaling_callbacks.on_cancel = on_cancel;
    g_signaling_callbacks.on_accept = on_accept;
    g_signaling_callbacks.on_reject = on_reject;
    g_signaling_callbacks.on_timeout = on_timeout;
    g_signaling_callbacks.user_data = user_data;
    
    auto* signaling_mgr = GetCurrentInstance()->GetSignalingManager();
    if (signaling_mgr) {
        signaling_mgr->AddSignalingListener(&g_tim2tox_signaling_listener);
        return 1;
    }
    return 0;
}

void tim2tox_ffi_signaling_remove_listener(void) {
    if (!IsCurrentInstanceInited()) return;
    
    auto* signaling_mgr = GetCurrentInstance()->GetSignalingManager();
    if (signaling_mgr) {
        signaling_mgr->RemoveSignalingListener(&g_tim2tox_signaling_listener);
    }
    
    std::lock_guard<std::mutex> lock(g_signaling_callbacks_mutex);
    g_signaling_callbacks = SignalingCallbacks();
}

int tim2tox_ffi_signaling_invite(const char* invitee, const char* data, int online_user_only, int timeout, char* out_invite_id, int out_invite_id_len) {
    const long long input_length = data ? (long long)std::strlen(data) : 0LL;
    const bool has_target = invitee != nullptr;
    const bool has_out_buffer = out_invite_id != nullptr;
    const int buffer_length = out_invite_id_len;
    V2TIM_LOG(kInfo, "[ffi] signaling_invite: called status=start timeout={} has_target={} input_length={} online_user_only={} has_out_buffer={} out_buffer_length={}",
              timeout, has_target ? 1 : 0, input_length,
              online_user_only != 0 ? 1 : 0, has_out_buffer ? 1 : 0, buffer_length);

    if (!IsCurrentInstanceInited()) {
        V2TIM_LOG(kError, "[ffi] signaling_invite: status=not_initialized timeout={}", timeout);
        return 0;
    }

    if (!invitee || !out_invite_id || out_invite_id_len < 1) {
        V2TIM_LOG(kError, "[ffi] signaling_invite: status=invalid_parameters timeout={} has_target={} has_out_buffer={} out_buffer_length={}",
                  timeout, has_target ? 1 : 0, has_out_buffer ? 1 : 0, buffer_length);
        return 0;
    }

    auto* manager_impl = GetCurrentInstance();
    auto* signaling_mgr = manager_impl->GetSignalingManager();
    if (!signaling_mgr) {
        V2TIM_LOG(kError, "[ffi] signaling_invite: status=no_signaling_manager timeout={}", timeout);
        return 0;
    }
    
    V2TIMString invitee_str(invitee);
    V2TIMString data_str(data ? data : "");
    V2TIMOfflinePushInfo offline_push;
    
    class CallbackImpl : public V2TIMCallback {
    public:
        CallbackImpl() : success_(false) {}

        void OnSuccess() override {
            if (!terminal_gate_.TryComplete()) return;
            success_.store(true, std::memory_order_release);
            V2TIM_LOG(kInfo, "[ffi] signaling_invite: callback status=success");
        }
        void OnError(int code, const V2TIMString& desc) override {
            (void)code;
            (void)desc;
            if (!terminal_gate_.TryComplete()) return;
            success_.store(false, std::memory_order_release);
            V2TIM_LOG(kError, "[ffi] signaling_invite: callback status=error");
        }

        auto success() const -> bool { return success_.load(std::memory_order_acquire); }
        std::uint32_t terminal_attempt_count() const { return terminal_gate_.attempt_count(); }
        bool TryCompleteTimeout() { return terminal_gate_.TryComplete(); }

    private:
        std::atomic<bool> success_;
        TerminalCallbackGate terminal_gate_;
    };

    auto callback = std::make_shared<CallbackImpl>();
    V2TIM_LOG(kInfo, "[ffi] signaling_invite: status=dispatch timeout={}", timeout);

    V2TIMString invite_id = manager_impl->RunOnEventThread<V2TIMString>([signaling_mgr, invitee_str, data_str,
                                                                         online_user_only, offline_push, timeout,
                                                                         callback]() -> V2TIMString {
        return signaling_mgr->Invite(invitee_str, data_str, online_user_only != 0, offline_push, timeout, callback.get());
    });

    int result_length = (int)invite_id.Length();
    if (callback->terminal_attempt_count() == 0 && callback->TryCompleteTimeout()) {
        V2TIM_LOG(kError, "[ffi] signaling_invite: callback status=no_terminal timeout={} result_length={}",
                  timeout, result_length);
    }

    bool callback_succeeded = callback->success();
    V2TIM_LOG(kInfo, "[ffi] signaling_invite: status=returned timeout={} result_length={} callback_succeeded={}",
              timeout, result_length, callback_succeeded ? 1 : 0);

    if (result_length > 0 && callback_succeeded) {
        int len = std::min(result_length, out_invite_id_len - 1);
        memcpy(out_invite_id, invite_id.CString(), len);
        out_invite_id[len] = '\0';
        V2TIM_LOG(kInfo, "[ffi] signaling_invite: status=success timeout={} result_length={} copied_length={}",
                  timeout, result_length, len);
        return 1;
    } else {
        V2TIM_LOG(kError, "[ffi] signaling_invite: status=failure timeout={} result_length={} callback_succeeded={}",
                  timeout, result_length, callback_succeeded ? 1 : 0);
    }
    return 0;
}

int tim2tox_ffi_signaling_invite_in_group(const char* group_id, const char* invitee_list, const char* data, int online_user_only, int timeout, char* out_invite_id, int out_invite_id_len) {
    if (!IsCurrentInstanceInited() || !group_id || !invitee_list || !out_invite_id || out_invite_id_len < 1) return 0;
    
    auto* signaling_mgr = GetCurrentInstance()->GetSignalingManager();
    if (!signaling_mgr) return 0;
    
    V2TIMString group_id_str(group_id);
    V2TIMString data_str(data ? data : "");
    
    // Parse comma-separated invitee list
    V2TIMStringVector invitee_vec;
    std::string invitee_str(invitee_list);
    size_t pos = 0;
    while (pos < invitee_str.length()) {
        size_t comma = invitee_str.find(',', pos);
        if (comma == std::string::npos) comma = invitee_str.length();
        std::string user_id = invitee_str.substr(pos, comma - pos);
        if (!user_id.empty()) {
            invitee_vec.PushBack(V2TIMString(user_id.c_str()));
        }
        pos = comma + 1;
    }
    
    class CallbackImpl : public V2TIMCallback {
    public:
        bool success = false;
        void OnSuccess() override { success = true; }
        void OnError(int code, const V2TIMString& desc) override { success = false; }
    } callback;
    
    V2TIMString invite_id = signaling_mgr->InviteInGroup(group_id_str, invitee_vec, data_str, online_user_only != 0, timeout, &callback);
    
    if (invite_id.Length() > 0 && callback.success) {
        int len = std::min((int)invite_id.Length(), out_invite_id_len - 1);
        memcpy(out_invite_id, invite_id.CString(), len);
        out_invite_id[len] = '\0';
        return 1;
    }
    return 0;
}

int tim2tox_ffi_signaling_cancel(const char* invite_id, const char* data) {
    if (!IsCurrentInstanceInited() || !invite_id) return 0;
    
    auto* signaling_mgr = GetCurrentInstance()->GetSignalingManager();
    if (!signaling_mgr) return 0;
    
    V2TIMString invite_id_str(invite_id);
    V2TIMString data_str(data ? data : "");
    
    class CallbackImpl : public V2TIMCallback {
    public:
        bool success = false;
        void OnSuccess() override { success = true; }
        void OnError(int code, const V2TIMString& desc) override { success = false; }
    } callback;
    
    signaling_mgr->Cancel(invite_id_str, data_str, &callback);
    return callback.success ? 1 : 0;
}

int tim2tox_ffi_signaling_accept(const char* invite_id, const char* data) {
    if (!IsCurrentInstanceInited() || !invite_id) return 0;
    
    auto* signaling_mgr = GetCurrentInstance()->GetSignalingManager();
    if (!signaling_mgr) return 0;
    
    V2TIMString invite_id_str(invite_id);
    V2TIMString data_str(data ? data : "");
    
    class CallbackImpl : public V2TIMCallback {
    public:
        bool success = false;
        void OnSuccess() override { success = true; }
        void OnError(int code, const V2TIMString& desc) override { success = false; }
    } callback;
    
    signaling_mgr->Accept(invite_id_str, data_str, &callback);
    return callback.success ? 1 : 0;
}

int tim2tox_ffi_signaling_reject(const char* invite_id, const char* data) {
    if (!IsCurrentInstanceInited() || !invite_id) return 0;
    
    auto* signaling_mgr = GetCurrentInstance()->GetSignalingManager();
    if (!signaling_mgr) return 0;
    
    V2TIMString invite_id_str(invite_id);
    V2TIMString data_str(data ? data : "");
    
    class CallbackImpl : public V2TIMCallback {
    public:
        bool success = false;
        void OnSuccess() override { success = true; }
        void OnError(int code, const V2TIMString& desc) override { success = false; }
    } callback;
    
    signaling_mgr->Reject(invite_id_str, data_str, &callback);
    return callback.success ? 1 : 0;
}

// ============================================================================
// Audio/Video (ToxAV) Implementation
// ============================================================================

// Availability probe — see tim2tox_ffi.h. Defined outside the BUILD_TOXAV
// guard so the symbol exists (and answers honestly) in both real and stub
// builds.
int tim2tox_ffi_av_is_available(void) {
#ifdef BUILD_TOXAV
    return 1;
#else
    return 0;
#endif
}

#ifdef BUILD_TOXAV
// Marker symbol exported ONLY when a real ToxAV backend is compiled in.
// Static packaging checks (nm/llvm-nm on cross-compiled artifacts that cannot
// be executed on the build host) grep for this symbol to prove the artifact
// is not a stub build. Runtime callers should use tim2tox_ffi_av_is_available.
extern "C" int tim2tox_ffi_av_backend_toxav(void) { return 1; }
#endif

#ifdef BUILD_TOXAV

extern "C++" {
namespace {
    // AV callback storage per instance
    struct AVCallbacks {
        tim2tox_av_call_callback_t on_call = nullptr;
        tim2tox_av_call_state_callback_t on_call_state = nullptr;
        tim2tox_av_audio_receive_callback_t on_audio_receive = nullptr;
        tim2tox_av_video_receive_callback_t on_video_receive = nullptr;
        tim2tox_av_audio_bitrate_callback_t on_audio_bitrate = nullptr;
        tim2tox_av_video_bitrate_callback_t on_video_bitrate = nullptr;
        tim2tox_av_conference_audio_receive_callback_t on_conference_audio_receive = nullptr;
        void* on_call_user_data = nullptr;
        void* on_call_state_user_data = nullptr;
        void* on_audio_receive_user_data = nullptr;
        void* on_video_receive_user_data = nullptr;
        void* on_audio_bitrate_user_data = nullptr;
        void* on_video_bitrate_user_data = nullptr;
        void* on_conference_audio_receive_user_data = nullptr;
    };
    
    // Map instance ID to callbacks (for multi-instance support)
    std::unordered_map<int64_t, AVCallbacks> g_instance_av_callbacks;
    std::mutex g_av_callbacks_mutex;
    
    // Track which instances have initialized ToxAV
    std::unordered_set<int64_t> g_av_initialized_instances;

    struct PendingAVBitrateEvent {
        bool is_video;
        uint32_t friend_number;
        uint32_t bit_rate;
    };

    std::unordered_map<int64_t, std::queue<PendingAVBitrateEvent>> g_pending_av_bitrate_events;
    std::mutex g_av_bitrate_events_mutex;
    
    static AVCallbacks* GetCallbacksForInstance(int64_t instance_id) {
        if (instance_id == 0) instance_id = GetCurrentInstanceId();
        auto it = g_instance_av_callbacks.find(instance_id);
        if (it == g_instance_av_callbacks.end()) {
            g_instance_av_callbacks[instance_id] = AVCallbacks();
            it = g_instance_av_callbacks.find(instance_id);
        }
        return &it->second;
    }
    // Helper to get callbacks for current instance
    AVCallbacks* GetCurrentInstanceCallbacks() {
        int64_t instance_id = GetCurrentInstanceId();
        return GetCallbacksForInstance(instance_id);
    }

    void EnqueueAVBitrateEvent(int64_t instance_id, bool is_video, uint32_t friend_number, uint32_t bit_rate) {
        std::lock_guard<std::mutex> lock(g_av_bitrate_events_mutex);
        g_pending_av_bitrate_events[instance_id].push(PendingAVBitrateEvent{is_video, friend_number, bit_rate});
    }

    std::vector<PendingAVBitrateEvent> TakePendingAVBitrateEvents(int64_t instance_id) {
        std::vector<PendingAVBitrateEvent> events;
        std::lock_guard<std::mutex> lock(g_av_bitrate_events_mutex);
        auto it = g_pending_av_bitrate_events.find(instance_id);
        if (it == g_pending_av_bitrate_events.end()) return events;

        while (!it->second.empty()) {
            events.push_back(it->second.front());
            it->second.pop();
        }
        g_pending_av_bitrate_events.erase(it);
        return events;
    }

    void ClearPendingAVBitrateEvents(int64_t instance_id) {
        std::lock_guard<std::mutex> lock(g_av_bitrate_events_mutex);
        g_pending_av_bitrate_events.erase(instance_id);
    }

    void DrainAVBitrateEvents(int64_t instance_id) {
        std::vector<PendingAVBitrateEvent> events = TakePendingAVBitrateEvents(instance_id);
        for (const PendingAVBitrateEvent& event : events) {
            if (event.is_video) {
                tim2tox_av_video_bitrate_callback_t video_callback = nullptr;
                void* video_user_data = nullptr;
                {
                    std::lock_guard<std::mutex> lock(g_av_callbacks_mutex);
                    auto callbacks_it = g_instance_av_callbacks.find(instance_id);
                    if (callbacks_it != g_instance_av_callbacks.end() && callbacks_it->second.on_video_bitrate) {
                        video_callback = callbacks_it->second.on_video_bitrate;
                        video_user_data = callbacks_it->second.on_video_bitrate_user_data;
                    }
                }
                if (video_callback) {
                    video_callback(event.friend_number, event.bit_rate, video_user_data);
                }
            } else {
                tim2tox_av_audio_bitrate_callback_t audio_callback = nullptr;
                void* audio_user_data = nullptr;
                {
                    std::lock_guard<std::mutex> lock(g_av_callbacks_mutex);
                    auto callbacks_it = g_instance_av_callbacks.find(instance_id);
                    if (callbacks_it != g_instance_av_callbacks.end() && callbacks_it->second.on_audio_bitrate) {
                        audio_callback = callbacks_it->second.on_audio_bitrate;
                        audio_user_data = callbacks_it->second.on_audio_bitrate_user_data;
                    }
                }
                if (audio_callback) {
                    audio_callback(event.friend_number, event.bit_rate, audio_user_data);
                }
            }
        }
    }

}
}

int tim2tox_ffi_av_initialize(int64_t instance_id) {
    int64_t id = (instance_id == 0) ? GetCurrentInstanceId() : instance_id;
    V2TIM_LOG(kInfo, "[ffi] tim2tox_ffi_av_initialize() called, instance_id={}, inited={}", (long long)id, IsInstanceInited(id) ? 1 : 0);
    bool inited = IsInstanceInited(id);
    V2TIM_LOG(kInfo, "[ffi] tim2tox_ffi_av_initialize() IsCurrentInstanceInited() returned {}", inited ? 1 : 0);
    if (!inited) {
        V2TIM_LOG(kError, "[ffi] tim2tox_ffi_av_initialize() failed: instance not inited");
        return 0;
    }
    if (instance_id == 0) instance_id = GetCurrentInstanceId();
    V2TIM_LOG(kInfo, "[ffi] tim2tox_ffi_av_initialize() instance_id={}", (long long)instance_id);
    
    {
        std::lock_guard<std::mutex> lock(g_av_callbacks_mutex);
        if (g_av_initialized_instances.find(instance_id) != g_av_initialized_instances.end()) {
            V2TIM_LOG(kInfo, "[ffi] tim2tox_ffi_av_initialize() instance {} already initialized, returning 1", (long long)instance_id);
            return 1;
        }
    }
    
    try {
        V2TIM_LOG(kInfo, "[ffi] tim2tox_ffi_av_initialize() initializing ToxAVManager for instance {}", (long long)instance_id);
        
        V2TIMManagerImpl* manager_impl = GetInstanceFromId(instance_id);
        if (!manager_impl) {
            V2TIM_LOG(kError, "[ffi] tim2tox_ffi_av_initialize() GetInstanceFromId() returned null");
            return 0;
        }
        
        // Get per-instance ToxAVManager (may create ToxAVManager on first access)
        ToxAVManager* av_mgr = manager_impl->GetToxAVManager();
        if (!av_mgr) {
            V2TIM_LOG(kError, "[ffi] tim2tox_ffi_av_initialize() GetToxAVManager() returned null");
            return 0;
        }
        
        // Pass manager_impl so ToxAVManager does not call GetCurrentInstance() again (avoids multi-instance race/segfault)
        av_mgr->initialize(manager_impl);
        
        // Set up callbacks (capture instance_id for routing)
        int64_t captured_instance_id = instance_id;
        av_mgr->setCallCallback([captured_instance_id](uint32_t friend_number, bool audio_enabled, bool video_enabled) {
            tim2tox_av_call_callback_t call_callback = nullptr;
            void* call_user_data = nullptr;
            {
                std::lock_guard<std::mutex> lock(g_av_callbacks_mutex);
                auto callbacks_it = g_instance_av_callbacks.find(captured_instance_id);
                if (callbacks_it != g_instance_av_callbacks.end() && callbacks_it->second.on_call) {
                    call_callback = callbacks_it->second.on_call;
                    call_user_data = callbacks_it->second.on_call_user_data;
                }
            }
            if (call_callback) {
                call_callback(friend_number, audio_enabled ? 1 : 0, video_enabled ? 1 : 0, call_user_data);
            } else {
                V2TIM_LOG(kInfo, "[ffi] ToxAV on_call callback: instance_id={}, friend_number={}, audio={}, video={} (posting to Dart)",
                          (long long)captured_instance_id, friend_number, audio_enabled ? 1 : 0, video_enabled ? 1 : 0);
                std::map<std::string, std::string> fields;
                fields["friend_number"] = std::to_string(friend_number);
                fields["audio_enabled"] = audio_enabled ? "1" : "0";
                fields["video_enabled"] = video_enabled ? "1" : "0";
                std::string json_msg = BuildGlobalCallbackJson(GlobalCallbackType::ToxAVCall, fields, "", captured_instance_id);
                SendCallbackToDart("globalCallback", json_msg, nullptr);
            }
        });
        
        av_mgr->setCallStateCallback([captured_instance_id](uint32_t friend_number, uint32_t state) {
            tim2tox_av_call_state_callback_t call_state_callback = nullptr;
            void* call_state_user_data = nullptr;
            {
                std::lock_guard<std::mutex> lock(g_av_callbacks_mutex);
                auto callbacks_it = g_instance_av_callbacks.find(captured_instance_id);
                if (callbacks_it != g_instance_av_callbacks.end() && callbacks_it->second.on_call_state) {
                    call_state_callback = callbacks_it->second.on_call_state;
                    call_state_user_data = callbacks_it->second.on_call_state_user_data;
                }
            }
            if (call_state_callback) {
                call_state_callback(friend_number, state, call_state_user_data);
            } else {
                V2TIM_LOG(kInfo, "[ffi] ToxAV on_call_state callback: instance_id={}, friend_number={}, state={} (posting to Dart)",
                          (long long)captured_instance_id, friend_number, state);
                std::map<std::string, std::string> fields;
                fields["friend_number"] = std::to_string(friend_number);
                fields["state"] = std::to_string(state);
                std::string json_msg = BuildGlobalCallbackJson(GlobalCallbackType::ToxAVCallState, fields, "", captured_instance_id);
                SendCallbackToDart("globalCallback", json_msg, nullptr);
            }
        });
        
        av_mgr->setAudioReceiveFrameCallback([captured_instance_id](uint32_t friend_number, const int16_t* pcm, size_t sample_count, uint8_t channels, uint32_t sampling_rate) {
            tim2tox_av_audio_receive_callback_t audio_receive_callback = nullptr;
            void* audio_receive_user_data = nullptr;
            {
                std::lock_guard<std::mutex> lock(g_av_callbacks_mutex);
                auto it = g_instance_av_callbacks.find(captured_instance_id);
                if (it != g_instance_av_callbacks.end() && it->second.on_audio_receive) {
                    audio_receive_callback = it->second.on_audio_receive;
                    audio_receive_user_data = it->second.on_audio_receive_user_data;
                }
            }
            if (audio_receive_callback) {
                audio_receive_callback(friend_number, pcm, sample_count, channels, sampling_rate, audio_receive_user_data);
            }
        });

        manager_impl->SetAVConferenceAudioCallback(
            [captured_instance_id](const char* group_id,
                                   uint32_t conference_number,
                                   uint32_t peer_number, const int16_t* pcm,
                                   size_t sample_count, uint8_t channels,
                                   uint32_t sampling_rate) {
                tim2tox_av_conference_audio_receive_callback_t callback = nullptr;
                void* user_data = nullptr;
                {
                    std::lock_guard<std::mutex> lock(g_av_callbacks_mutex);
                    const auto it = g_instance_av_callbacks.find(captured_instance_id);
                    if (it != g_instance_av_callbacks.end()) {
                        callback = it->second.on_conference_audio_receive;
                        user_data = it->second.on_conference_audio_receive_user_data;
                    }
                }
                if (callback != nullptr) {
                    callback(group_id, conference_number, peer_number, pcm,
                             sample_count, channels, sampling_rate, user_data);
                }
            });
        
        av_mgr->setVideoReceiveFrameCallback([captured_instance_id](uint32_t friend_number, uint16_t width, uint16_t height, const uint8_t* y, const uint8_t* u, const uint8_t* v) {
            tim2tox_av_video_receive_callback_t video_receive_callback = nullptr;
            void* video_receive_user_data = nullptr;
            {
                std::lock_guard<std::mutex> lock(g_av_callbacks_mutex);
                auto it = g_instance_av_callbacks.find(captured_instance_id);
                if (it != g_instance_av_callbacks.end() && it->second.on_video_receive) {
                    video_receive_callback = it->second.on_video_receive;
                    video_receive_user_data = it->second.on_video_receive_user_data;
                }
            }
            if (video_receive_callback) {
                video_receive_callback(friend_number, width, height, y, u, v, video_receive_user_data);
            }
        });

        av_mgr->setAudioBitrateCallback([captured_instance_id](uint32_t friend_number, uint32_t audio_bit_rate) {
            EnqueueAVBitrateEvent(captured_instance_id, false, friend_number, audio_bit_rate);
        });

        av_mgr->setVideoBitrateCallback([captured_instance_id](uint32_t friend_number, uint32_t video_bit_rate) {
            EnqueueAVBitrateEvent(captured_instance_id, true, friend_number, video_bit_rate);
        });

        {
            std::lock_guard<std::mutex> lock(g_av_callbacks_mutex);
            g_av_initialized_instances.insert(instance_id);
        }
        V2TIM_LOG(kInfo, "[ffi] tim2tox_ffi_av_initialize() succeeded");
        return 1;
    } catch (const std::exception&) {
        V2TIM_LOG(kError, "[ffi] tim2tox_ffi_av_initialize() exception");
        return 0;
    } catch (...) {
        V2TIM_LOG(kError, "[ffi] tim2tox_ffi_av_initialize() unknown exception");
        return 0;
    }
}

void tim2tox_ffi_av_shutdown(int64_t instance_id) {
    V2TIM_LOG(kInfo, "[ffi] tim2tox_ffi_av_shutdown() called");
    if (instance_id == 0) instance_id = GetCurrentInstanceId();
    V2TIM_LOG(kInfo, "[ffi] tim2tox_ffi_av_shutdown() instance_id={}", (long long)instance_id);
    ClearPendingAVBitrateEvents(instance_id);

    V2TIMManagerImpl* manager_impl = GetInstanceFromId(instance_id);
    if (manager_impl) {
        manager_impl->ClearAVConferenceAudioCallback();
    }

    {
        std::lock_guard<std::mutex> lock(g_av_callbacks_mutex);
        if (g_av_initialized_instances.find(instance_id) == g_av_initialized_instances.end()) {
            V2TIM_LOG(kInfo, "[ffi] tim2tox_ffi_av_shutdown() instance {} not initialized, skipping", (long long)instance_id);
            g_instance_av_callbacks.erase(instance_id);
            return;
        }
    }
    
    if (manager_impl) {
        ToxAVManager* av_mgr = manager_impl->GetToxAVManager();
        if (av_mgr) {
            av_mgr->shutdown();
        }
    }
    ClearPendingAVBitrateEvents(instance_id);
    
    {
        std::lock_guard<std::mutex> lock(g_av_callbacks_mutex);
        g_av_initialized_instances.erase(instance_id);
        g_instance_av_callbacks.erase(instance_id);
    }
    
    V2TIM_LOG(kInfo, "[ffi] tim2tox_ffi_av_shutdown() completed for instance {}", (long long)instance_id);
}

void tim2tox_ffi_av_iterate(int64_t instance_id) {
    if (instance_id == 0) instance_id = GetCurrentInstanceId();
    {
        std::lock_guard<std::mutex> lock(g_av_callbacks_mutex);
        if (g_av_initialized_instances.find(instance_id) == g_av_initialized_instances.end()) {
            return;
        }
    }
    
    V2TIMManagerImpl* manager_impl = GetInstanceFromId(instance_id);
    if (manager_impl) {
        ToxAVManager* av_mgr = manager_impl->GetToxAVManager();
        if (av_mgr) {
            av_mgr->iterate();
            manager_impl->DrainPendingAVConferenceAudioFrames();
            DrainAVBitrateEvents(instance_id);
        }
    }
}

int tim2tox_ffi_av_start_call(int64_t instance_id, uint32_t friend_number, uint32_t audio_bit_rate, uint32_t video_bit_rate) {
    V2TIM_LOG(kInfo, "[ffi] tim2tox_ffi_av_start_call() called: friend_number={}, audio_bit_rate={}, video_bit_rate={}",
              friend_number, audio_bit_rate, video_bit_rate);
    if (instance_id == 0) instance_id = GetCurrentInstanceId();
    {
        std::lock_guard<std::mutex> lock(g_av_callbacks_mutex);
        if (g_av_initialized_instances.find(instance_id) == g_av_initialized_instances.end()) {
            V2TIM_LOG(kError, "[ffi] tim2tox_ffi_av_start_call() failed: ToxAV not initialized for instance {}", (long long)instance_id);
            return 0;
        }
    }
    
    V2TIMManagerImpl* manager_impl = GetInstanceFromId(instance_id);
    if (!manager_impl) {
        V2TIM_LOG(kError, "[ffi] tim2tox_ffi_av_start_call() GetCurrentInstance() returned null");
        return 0;
    }

    ToxAVManager* av_mgr = manager_impl->GetToxAVManager();
    if (!av_mgr) {
        V2TIM_LOG(kError, "[ffi] tim2tox_ffi_av_start_call() GetToxAVManager() returned null");
        return 0;
    }

    int result = av_mgr->startCall(friend_number, audio_bit_rate, video_bit_rate) ? 1 : 0;
    V2TIM_LOG(kInfo, "[ffi] tim2tox_ffi_av_start_call() result: {}", result);
    return result;
}

int tim2tox_ffi_av_answer_call(int64_t instance_id, uint32_t friend_number, uint32_t audio_bit_rate, uint32_t video_bit_rate) {
    V2TIM_LOG(kInfo, "[ffi] tim2tox_ffi_av_answer_call() called: friend_number={}, audio_bit_rate={}, video_bit_rate={}",
              friend_number, audio_bit_rate, video_bit_rate);
    if (instance_id == 0) instance_id = GetCurrentInstanceId();
    {
        std::lock_guard<std::mutex> lock(g_av_callbacks_mutex);
        if (g_av_initialized_instances.find(instance_id) == g_av_initialized_instances.end()) {
            V2TIM_LOG(kError, "[ffi] tim2tox_ffi_av_answer_call() failed: ToxAV not initialized for instance {}", (long long)instance_id);
            return 0;
        }
    }
    
    V2TIMManagerImpl* manager_impl = GetInstanceFromId(instance_id);
    if (!manager_impl) {
        V2TIM_LOG(kError, "[ffi] tim2tox_ffi_av_answer_call() GetCurrentInstance() returned null");
        return 0;
    }

    ToxAVManager* av_mgr = manager_impl->GetToxAVManager();
    if (!av_mgr) {
        V2TIM_LOG(kError, "[ffi] tim2tox_ffi_av_answer_call() GetToxAVManager() returned null");
        return 0;
    }

    int result = av_mgr->answerCall(friend_number, audio_bit_rate, video_bit_rate) ? 1 : 0;
    V2TIM_LOG(kInfo, "[ffi] tim2tox_ffi_av_answer_call() result: {}", result);
    return result;
}

int tim2tox_ffi_av_end_call(int64_t instance_id, uint32_t friend_number) {
    V2TIM_LOG(kInfo, "[ffi] tim2tox_ffi_av_end_call() called: friend_number={}", friend_number);
    if (instance_id == 0) instance_id = GetCurrentInstanceId();
    {
        std::lock_guard<std::mutex> lock(g_av_callbacks_mutex);
        if (g_av_initialized_instances.find(instance_id) == g_av_initialized_instances.end()) {
            V2TIM_LOG(kError, "[ffi] tim2tox_ffi_av_end_call() failed: ToxAV not initialized for instance {}", (long long)instance_id);
            return 0;
        }
    }
    
    V2TIMManagerImpl* manager_impl = GetInstanceFromId(instance_id);
    if (!manager_impl) {
        V2TIM_LOG(kError, "[ffi] tim2tox_ffi_av_end_call() GetCurrentInstance() returned null");
        return 0;
    }

    ToxAVManager* av_mgr = manager_impl->GetToxAVManager();
    if (!av_mgr) {
        V2TIM_LOG(kError, "[ffi] tim2tox_ffi_av_end_call() GetToxAVManager() returned null");
        return 0;
    }

    int result = av_mgr->endCall(friend_number) ? 1 : 0;
    V2TIM_LOG(kInfo, "[ffi] tim2tox_ffi_av_end_call() result: {}", result);
    return result;
}

int tim2tox_ffi_av_mute_audio(int64_t instance_id, uint32_t friend_number, int mute) {
    if (instance_id == 0) instance_id = GetCurrentInstanceId();
    {
        std::lock_guard<std::mutex> lock(g_av_callbacks_mutex);
        if (g_av_initialized_instances.find(instance_id) == g_av_initialized_instances.end()) {
            return 0;
        }
    }
    
    V2TIMManagerImpl* manager_impl = GetInstanceFromId(instance_id);
    if (!manager_impl) return 0;
    ToxAVManager* av_mgr = manager_impl->GetToxAVManager();
    if (!av_mgr) return 0;
    return av_mgr->muteAudio(friend_number, mute != 0) ? 1 : 0;
}

int tim2tox_ffi_av_mute_video(int64_t instance_id, uint32_t friend_number, int hide) {
    if (instance_id == 0) instance_id = GetCurrentInstanceId();
    {
        std::lock_guard<std::mutex> lock(g_av_callbacks_mutex);
        if (g_av_initialized_instances.find(instance_id) == g_av_initialized_instances.end()) {
            return 0;
        }
    }
    
    V2TIMManagerImpl* manager_impl = GetInstanceFromId(instance_id);
    if (!manager_impl) return 0;
    ToxAVManager* av_mgr = manager_impl->GetToxAVManager();
    if (!av_mgr) return 0;
    return av_mgr->muteVideo(friend_number, hide != 0) ? 1 : 0;
}

int tim2tox_ffi_av_send_audio_frame(int64_t instance_id, uint32_t friend_number, const int16_t* pcm, size_t sample_count, uint8_t channels, uint32_t sampling_rate) {
    if (!pcm) return 0;
    if (instance_id == 0) instance_id = GetCurrentInstanceId();
    {
        std::lock_guard<std::mutex> lock(g_av_callbacks_mutex);
        if (g_av_initialized_instances.find(instance_id) == g_av_initialized_instances.end()) {
            return 0;
        }
    }
    
    V2TIMManagerImpl* manager_impl = GetInstanceFromId(instance_id);
    if (!manager_impl) return 0;
    ToxAVManager* av_mgr = manager_impl->GetToxAVManager();
    if (!av_mgr) return 0;
    return av_mgr->sendAudioFrame(friend_number, pcm, sample_count, channels, sampling_rate) ? 1 : 0;
}

int tim2tox_ffi_av_send_video_frame(int64_t instance_id, uint32_t friend_number, uint16_t width, uint16_t height,
                                     const uint8_t* y, const uint8_t* u, const uint8_t* v,
                                     int32_t y_stride, int32_t u_stride, int32_t v_stride) {
    if (!y || !u || !v) return 0;
    if (instance_id == 0) instance_id = GetCurrentInstanceId();
    {
        std::lock_guard<std::mutex> lock(g_av_callbacks_mutex);
        if (g_av_initialized_instances.find(instance_id) == g_av_initialized_instances.end()) {
            return 0;
        }
    }
    
    V2TIMManagerImpl* manager_impl = GetInstanceFromId(instance_id);
    if (!manager_impl) return 0;
    ToxAVManager* av_mgr = manager_impl->GetToxAVManager();
    if (!av_mgr) return 0;

    // toxav_video_send_frame expects TIGHTLY PACKED planes with FLOOR chroma
    // dimensions — Y is width*height, U/V are (width/2)*(height/2) (see
    // toxav.h + toxav/video.c, both use integer division). This API accepts
    // arbitrary strides, but ToxAVManager::sendVideoFrame drops them —
    // passing strided planes through would silently corrupt the encoded
    // frame. Compact into temporary buffers when any stride differs from the
    // packed layout. A stride <= 0 means "this plane is already packed" by
    // convention (the effective stride is the packed row width).
    const int32_t packed_y = static_cast<int32_t>(width);
    const int32_t packed_uv = static_cast<int32_t>(width / 2);
    const uint16_t chroma_h = static_cast<uint16_t>(height / 2);
    const int32_t eff_y_stride = y_stride <= 0 ? packed_y : y_stride;
    const int32_t eff_u_stride = u_stride <= 0 ? packed_uv : u_stride;
    const int32_t eff_v_stride = v_stride <= 0 ? packed_uv : v_stride;
    if (eff_y_stride == packed_y && eff_u_stride == packed_uv &&
        eff_v_stride == packed_uv) {
        return av_mgr->sendVideoFrame(friend_number, width, height, y, u, v) ? 1 : 0;
    }
    if (eff_y_stride < packed_y || eff_u_stride < packed_uv ||
        eff_v_stride < packed_uv) {
        V2TIM_LOG(kError, "[ffi] av_send_video_frame: stride smaller than plane width (y={} u={} v={}, width={})",
                  eff_y_stride, eff_u_stride, eff_v_stride, width);
        return 0;
    }
    if (packed_uv == 0 || chroma_h == 0) {
        if (eff_y_stride == packed_y) {
            return av_mgr->sendVideoFrame(friend_number, width, height, y, u, v) ? 1 : 0;
        }
        std::vector<uint8_t> y_buf(static_cast<size_t>(packed_y) * height);
        for (uint16_t row = 0; row < height; ++row) {
            memcpy(y_buf.data() + static_cast<size_t>(row) * packed_y,
                   y + static_cast<size_t>(row) * eff_y_stride, packed_y);
        }
        return av_mgr->sendVideoFrame(friend_number, width, height,
                                      y_buf.data(), u, v) ? 1 : 0;
    }
    std::vector<uint8_t> y_buf(static_cast<size_t>(packed_y) * height);
    std::vector<uint8_t> u_buf(static_cast<size_t>(packed_uv) * chroma_h);
    std::vector<uint8_t> v_buf(static_cast<size_t>(packed_uv) * chroma_h);
    for (uint16_t row = 0; row < height; ++row) {
        memcpy(y_buf.data() + static_cast<size_t>(row) * packed_y,
               y + static_cast<size_t>(row) * eff_y_stride, packed_y);
    }
    for (uint16_t row = 0; row < chroma_h; ++row) {
        memcpy(u_buf.data() + static_cast<size_t>(row) * packed_uv,
               u + static_cast<size_t>(row) * eff_u_stride, packed_uv);
        memcpy(v_buf.data() + static_cast<size_t>(row) * packed_uv,
               v + static_cast<size_t>(row) * eff_v_stride, packed_uv);
    }
    return av_mgr->sendVideoFrame(friend_number, width, height,
                                  y_buf.data(), u_buf.data(), v_buf.data()) ? 1 : 0;
}

int tim2tox_ffi_av_set_audio_bit_rate(int64_t instance_id, uint32_t friend_number, uint32_t audio_bit_rate) {
    if (instance_id == 0) instance_id = GetCurrentInstanceId();
    {
        std::lock_guard<std::mutex> lock(g_av_callbacks_mutex);
        if (g_av_initialized_instances.find(instance_id) == g_av_initialized_instances.end()) {
            return 0;
        }
    }
    
    V2TIMManagerImpl* manager_impl = GetInstanceFromId(instance_id);
    if (!manager_impl) return 0;
    ToxAVManager* av_mgr = manager_impl->GetToxAVManager();
    if (!av_mgr) return 0;
    return av_mgr->setAudioBitRate(friend_number, audio_bit_rate) ? 1 : 0;
}

int tim2tox_ffi_av_set_video_bit_rate(int64_t instance_id, uint32_t friend_number, uint32_t video_bit_rate) {
    if (instance_id == 0) instance_id = GetCurrentInstanceId();
    {
        std::lock_guard<std::mutex> lock(g_av_callbacks_mutex);
        if (g_av_initialized_instances.find(instance_id) == g_av_initialized_instances.end()) {
            return 0;
        }
    }
    
    V2TIMManagerImpl* manager_impl = GetInstanceFromId(instance_id);
    if (!manager_impl) return 0;
    ToxAVManager* av_mgr = manager_impl->GetToxAVManager();
    if (!av_mgr) return 0;
    return av_mgr->setVideoBitRate(friend_number, video_bit_rate) ? 1 : 0;
}

void tim2tox_ffi_av_set_call_callback(int64_t instance_id, tim2tox_av_call_callback_t callback, void* user_data) {
    if (instance_id == 0) instance_id = GetCurrentInstanceId();
    std::lock_guard<std::mutex> lock(g_av_callbacks_mutex);
    AVCallbacks* callbacks = GetCallbacksForInstance(instance_id);
    callbacks->on_call = callback;
    callbacks->on_call_user_data = user_data;
    V2TIM_LOG(kInfo, "[ffi] tim2tox_ffi_av_set_call_callback() set for instance {}", (long long)instance_id);
}

void tim2tox_ffi_av_set_call_state_callback(int64_t instance_id, tim2tox_av_call_state_callback_t callback, void* user_data) {
    if (instance_id == 0) instance_id = GetCurrentInstanceId();
    std::lock_guard<std::mutex> lock(g_av_callbacks_mutex);
    AVCallbacks* callbacks = GetCallbacksForInstance(instance_id);
    callbacks->on_call_state = callback;
    callbacks->on_call_state_user_data = user_data;
    V2TIM_LOG(kInfo, "[ffi] tim2tox_ffi_av_set_call_state_callback() set for instance {}", (long long)instance_id);
}

void tim2tox_ffi_av_set_audio_receive_callback(int64_t instance_id, tim2tox_av_audio_receive_callback_t callback, void* user_data) {
    if (instance_id == 0) instance_id = GetCurrentInstanceId();
    std::lock_guard<std::mutex> lock(g_av_callbacks_mutex);
    AVCallbacks* callbacks = GetCallbacksForInstance(instance_id);
    callbacks->on_audio_receive = callback;
    callbacks->on_audio_receive_user_data = user_data;
    V2TIM_LOG(kInfo, "[ffi] tim2tox_ffi_av_set_audio_receive_callback() set for instance {}", (long long)instance_id);
}

void tim2tox_ffi_av_set_video_receive_callback(int64_t instance_id, tim2tox_av_video_receive_callback_t callback, void* user_data) {
    if (instance_id == 0) instance_id = GetCurrentInstanceId();
    std::lock_guard<std::mutex> lock(g_av_callbacks_mutex);
    AVCallbacks* callbacks = GetCallbacksForInstance(instance_id);
    callbacks->on_video_receive = callback;
    callbacks->on_video_receive_user_data = user_data;
    V2TIM_LOG(kInfo, "[ffi] tim2tox_ffi_av_set_video_receive_callback() set for instance {}", (long long)instance_id);
}

void tim2tox_ffi_av_set_audio_bitrate_callback(int64_t instance_id, tim2tox_av_audio_bitrate_callback_t callback, void* user_data) {
    if (instance_id == 0) instance_id = GetCurrentInstanceId();
    std::lock_guard<std::mutex> lock(g_av_callbacks_mutex);
    AVCallbacks* callbacks = GetCallbacksForInstance(instance_id);
    callbacks->on_audio_bitrate = callback;
    callbacks->on_audio_bitrate_user_data = user_data;
    V2TIM_LOG(kInfo, "[ffi] tim2tox_ffi_av_set_audio_bitrate_callback() set for instance {}", (long long)instance_id);
}

void tim2tox_ffi_av_set_video_bitrate_callback(int64_t instance_id, tim2tox_av_video_bitrate_callback_t callback, void* user_data) {
    if (instance_id == 0) instance_id = GetCurrentInstanceId();
    std::lock_guard<std::mutex> lock(g_av_callbacks_mutex);
    AVCallbacks* callbacks = GetCallbacksForInstance(instance_id);
    callbacks->on_video_bitrate = callback;
    callbacks->on_video_bitrate_user_data = user_data;
    V2TIM_LOG(kInfo, "[ffi] tim2tox_ffi_av_set_video_bitrate_callback() set for instance {}", (long long)instance_id);
}

void tim2tox_ffi_av_conference_set_audio_receive_callback(
    int64_t instance_id,
    tim2tox_av_conference_audio_receive_callback_t callback,
    void* user_data) {
    if (instance_id == 0) instance_id = GetCurrentInstanceId();
    std::lock_guard<std::mutex> lock(g_av_callbacks_mutex);
    AVCallbacks* callbacks = GetCallbacksForInstance(instance_id);
    callbacks->on_conference_audio_receive = callback;
    callbacks->on_conference_audio_receive_user_data = user_data;
}

void tim2tox_ffi_av_conference_clear_pending_audio(int64_t instance_id) {
    V2TIMManagerImpl* manager = GetExactInstanceFromId(instance_id);
    if (!manager)
        return;
    manager->ClearPendingAVConferenceAudioFrames();
}

static bool IsValidConferenceAudioFrame(size_t sample_count, uint8_t channels,
                                        uint32_t sampling_rate) {
    if (sample_count == 0 || sample_count > UINT32_MAX ||
        (channels != 1 && channels != 2)) {
        return false;
    }
    constexpr uint32_t kRates[] = {8000, 12000, 16000, 24000, 48000};
    for (const uint32_t rate : kRates) {
        if (sampling_rate != rate) continue;
        const uint64_t samples = sample_count;
        const uint64_t rate_u64 = rate;
        return samples * 2000 == rate_u64 * 5 ||
               samples * 1000 == rate_u64 * 5 ||
               samples * 1000 == rate_u64 * 10 ||
               samples * 1000 == rate_u64 * 20 ||
               samples * 1000 == rate_u64 * 40 ||
               samples * 1000 == rate_u64 * 60;
    }
    return false;
}

int tim2tox_ffi_av_conference_send_audio_frame(
    int64_t instance_id, const char* group_id, const int16_t* pcm,
    size_t sample_count, uint8_t channels, uint32_t sampling_rate) {
    if (instance_id == 0) instance_id = GetCurrentInstanceId();
    if (!group_id || !pcm || !IsValidConferenceAudioFrame(
                           sample_count, channels, sampling_rate)) {
        return 0;
    }
    {
        std::lock_guard<std::mutex> lock(g_av_callbacks_mutex);
        if (g_av_initialized_instances.find(instance_id) ==
            g_av_initialized_instances.end()) {
            return 0;
        }
    }
    V2TIMManagerImpl* manager = GetInstanceFromId(instance_id);
    if (!manager) return 0;
    return manager->SendAVConferenceAudioFrame(
               V2TIMString(group_id), pcm, sample_count, channels,
               sampling_rate)
               ? 1
               : 0;
}

int tim2tox_ffi_av_conference_enable(int64_t instance_id, const char* group_id) {
    if (instance_id == 0) instance_id = GetCurrentInstanceId();
    if (!group_id) return 0;
    V2TIMManagerImpl* manager = GetInstanceFromId(instance_id);
    return manager != nullptr &&
                   manager->EnableAVConferenceAudio(V2TIMString(group_id))
               ? 1
               : 0;
}

int tim2tox_ffi_av_conference_disable(int64_t instance_id, const char* group_id) {
    if (instance_id == 0) instance_id = GetCurrentInstanceId();
    if (!group_id) return 0;
    V2TIMManagerImpl* manager = GetInstanceFromId(instance_id);
    return manager != nullptr &&
                   manager->DisableAVConferenceAudio(V2TIMString(group_id))
               ? 1
               : 0;
}

int tim2tox_ffi_av_conference_is_enabled(int64_t instance_id, const char* group_id) {
    if (instance_id == 0) instance_id = GetCurrentInstanceId();
    if (!group_id) return -1;
    V2TIMManagerImpl* manager = GetInstanceFromId(instance_id);
    if (manager == nullptr) return -1;
    return manager->QueryAVConferenceAudioEnabled(V2TIMString(group_id));
}

int tim2tox_ffi_av_conference_mute(int64_t instance_id, const char* group_id,
                                   int mute) {
    if (instance_id == 0) instance_id = GetCurrentInstanceId();
    if (!group_id || (mute != 0 && mute != 1)) return 0;
    V2TIMManagerImpl* manager = GetInstanceFromId(instance_id);
    return manager != nullptr && manager->MuteAVConferenceAudio(
                                      V2TIMString(group_id), mute != 0)
               ? 1
               : 0;
}

#endif // BUILD_TOXAV

// Helper function: Get friend number by user ID
// This function is always available, not just when BUILD_TOXAV is enabled
// It's moved outside BUILD_TOXAV block because it doesn't depend on ToxAV
static uint32_t GetFriendNumberByUserIdOnManager(
    V2TIMManagerImpl* manager_impl, const char* user_id) {
    V2TIM_LOG(kInfo,
              "[ffi] get_friend_number_by_user_id: event=entry status=start has_user_id={} user_id_length={}",
              BoolMetadata(user_id != nullptr), SafeCStringLength(user_id));

    if (!user_id) {
        V2TIM_LOG(kError, "[ffi] get_friend_number_by_user_id: user_id is null");
        return UINT32_MAX;
    }

    if (!manager_impl) {
        V2TIM_LOG(kError, "[ffi] get_friend_number_by_user_id: V2TIMManagerImpl instance not available");
        return UINT32_MAX;
    }
    const auto session = manager_impl->AcquireToxSession();
    Tox* tox = session.tox();
    if (!tox) {
        V2TIM_LOG(kError, "[ffi] get_friend_number_by_user_id: Tox instance not available");
        return UINT32_MAX;
    }
    
    // Convert user_id (hex string) to public key bytes
    // user_id can be either 64 chars (public key) or 76 chars (full address)
    // First, trim whitespace and validate
    const char* trimmed_start = user_id;
    while (*trimmed_start == ' ' || *trimmed_start == '\t' || *trimmed_start == '\n' || *trimmed_start == '\r') {
        trimmed_start++;
    }
    size_t user_id_len = strlen(trimmed_start);
    while (user_id_len > 0 && (trimmed_start[user_id_len - 1] == ' ' || trimmed_start[user_id_len - 1] == '\t' || 
                               trimmed_start[user_id_len - 1] == '\n' || trimmed_start[user_id_len - 1] == '\r')) {
        user_id_len--;
    }
    
    V2TIM_LOG(kInfo,
              "[ffi] get_friend_number_by_user_id: event=normalize status=trimmed input_length={} trimmed_length={} expected_public_key_length={} expected_address_length={}",
              SafeCStringLength(user_id), user_id_len,
              static_cast<int>(TOX_PUBLIC_KEY_SIZE * 2),
              static_cast<int>(TOX_ADDRESS_SIZE * 2));
    
    if (user_id_len == 0) {
        V2TIM_LOG(kError, "[ffi] get_friend_number_by_user_id: user_id is empty after trimming");
        return UINT32_MAX;
    }
    
    uint8_t public_key[TOX_PUBLIC_KEY_SIZE] = {0};
    bool converted = false;
    
    if (user_id_len == TOX_PUBLIC_KEY_SIZE * 2) {
        // Direct public key (64 hex chars = 32 bytes)
        V2TIM_LOG(kInfo, "[ffi] get_friend_number_by_user_id: treating as public key (64 chars)");
        converted = ToxUtil::tox_hex_to_bytes(trimmed_start, user_id_len, public_key, TOX_PUBLIC_KEY_SIZE);
        if (!converted) {
            V2TIM_LOG(kError, "[ffi] get_friend_number_by_user_id: failed to convert 64-char hex string to bytes (invalid hex)");
        }
    } else if (user_id_len == TOX_ADDRESS_SIZE * 2) {
        // Full address (76 hex chars = 38 bytes), extract first 32 bytes (public key)
        V2TIM_LOG(kInfo, "[ffi] get_friend_number_by_user_id: treating as full address (76 chars), extracting public key");
        uint8_t address[TOX_ADDRESS_SIZE] = {0};
        if (ToxUtil::tox_hex_to_bytes(trimmed_start, user_id_len, address, TOX_ADDRESS_SIZE)) {
            memcpy(public_key, address, TOX_PUBLIC_KEY_SIZE);
            converted = true;
        } else {
            V2TIM_LOG(kError, "[ffi] get_friend_number_by_user_id: failed to convert 76-char hex string to bytes (invalid hex)");
        }
    } else {
        V2TIM_LOG(kError,
                  "[ffi] get_friend_number_by_user_id: event=validate status=invalid_length trimmed_length={} expected_public_key_length={} expected_address_length={}",
                  user_id_len, static_cast<int>(TOX_PUBLIC_KEY_SIZE * 2),
                  static_cast<int>(TOX_ADDRESS_SIZE * 2));
    }
    
    if (!converted) {
        V2TIM_LOG(kError,
                  "[ffi] get_friend_number_by_user_id: event=convert status=failure trimmed_length={}",
                  user_id_len);
        return UINT32_MAX;
    }
    
    V2TIM_LOG(kInfo,
              "[ffi] get_friend_number_by_user_id: event=convert status=success key_length={}",
              static_cast<int>(TOX_PUBLIC_KEY_SIZE));
    
    // Check friend list size for debugging
    size_t friend_count = tox_self_get_friend_list_size(tox);
    V2TIM_LOG(kInfo, "[ffi] get_friend_number_by_user_id: current friend list size={}", friend_count);
    
    // Use tox_friend_by_public_key to find friend number directly
    TOX_ERR_FRIEND_BY_PUBLIC_KEY err;
    uint32_t friend_number = tox_friend_by_public_key(tox, public_key, &err);
    
    if (err != TOX_ERR_FRIEND_BY_PUBLIC_KEY_OK) {
        const char* errorStr = "UNKNOWN";
        switch (err) {
            case TOX_ERR_FRIEND_BY_PUBLIC_KEY_OK: errorStr = "OK"; break;
            case TOX_ERR_FRIEND_BY_PUBLIC_KEY_NULL: errorStr = "NULL"; break;
            case TOX_ERR_FRIEND_BY_PUBLIC_KEY_NOT_FOUND: errorStr = "NOT_FOUND"; break;
            default: errorStr = "UNKNOWN"; break;
        }
        V2TIM_LOG(kError,
                  "[ffi] get_friend_number_by_user_id: event=lookup status=failure error={} error_name={} trimmed_length={}",
                  err, errorStr, user_id_len);
        return UINT32_MAX;
    }
    
    V2TIM_LOG(kInfo, "[ffi] get_friend_number_by_user_id: event=lookup status=success");
    return friend_number;
}

uint32_t tim2tox_ffi_get_friend_number_by_user_id_for_instance(
    int64_t instance_id, const char* user_id) {
    if (!IsInstanceInited(instance_id)) {
        V2TIM_LOG(kError,
                  "[ffi] get_friend_number_by_user_id_for_instance: exact instance not inited");
        return UINT32_MAX;
    }
    return GetFriendNumberByUserIdOnManager(
        GetExactInstanceFromId(instance_id), user_id);
}

uint32_t tim2tox_ffi_get_friend_number_by_user_id(const char* user_id) {
    if (!IsCurrentInstanceInited()) {
        V2TIM_LOG(kError, "[ffi] get_friend_number_by_user_id: current instance not inited");
        return UINT32_MAX;
    }
    return GetFriendNumberByUserIdOnManager(GetCurrentInstance(), user_id);
}

// Helper function: Get user ID (public key hex string) by friend number
// This is the reverse of get_friend_number_by_user_id
// Returns pointer to a static buffer containing the 64-char hex string, or nullptr on failure
const char* tim2tox_ffi_get_user_id_by_friend_number(uint32_t friend_number) {
    V2TIM_LOG(kInfo, "[ffi] get_user_id_by_friend_number: called with friend_number={}", friend_number);

    if (!IsCurrentInstanceInited()) {
        V2TIM_LOG(kError, "[ffi] get_user_id_by_friend_number: current instance not inited");
        return nullptr;
    }

    V2TIMManagerImpl* manager_impl = GetCurrentInstance();
    if (!manager_impl) {
        V2TIM_LOG(kError, "[ffi] get_user_id_by_friend_number: V2TIMManagerImpl instance not available");
        return nullptr;
    }
    const auto session = manager_impl->AcquireToxSession();
    Tox* tox = session.tox();
    if (!tox) {
        V2TIM_LOG(kError, "[ffi] get_user_id_by_friend_number: Tox instance not available");
        return nullptr;
    }

    uint8_t public_key[TOX_PUBLIC_KEY_SIZE] = {0};
    TOX_ERR_FRIEND_GET_PUBLIC_KEY err;
    bool ok = tox_friend_get_public_key(tox, friend_number, public_key, &err);

    if (!ok || err != TOX_ERR_FRIEND_GET_PUBLIC_KEY_OK) {
        V2TIM_LOG(kError,
                  "[ffi] get_user_id_by_friend_number: event=lookup status=failure error={}",
                  static_cast<int>(err));
        return nullptr;
    }

    // Convert 32-byte public key to 64-char hex string
    std::string hex = ToxUtil::tox_bytes_to_hex(public_key, TOX_PUBLIC_KEY_SIZE);
    if (hex.empty()) {
        V2TIM_LOG(kError, "[ffi] get_user_id_by_friend_number: event=convert status=empty_hex");
        return nullptr;
    }

    // Use thread-local static buffer to avoid memory management issues
    static thread_local char result_buf[TOX_PUBLIC_KEY_SIZE * 2 + 1];
    memset(result_buf, 0, sizeof(result_buf));
    strncpy(result_buf, hex.c_str(), TOX_PUBLIC_KEY_SIZE * 2);

    V2TIM_LOG(kInfo,
              "[ffi] get_user_id_by_friend_number: event=lookup status=success user_id_length={}",
              static_cast<int>(TOX_PUBLIC_KEY_SIZE * 2));
    return result_buf;
}

int tim2tox_ffi_get_friend_connection_status(int64_t instance_id, uint32_t friend_number) {
    if (instance_id == 0) instance_id = GetCurrentInstanceId();
    V2TIMManagerImpl* manager_impl = GetInstanceFromId(instance_id);
    if (!manager_impl) return -1;
    // Pinned: the raw ToxManager* was retained across the call below, so a
    // logout on another thread freed it mid-query (use-after-free). The guard
    // keeps the manager AND its Tox alive until this returns.
    const auto session = manager_impl->AcquireToxSession();
    if (!session) return -1;
    // ToxManager::getFriendConnectionStatus locks its own mutex; TOX_CONNECTION
    // maps directly onto the documented 0/1/2 return values.
    return static_cast<int>(session.manager()->getFriendConnectionStatus(friend_number));
}

#ifdef BUILD_TOXAV
#else // BUILD_TOXAV not enabled

// Stub implementations when BUILD_TOXAV is disabled
int tim2tox_ffi_av_initialize(int64_t) { return 0; }
void tim2tox_ffi_av_shutdown(int64_t) {}
void tim2tox_ffi_av_iterate(int64_t) {}
int tim2tox_ffi_av_start_call(int64_t, uint32_t, uint32_t, uint32_t) { return 0; }
int tim2tox_ffi_av_answer_call(int64_t, uint32_t, uint32_t, uint32_t) { return 0; }
int tim2tox_ffi_av_end_call(int64_t, uint32_t) { return 0; }
int tim2tox_ffi_av_mute_audio(int64_t, uint32_t, int) { return 0; }
int tim2tox_ffi_av_mute_video(int64_t, uint32_t, int) { return 0; }
int tim2tox_ffi_av_send_audio_frame(int64_t, uint32_t, const int16_t*, size_t, uint8_t, uint32_t) { return 0; }
int tim2tox_ffi_av_send_video_frame(int64_t, uint32_t, uint16_t, uint16_t, const uint8_t*, const uint8_t*, const uint8_t*, int32_t, int32_t, int32_t) { return 0; }
int tim2tox_ffi_av_set_audio_bit_rate(int64_t, uint32_t, uint32_t) { return 0; }
int tim2tox_ffi_av_set_video_bit_rate(int64_t, uint32_t, uint32_t) { return 0; }
void tim2tox_ffi_av_set_call_callback(int64_t, tim2tox_av_call_callback_t, void*) {}
void tim2tox_ffi_av_set_call_state_callback(int64_t, tim2tox_av_call_state_callback_t, void*) {}
void tim2tox_ffi_av_set_audio_receive_callback(int64_t, tim2tox_av_audio_receive_callback_t, void*) {}
void tim2tox_ffi_av_set_video_receive_callback(int64_t, tim2tox_av_video_receive_callback_t, void*) {}
void tim2tox_ffi_av_set_audio_bitrate_callback(int64_t, tim2tox_av_audio_bitrate_callback_t, void*) {}
void tim2tox_ffi_av_set_video_bitrate_callback(int64_t, tim2tox_av_video_bitrate_callback_t, void*) {}
void tim2tox_ffi_av_conference_set_audio_receive_callback(
    int64_t, tim2tox_av_conference_audio_receive_callback_t, void*) {}
void tim2tox_ffi_av_conference_clear_pending_audio(int64_t instance_id) {
    V2TIMManagerImpl* manager = GetExactInstanceFromId(instance_id);
    if (!manager)
        return;
    manager->ClearPendingAVConferenceAudioFrames();
}
int tim2tox_ffi_av_conference_send_audio_frame(
    int64_t, const char*, const int16_t*, size_t, uint8_t, uint32_t) { return 0; }
int tim2tox_ffi_av_conference_enable(int64_t, const char*) { return 0; }
int tim2tox_ffi_av_conference_disable(int64_t, const char*) { return 0; }
int tim2tox_ffi_av_conference_is_enabled(int64_t, const char*) { return -1; }
int tim2tox_ffi_av_conference_mute(int64_t, const char*, int) { return 0; }

#endif // BUILD_TOXAV

// ============================================================================
// DHT Nodes API Implementation
// ============================================================================

// Global DHT nodes response callback (for backward compatibility)
static tim2tox_dht_nodes_response_callback_t g_dht_nodes_response_callback = nullptr;
static void* g_dht_nodes_response_user_data = nullptr;
static std::mutex g_dht_nodes_response_callback_mutex;

// Per-instance DHT nodes response callbacks (instance_id -> callback)
static std::unordered_map<int64_t, tim2tox_dht_nodes_response_callback_t> g_instance_dht_callbacks;
static std::unordered_map<int64_t, void*> g_instance_dht_user_data;
static std::mutex g_instance_dht_callbacks_mutex;

// Internal callback handler (called from Tox callback system)
// This matches tox_dht_nodes_response_cb signature
// Note: This is called from Tox's background thread, so we need to be careful about thread safety
static void on_dht_nodes_response_internal(Tox* tox, const uint8_t* public_key, const char* ip, uint32_t ip_length, uint16_t port, void* user_data) {
    // Convert public_key (32 bytes) to hex string (64 chars) - do this before locking
    char public_key_hex[65] = {0};
    for (int i = 0; i < 32; i++) {
        snprintf(public_key_hex + i * 2, 3, "%02x", public_key[i]);
    }
    
    // IP is already a null-terminated string from Tox, but ip_length tells us the actual length
    // Create a safe copy
    std::string ip_str;
    if (ip && ip_length > 0) {
        ip_str = std::string(ip, ip_length);
    } else if (ip) {
        ip_str = std::string(ip); // Fallback to null-terminated string
    }
    
    // Try to find the instance ID for this Tox instance
    // Note: This lookup is safe because we're only reading from the map
    int64_t instance_id = 0;
    {
        std::lock_guard<std::mutex> lock(g_test_instances_mutex);
        // Find which instance this Tox belongs to
        for (const auto& pair : g_test_instances) {
            V2TIMManagerImpl* manager = pair.second;
            if (!manager) continue;
            
            // Safely get ToxManager - don't call methods that might throw
            ToxManager* tox_manager = nullptr;
            try {
                tox_manager = manager->GetToxManager();
            } catch (...) {
                // Skip this instance if there's an error
                continue;
            }
            
            if (!tox_manager) continue;
            
            // Safely get Tox pointer
            Tox* manager_tox = nullptr;
            try {
                manager_tox = tox_manager->getTox();
            } catch (...) {
                // Skip this instance if there's an error
                continue;
            }
            
            if (manager_tox && manager_tox == tox) {
                instance_id = pair.first;
                break;
            }
        }
    }
    
    // Try per-instance callback first, then fall back to global callback
    tim2tox_dht_nodes_response_callback_t callback = nullptr;
    void* callback_user_data = nullptr;
    
    if (instance_id != 0) {
        // Try per-instance callback
        std::lock_guard<std::mutex> lock(g_instance_dht_callbacks_mutex);
        auto it = g_instance_dht_callbacks.find(instance_id);
        if (it != g_instance_dht_callbacks.end()) {
            callback = it->second;
            auto user_it = g_instance_dht_user_data.find(instance_id);
            if (user_it != g_instance_dht_user_data.end()) {
                callback_user_data = user_it->second;
            } else {
                // If no user_data stored, use instance_id pointer for routing
                // This ensures Dart trampoline can route to the correct service instance
                // Note: Dart side should have passed instance_id as user_data when registering
                // But if it's missing, we'll create a temporary pointer (Dart side should handle this)
                static thread_local int64_t fallback_instance_id = 0;
                fallback_instance_id = instance_id;
                callback_user_data = &fallback_instance_id;
            }
        }
    }
    
    // Fall back to global callback if no per-instance callback found
    if (!callback) {
        std::lock_guard<std::mutex> lock(g_dht_nodes_response_callback_mutex);
        if (g_dht_nodes_response_callback) {
            callback = g_dht_nodes_response_callback;
            callback_user_data = g_dht_nodes_response_user_data;
        } else {
            return; // No callback registered
        }
    }
    
    // Call FFI callback outside the lock to avoid deadlock.
    //
    // IMPORTANT: This handler runs on Tox's event_thread (background, no Dart
    // isolate). The Dart side now binds via NativeCallable.listener, which
    // posts the call to the registering isolate. Marshalling copies argument
    // values (pointers, ints) but NOT what pointers refer to. Stack-allocated
    // strings would be freed before Dart reads them. So we allocate heap copies
    // and the Dart trampoline frees them via package:ffi's calloc/malloc.free.
    if (callback) {
        char* public_key_dup = strdup(public_key_hex);
        char* ip_dup = strdup(ip_str.c_str());
        if (!public_key_dup || !ip_dup) {
            // Out of memory — clean up partial allocation and skip this callback.
            if (public_key_dup) free(public_key_dup);
            if (ip_dup) free(ip_dup);
            V2TIM_LOG(kError, "[ffi] on_dht_nodes_response_internal: strdup failed, dropping callback");
            return;
        }
        // Wrap callback invocation in try-catch to prevent crashes if Dart isolate is closed
        // or if the callback pointer is invalid.
        try {
            callback(public_key_dup, ip_dup, port, callback_user_data);
            // Ownership of public_key_dup and ip_dup is now transferred to the
            // Dart-side trampoline, which must free() them after copying.
        } catch (...) {
            // If the post itself throws, we own the buffers — free here to avoid leak.
            free(public_key_dup);
            free(ip_dup);
            V2TIM_LOG(kError, "[ffi] on_dht_nodes_response_internal: Exception caught while calling callback, ignoring");
        }
    }
}

int tim2tox_ffi_dht_send_nodes_request(const char* public_key, const char* ip, uint16_t port, const char* target_public_key) {
    if (!IsCurrentInstanceInited()) {
        V2TIM_LOG(kError, "[ffi] dht_send_nodes_request: SDK not initialized");
        return 0;
    }
    
    if (!public_key || !ip || !target_public_key) {
        V2TIM_LOG(kError, "[ffi] dht_send_nodes_request: null parameter");
        return 0;
    }
    
    // Get current Tox instance
    V2TIMManagerImpl* manager = GetCurrentInstance();
    if (!manager) {
        V2TIM_LOG(kError, "[ffi] dht_send_nodes_request: failed to get current instance");
        return 0;
    }
    
    const auto session = manager->AcquireToxSession();
    Tox* tox = session.tox();
    if (!tox) {
        V2TIM_LOG(kError, "[ffi] dht_send_nodes_request: Tox instance is null");
        return 0;
    }
    
    // Convert hex strings to binary
    uint8_t public_key_bin[TOX_PUBLIC_KEY_SIZE] = {0};
    uint8_t target_public_key_bin[TOX_PUBLIC_KEY_SIZE] = {0};
    
    // Parse public_key (64 hex chars = 32 bytes)
    if (strlen(public_key) != 64) {
        V2TIM_LOG(kError, "[ffi] dht_send_nodes_request: invalid public_key length (expected 64 hex chars)");
        return 0;
    }
    
    for (int i = 0; i < 32; i++) {
        char hex_byte[3] = {public_key[i*2], public_key[i*2+1], 0};
        public_key_bin[i] = (uint8_t)strtoul(hex_byte, nullptr, 16);
    }
    
    // Parse target_public_key (64 hex chars = 32 bytes)
    if (strlen(target_public_key) != 64) {
        V2TIM_LOG(kError, "[ffi] dht_send_nodes_request: invalid target_public_key length (expected 64 hex chars)");
        return 0;
    }
    
    for (int i = 0; i < 32; i++) {
        char hex_byte[3] = {target_public_key[i*2], target_public_key[i*2+1], 0};
        target_public_key_bin[i] = (uint8_t)strtoul(hex_byte, nullptr, 16);
    }
    
    // Call tox_dht_send_nodes_request - on every NAT64 candidate of an IPv4
    // literal first, then on `ip` itself (checklist N3, source/Nat64Synthesis.h),
    // so the bootstrap probe tries the same reachable address the live session
    // bootstraps. Success if any send succeeded; otherwise the LAST refusal is
    // reported, which on a network without NAT64 is exactly the single call
    // this used to make.
    Tox_Err_Dht_Send_Nodes_Request error = TOX_ERR_DHT_SEND_NODES_REQUEST_BAD_IP;
    bool success = false;
    for (const std::string& candidate : tim2tox::nat64::BootstrapHostCandidates(ip)) {
        Tox_Err_Dht_Send_Nodes_Request candidate_error;
        if (tox_dht_send_nodes_request(tox, public_key_bin, candidate.c_str(), port,
                                       target_public_key_bin, &candidate_error)) {
            success = true;
        } else {
            error = candidate_error;
        }
    }
    
    if (!success) {
        V2TIM_LOG(kError, "[ffi] dht_send_nodes_request: tox_dht_send_nodes_request failed with error {}",
                  static_cast<int>(error));
        // Negative = toxcore refused the request, and the magnitude is the
        // Tox_Err_Dht_Send_Nodes_Request value. Callers need the reason, not
        // just the refusal: UDP_DISABLED is a constraint of THIS device, while
        // BAD_IP (an unresolvable host) / BAD_PORT describe the node, and the
        // bootstrap probe must not blame one for the other. OK is 0, so a
        // failure is always strictly negative here.
        return -static_cast<int>(error);
    }
    
    V2TIM_LOG(kInfo, "[ffi] dht_send_nodes_request: success (ip={}, port={})", ip, port);
    return 1;
}

void tim2tox_ffi_set_dht_nodes_response_callback(int64_t instance_id, tim2tox_dht_nodes_response_callback_t callback, void* user_data) {
    if (instance_id != 0) {
        // Register per-instance callback
        {
            std::lock_guard<std::mutex> lock(g_instance_dht_callbacks_mutex);
            if (callback) {
                g_instance_dht_callbacks[instance_id] = callback;
                g_instance_dht_user_data[instance_id] = user_data;
                V2TIM_LOG(kInfo, "[ffi] set_dht_nodes_response_callback: registered per-instance callback for instance_id={}", 
                        (long long)instance_id);
            } else {
                g_instance_dht_callbacks.erase(instance_id);
                g_instance_dht_user_data.erase(instance_id);
                V2TIM_LOG(kInfo, "[ffi] set_dht_nodes_response_callback: unregistered per-instance callback for instance_id={}", 
                        (long long)instance_id);
            }
        }
    } else {
        // Fall back to global callback for default instance
        {
            std::lock_guard<std::mutex> lock(g_dht_nodes_response_callback_mutex);
            g_dht_nodes_response_callback = callback;
            g_dht_nodes_response_user_data = user_data;
            V2TIM_LOG(kInfo, "[ffi] set_dht_nodes_response_callback: registered global callback (default instance)");
        }
    }
    
    // Register/unregister internal callback with Tox for this instance
    V2TIMManagerImpl* manager = instance_id == 0 ? V2TIMManagerImpl::GetInstance() : GetInstanceFromId(instance_id);
    if (manager) {
        // Pin first (it takes no lock it keeps), then serialize with iterate.
        const auto session = manager->AcquireToxSession();
        if (session) {
            // tox_callback_* setters bypass toxcore's instance lock; keep the
            // write out of a concurrent tox_iterate (ToxManager::lockIterate).
            auto iterate_lock = session.manager()->lockIterate();
            Tox* tox = session.tox();
            if (tox) {
                if (callback) {
                    // Register callback using tox_callback_dht_nodes_response
                    // The callback signature matches tox_dht_nodes_response_cb
                    tox_callback_dht_nodes_response(tox, on_dht_nodes_response_internal);
                    V2TIM_LOG(kInfo, "[ffi] set_dht_nodes_response_callback: callback registered for current instance (instance_id={})", 
                            (long long)instance_id);
                } else {
                    // Unregister by passing NULL
                    tox_callback_dht_nodes_response(tox, nullptr);
                    V2TIM_LOG(kInfo, "[ffi] set_dht_nodes_response_callback: callback unregistered for current instance");
                }
            } else {
                V2TIM_LOG(kError, "[ffi] set_dht_nodes_response_callback: Tox instance is null (will register later when Tox is created)");
            }
        } else {
            V2TIM_LOG(kError, "[ffi] set_dht_nodes_response_callback: ToxManager is null (will register later when ToxManager is created)");
        }
    } else {
        V2TIM_LOG(kError, "[ffi] set_dht_nodes_response_callback: failed to get current instance (will register later)");
    }
}

// ============================================================================
// Tox Profile Encryption/Decryption APIs
// ============================================================================

int tim2tox_ffi_is_data_encrypted(const uint8_t* data, size_t data_len) {
    if (!data || data_len < TOX_PASS_ENCRYPTION_EXTRA_LENGTH) {
        return -1;
    }
    return tox_is_data_encrypted(data) ? 1 : 0;
}

int tim2tox_ffi_pass_encrypt(
    const uint8_t* plaintext, size_t plaintext_len,
    const uint8_t* passphrase, size_t passphrase_len,
    uint8_t* ciphertext, size_t ciphertext_capacity
) {
    if (!plaintext || plaintext_len == 0 || !ciphertext) {
        return -1;
    }
    
    size_t required_size = plaintext_len + TOX_PASS_ENCRYPTION_EXTRA_LENGTH;
    if (ciphertext_capacity < required_size) {
        return -1;
    }
    
    Tox_Err_Encryption error;
    bool success = tox_pass_encrypt(
        plaintext, plaintext_len,
        passphrase, passphrase_len,
        ciphertext, &error
    );
    
    if (!success || error != TOX_ERR_ENCRYPTION_OK) {
        return -1;
    }
    
    return required_size;
}

int tim2tox_ffi_pass_decrypt(
    const uint8_t* ciphertext, size_t ciphertext_len,
    const uint8_t* passphrase, size_t passphrase_len,
    uint8_t* plaintext, size_t plaintext_capacity
) {
    if (!ciphertext || ciphertext_len < TOX_PASS_ENCRYPTION_EXTRA_LENGTH || !plaintext) {
        return -1;
    }
    
    size_t required_size = ciphertext_len - TOX_PASS_ENCRYPTION_EXTRA_LENGTH;
    if (plaintext_capacity < required_size) {
        return -1;
    }
    
    Tox_Err_Decryption error;
    bool success = tox_pass_decrypt(
        ciphertext, ciphertext_len,
        passphrase, passphrase_len,
        plaintext, &error
    );
    
    if (!success || error != TOX_ERR_DECRYPTION_OK) {
        return -1;
    }
    
    return required_size;
}

int tim2tox_ffi_extract_tox_id_from_profile(
    const uint8_t* profile_data, size_t profile_len,
    const uint8_t* passphrase, size_t passphrase_len,
    char* out_tox_id, size_t out_tox_id_len
) {
    if (!profile_data || profile_len == 0 || !out_tox_id || out_tox_id_len < 65) {
        return -1; // Need at least 64 chars + null terminator
    }
    
    // Decrypt if encrypted
    std::vector<uint8_t> decrypted_data;
    const uint8_t* data_to_load = profile_data;
    size_t data_len = profile_len;
    
    if (profile_len >= TOX_PASS_ENCRYPTION_EXTRA_LENGTH && tox_is_data_encrypted(profile_data)) {
        // File is encrypted, need to decrypt first
        if (!passphrase) {
            return -1; // Encrypted but no passphrase provided
        }
        
        size_t decrypted_size = profile_len - TOX_PASS_ENCRYPTION_EXTRA_LENGTH;
        decrypted_data.resize(decrypted_size);
        
        Tox_Err_Decryption error;
        bool success = tox_pass_decrypt(
            profile_data, profile_len,
            passphrase, passphrase_len,
            decrypted_data.data(), &error
        );
        
        if (!success || error != TOX_ERR_DECRYPTION_OK) {
            return -1; // Decryption failed
        }
        
        data_to_load = decrypted_data.data();
        data_len = decrypted_size;
    }
    
    // Create temporary Tox instance to extract public key
    Tox_Options* options = tox_options_new(nullptr);
    if (!options) {
        return -1;
    }
    
    tox_options_default(options);
    tox_options_set_savedata_type(options, TOX_SAVEDATA_TYPE_TOX_SAVE);
    tox_options_set_savedata_data(options, data_to_load, data_len);
    tox_options_set_savedata_length(options, data_len);
    // Single-threaded throwaway instance; same option as ToxManager::initialize
    // so every tox_new in the tree carries the toxcore instance lock.
    tox_options_set_experimental_thread_safety(options, true);
    
    TOX_ERR_NEW error_new;
    Tox* tox = tox_new(options, &error_new);
    tox_options_free(options);
    
    if (!tox || error_new != TOX_ERR_NEW_OK) {
        return -1; // Failed to create Tox instance
    }
    
    // Get public key
    uint8_t public_key[TOX_PUBLIC_KEY_SIZE];
    tox_self_get_public_key(tox, public_key);
    
    // Convert to hex string
    for (size_t i = 0; i < TOX_PUBLIC_KEY_SIZE; i++) {
        snprintf(out_tox_id + i * 2, 3, "%02X", public_key[i]);
    }
    out_tox_id[TOX_PUBLIC_KEY_SIZE * 2] = '\0';
    
    tox_kill(tox);
    
    return TOX_PUBLIC_KEY_SIZE * 2; // Return length of hex string
}

int tim2tox_ffi_inject_callback(const char* json_callback) {
    if (!json_callback) return 0;
    if (!IsDartPortRegistered()) return 0;

    // Send the JSON string directly to the Dart ReceivePort, exactly as
    // SendCallbackToDart does, but without any additional formatting.
    std::string message(json_callback);
    SendCallbackToDart("inject_test", message, nullptr);
    return 1;
}

} // extern "C"
