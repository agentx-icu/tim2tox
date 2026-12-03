#include "LiveLocationTransport.h"

#include "Tim2ToxGroupPacket.h"

#include <algorithm>
#include <utility>

namespace tim2tox::live_location {

std::vector<uint8_t> Wrap(bool group, std::string_view payload) {
    const size_t overhead = group_packet::kHeaderSize + (group ? 0 : 1);
    if (payload.empty() || payload.size() > kMaxFrameBytes - overhead) return {};

    auto frame = group_packet::Wrap(group_packet::kLiveLocation,
                                    reinterpret_cast<const uint8_t*>(payload.data()), payload.size());
    if (!group) frame.insert(frame.begin(), kFriendPacketId);
    return frame;
}

std::string_view Unwrap(bool group, const uint8_t* data, size_t size) {
    if (!data || size > kMaxFrameBytes) return {};
    if (!group) {
        if (size == 0 || *data != kFriendPacketId) return {};
        ++data;
        --size;
    }
    const uint8_t* payload;
    size_t length;
    if (!group_packet::Unwrap(group_packet::kLiveLocation, data, size, &payload, &length)) return {};
    return {reinterpret_cast<const char*>(payload), length};
}

std::string Event(EventKind kind, std::string_view target, std::string_view peer, std::string_view payload) {
    std::string result(1, kind);
    result.append(target).append(peer).append(payload);
    return result;
}

void Queue::Packet(bool group, std::string_view target, std::string_view peer, std::string_view payload) {
    if (packets_.size() + revocations_.size() < kMaxPending && !Blocks(group, target, peer)) {
        packets_.push_back(Event(group ? kGroupPacket : kFriendPacket, target, peer, payload));
    }
}

void Queue::Revoke(bool group, std::string_view target, std::string_view peer) {
    if (Blocks(group, target, peer)) return;
    const auto kind = !group ? kFriendRevoked : peer.empty() ? kGroupRevoked : kGroupPeerRevoked;
    const auto revoked = Event(kind, target, peer);
    const auto packet_prefix = Event(group ? kGroupPacket : kFriendPacket, target, peer);
    packets_.erase(std::remove_if(packets_.begin(), packets_.end(), [&](const std::string& value) {
        return value.compare(0, packet_prefix.size(), packet_prefix) == 0;
    }), packets_.end());
    if (packets_.size() + revocations_.size() >= kMaxPending) {
        Reset();
        return;
    }
    revocations_.push_back(revoked);
}

void Queue::Reset() {
    Clear();
    revocations_.push_back(Event(kReset));
}

void Queue::Clear() {
    packets_.clear();
    revocations_.clear();
}

bool Queue::Blocks(bool group, std::string_view target, std::string_view peer) const {
    return std::any_of(revocations_.begin(), revocations_.end(), [&](const std::string& value) {
        if (value[0] == kReset) return true;
        if (!group && value[0] != kFriendRevoked) return false;
        if (group && value[0] != kGroupRevoked && value[0] != kGroupPeerRevoked) return false;
        if (value.compare(1, kKeyLength, target) != 0) return false;
        return value[0] != kGroupPeerRevoked ||
               value.compare(1 + kKeyLength, kKeyLength, peer) == 0;
    });
}

std::string Queue::Pop() {
    auto& queue = revocations_.empty() ? packets_ : revocations_;
    if (queue.empty()) return {};
    auto value = std::move(queue.front());
    queue.pop_front();
    return value;
}

}  // namespace tim2tox::live_location
