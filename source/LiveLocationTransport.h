#pragma once

#include <cstddef>
#include <cstdint>
#include <deque>
#include <string>
#include <string_view>
#include <vector>

namespace tim2tox::live_location {

inline constexpr uint8_t kFriendPacketId = 0xd2;
inline constexpr size_t kMaxFrameBytes = 512;
inline constexpr size_t kMaxPending = 128;
inline constexpr size_t kKeyLength = 64;

// FFI events: a type byte followed by fixed-width lowercase hex identifiers
// and, for packets only, the opaque UTF-8 application payload.
enum EventKind : char {
    kFriendPacket = 1,
    kGroupPacket = 2,
    kFriendRevoked = 3,
    kGroupPeerRevoked = 4,
    kGroupRevoked = 5,
    kReset = 6,
};

std::vector<uint8_t> Wrap(bool group, std::string_view payload);
std::string_view Unwrap(bool group, const uint8_t* data, size_t size);
std::string Event(EventKind kind, std::string_view target = {}, std::string_view peer = {},
                  std::string_view payload = {});

// Access is serialized by the owning session. A revocation both purges stale
// packets and fences outbound sends until Dart receives the revocation.
class Queue {
public:
    void Packet(bool group, std::string_view target, std::string_view peer, std::string_view payload);
    void Revoke(bool group, std::string_view target, std::string_view peer = {});
    void Reset();
    void Clear();
    bool Blocks(bool group, std::string_view target, std::string_view peer) const;
    std::string Pop();

private:
    std::deque<std::string> packets_;
    std::deque<std::string> revocations_;
};

}  // namespace tim2tox::live_location
