#include "V2TIMManagerImpl.h"

#include "ToxUtil.h"
#include "toxcore/tox_private.h"

extern "C" {
#include "toxcore/Messenger.h"
#include "toxcore/group_chats.h"
}

#include <algorithm>
#include <array>
#include <cstring>

namespace {

using Key = std::array<uint8_t, TOX_PUBLIC_KEY_SIZE>;
static_assert(TOX_GROUP_CHAT_ID_SIZE == TOX_PUBLIC_KEY_SIZE);

class ToxDataLock {
public:
    explicit ToxDataLock(Tox* tox) : tox_(tox) { tox_lock(tox_); }
    ~ToxDataLock() { tox_unlock(tox_); }
    ToxDataLock(const ToxDataLock&) = delete;
    ToxDataLock& operator=(const ToxDataLock&) = delete;

private:
    Tox* tox_;
};

std::string Encode(const Key& key) {
    std::string value(tim2tox::live_location::kKeyLength, '0');
    constexpr char digits[] = "0123456789abcdef";
    for (size_t i = 0; i < key.size(); ++i) {
        value[i * 2] = digits[key[i] >> 4];
        value[i * 2 + 1] = digits[key[i] & 15];
    }
    return value;
}

bool Decode(std::string_view hex, Key& key) {
    return hex.size() == tim2tox::live_location::kKeyLength &&
           ToxUtil::tox_hex_to_bytes(hex.data(), hex.size(), key.data(), key.size());
}

bool ReadGroupIdentity(Tox* tox, Tox_Group_Number number, Key& chat) {
    return tox_group_get_chat_id(tox, number, chat.data(), nullptr);
}

// Under the Tox data lock, use the same implementation functions as the
// public tox_* entry points (those entry points would re-lock a nonrecursive
// mutex). Validate group ID and peer identity against one native snapshot.
const GC_Chat* ResolveConnectedGroup(Tox* tox, Tox_Group_Number number, const Key& expected_chat) {
    const auto* group = gc_get_group(tox->m->group_handler, number);
    if (!group || group->connection_state != CS_CONNECTED) return nullptr;
    Key chat{};
    gc_get_chat_id(group, chat.data());
    return chat == expected_chat ? group : nullptr;
}

bool ReadRemoteGroupPeerLocked(const GC_Chat* group, GC_Peer_Id peer, Key& key) {
    return gc_peer_id_to_int(gc_get_self_peer_id(group)) != gc_peer_id_to_int(peer) &&
           gc_get_peer_public_key_by_peer_id(group, peer, key.data()) == 0 &&
           gc_get_peer_connection_status(group, peer) != TOX_CONNECTION_NONE;
}

bool ReadRemoteGroupPeer(Tox* tox, Tox_Group_Number group, Tox_Group_Peer_Number peer, Key& key) {
    Tox_Err_Group_Self_Query self_error;
    const auto self = tox_group_self_get_peer_id(tox, group, &self_error);
    return self_error == TOX_ERR_GROUP_SELF_QUERY_OK && self != peer &&
           tox_group_peer_get_public_key(tox, group, peer, key.data(), nullptr) &&
           tox_group_peer_get_connection_status(tox, group, peer, nullptr) != TOX_CONNECTION_NONE;
}

}  // namespace

std::shared_ptr<ToxManager> V2TIMManagerImpl::LiveLocationToxManager() const {
    // Drop the Tox pin before waiting for iterate_mutex_ in the caller.
    // shutdown() owns that mutex when it closes the Tox admission gate.
    if (!IsRunning()) return nullptr;
    return AcquireToxSession().manager_shared();
}

int V2TIMManagerImpl::SendLiveLocation(int64_t epoch, bool group, std::string_view target,
                                       std::string_view recipient, std::string_view wire) {
    Key target_key{}, recipient_key{};
    if (!Decode(target, target_key) || !Decode(recipient, recipient_key)) return 0;
    if (!group && target_key != recipient_key) return 0;
    const auto bytes = tim2tox::live_location::Wrap(group, wire);
    if (bytes.empty()) return 0;

    auto manager = LiveLocationToxManager();
    if (!manager) return 0;
    auto iterate_lock = manager->lockIterate();
    auto session = AcquireToxSession();
    if (!session || session.manager() != manager.get() || session.Expired() ||
        !IsRunning() || epoch <= 0 || session.epoch() != epoch) return 0;

    Tox* tox = session.tox();
    const auto target_id = Encode(target_key);
    const auto recipient_id = Encode(recipient_key);
    if (!group) {
        std::lock_guard<std::mutex> pending(live_location_mutex_);
        if (live_location_queue_.Blocks(false, target_id, recipient_id) || !IsRunning() || session.Expired()) return 0;
        const ToxDataLock atomic(tox);
        const auto number = getfriend_id(tox->m, recipient_key.data());
        return number >= 0 && m_send_custom_lossy_packet(
            tox->m, number, bytes.data(), static_cast<uint32_t>(bytes.size())) == 0;
    }

    Tox_Err_Group_By_Id error;
    const auto number = tox_group_by_id(tox, target_key.data(), &error);
    if (error != TOX_ERR_GROUP_BY_ID_OK || rendezvous_.Owns(number)) return 0;

    Tox_Group_Peer_Number peer_id;
    {
        std::lock_guard<std::mutex> lock(mutex_);
        if (!group_wire_readiness_.Ready(number)) return 0;
        const auto peers = group_peer_id_cache_.find(number);
        if (peers == group_peer_id_cache_.end()) return 0;
        const auto peer = peers->second.find(recipient_id);
        if (peer == peers->second.end()) return 0;
        peer_id = peer->second;
    }
    std::lock_guard<std::mutex> pending(live_location_mutex_);
    if (live_location_queue_.Blocks(true, target_id, recipient_id) || !IsRunning() || session.Expired()) return 0;
    // The iterate lock excludes peer-exit / join callbacks. The Tox data
    // lock also excludes direct API mutations between lookup and send. Never
    // hold the Tox lock across a lookup in the manager's C++ caches.
    const ToxDataLock atomic(tox);
    const auto* chat = ResolveConnectedGroup(tox, number, target_key);
    const auto current_id = gc_peer_id_from_int(peer_id);
    Key current_peer{};
    if (!chat || !ReadRemoteGroupPeerLocked(chat, current_id, current_peer) || current_peer != recipient_key) return 0;
    return gc_send_custom_private_packet(
        chat, false, current_id, bytes.data(), static_cast<uint16_t>(bytes.size())) == 0;
}

std::string V2TIMManagerImpl::LiveLocationGroupId(int64_t epoch, const char* group_id) {
    auto manager = LiveLocationToxManager();
    if (!manager || !group_id) return {};
    auto iterate_lock = manager->lockIterate();
    auto session = AcquireToxSession();
    if (!session || session.manager() != manager.get() || session.Expired() ||
        !IsRunning() || epoch <= 0 || session.epoch() != epoch) return {};

    Tox_Group_Number number;
    if (!GetGroupNumberFromID(V2TIMString(group_id), number) || IsConferenceMapKey(number) ||
        rendezvous_.Owns(number)) return {};
    Key chat{};
    if (!ReadGroupIdentity(session.tox(), number, chat) || session.Expired()) return {};
    return Encode(chat);
}

std::optional<std::string> V2TIMManagerImpl::LiveLocationGroupRoster(int64_t epoch, std::string_view target) {
    Key target_key{};
    if (!Decode(target, target_key)) return std::nullopt;
    auto manager = LiveLocationToxManager();
    if (!manager) return std::nullopt;
    auto iterate_lock = manager->lockIterate();
    auto session = AcquireToxSession();
    if (!session || session.manager() != manager.get() || session.Expired() ||
        !IsRunning() || epoch <= 0 || session.epoch() != epoch) return std::nullopt;

    Tox* tox = session.tox();
    Tox_Err_Group_By_Id error;
    const auto number = tox_group_by_id(tox, target_key.data(), &error);
    if (error != TOX_ERR_GROUP_BY_ID_OK || rendezvous_.Owns(number)) return std::nullopt;

    std::vector<std::pair<std::string, Tox_Group_Peer_Number>> cached;
    {
        std::lock_guard<std::mutex> lock(mutex_);
        if (!group_wire_readiness_.Ready(number)) return std::nullopt;
        const auto found = group_peer_id_cache_.find(number);
        if (found != group_peer_id_cache_.end()) cached.assign(found->second.begin(), found->second.end());
    }
    const ToxDataLock atomic(tox);
    const auto* chat = ResolveConnectedGroup(tox, number, target_key);
    if (!chat) return std::nullopt;

    std::string roster;
    for (const auto& entry : cached) {
        Key key{};
        if (!ReadRemoteGroupPeerLocked(chat, gc_peer_id_from_int(entry.second), key)) continue;
        const auto authenticated = Encode(key);
        if (authenticated == entry.first) roster.append(authenticated);
    }
    return roster;
}

std::string V2TIMManagerImpl::PollLiveLocation(int64_t epoch) {
    std::lock_guard<std::mutex> lock(live_location_mutex_);
    if (!IsRunning() || epoch <= 0 || GetSessionEpoch() != epoch) return {};
    return live_location_queue_.Pop();
}

void V2TIMManagerImpl::HandleLiveLocationFriendPacket(uint32_t friend_number, const uint8_t* data, size_t length) {
    const auto payload = tim2tox::live_location::Unwrap(false, data, length);
    if (payload.empty()) return;
    const auto session = AcquireToxSession();
    if (!session) return;
    Key key{};
    {
        // Tox drops its lock before entering the callback. A direct API call
        // can delete the friend and reuse the number, but the replacement
        // cannot have reached an online connection in this iterate callback.
        Tox* tox = session.tox();
        const ToxDataLock atomic(tox);
        if (m_get_friend_connectionstatus(tox->m, friend_number) <= 0 ||
            get_real_pk(tox->m, friend_number, key.data()) != 0) return;
    }
    const auto sender = Encode(key);
    std::lock_guard<std::mutex> lock(live_location_mutex_);
    if (IsRunning() && !session.Expired()) live_location_queue_.Packet(false, sender, sender, payload);
}

void V2TIMManagerImpl::HandleLiveLocationGroupPacket(Tox_Group_Number group, Tox_Group_Peer_Number peer,
                                                     const uint8_t* data, size_t length) {
    const auto payload = tim2tox::live_location::Unwrap(true, data, length);
    if (payload.empty() || !IsGroupWireReady(group)) return;
    const auto session = AcquireToxSession();
    Key chat{}, key{};
    if (!session || !ReadGroupIdentity(session.tox(), group, chat) ||
        !ReadRemoteGroupPeer(session.tox(), group, peer, key)) return;
    std::lock_guard<std::mutex> lock(live_location_mutex_);
    if (IsRunning() && !session.Expired()) live_location_queue_.Packet(true, Encode(chat), Encode(key), payload);
}

void V2TIMManagerImpl::RevokeLiveLocationGroup(Tox_Group_Number group, std::string_view peer) {
    const auto session = AcquireToxSession();
    Key chat{}, peer_key{};
    if (!session || IsConferenceMapKey(group) || rendezvous_.Owns(group)) return;
    const bool found = ReadGroupIdentity(session.tox(), group, chat);
    std::lock_guard<std::mutex> lock(live_location_mutex_);
    if (!IsRunning() || session.Expired()) return;
    if (!found) {
        live_location_queue_.Reset();
        return;
    }
    live_location_queue_.Revoke(true, Encode(chat), Decode(peer, peer_key) ? Encode(peer_key) : std::string{});
}

void V2TIMManagerImpl::RevokeLiveLocationFriend(const uint8_t* public_key) {
    Key key{};
    std::copy_n(public_key, key.size(), key.begin());
    std::lock_guard<std::mutex> lock(live_location_mutex_);
    if (IsRunning()) live_location_queue_.Revoke(false, Encode(key));
}
