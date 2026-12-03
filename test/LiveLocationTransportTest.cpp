#include "LiveLocationTransport.h"

#include <gtest/gtest.h>

#include <string>

namespace {
using namespace tim2tox::live_location;

TEST(LiveLocationTransportTest, UsesDisjointWireIdsAndBounds) {
    const std::string wire = "{\"type\":\"watch\"}";
    auto group = Wrap(true, wire);
    auto direct = Wrap(false, wire);
    ASSERT_EQ(group[5], 6);
    ASSERT_EQ(direct[0], 0xd2);
    EXPECT_EQ(Unwrap(true, group.data(), group.size()), wire);
    EXPECT_EQ(Unwrap(false, direct.data(), direct.size()), wire);
    EXPECT_TRUE(Unwrap(false, group.data(), group.size()).empty());
    EXPECT_TRUE(Unwrap(true, direct.data(), direct.size()).empty());
    EXPECT_TRUE(Wrap(false, std::string(kMaxFrameBytes, 'x')).empty());
    EXPECT_TRUE(Wrap(true, {}).empty());
}

TEST(LiveLocationTransportTest, RevocationSupersedesQueuedPacketsAndBlocksSending) {
    Queue queue;
    const std::string group(64, 'a'), other(64, 'b');
    const std::string departed(64, 'c'), remaining(64, 'd');
    queue.Packet(true, group, departed, "{}");
    queue.Packet(true, group, remaining, "{}");
    queue.Revoke(true, group, departed);
    EXPECT_TRUE(queue.Blocks(true, group, departed));
    EXPECT_FALSE(queue.Blocks(true, group, remaining));
    EXPECT_FALSE(queue.Blocks(true, other, departed));
    EXPECT_EQ(queue.Pop(), Event(kGroupPeerRevoked, group, departed));
    EXPECT_FALSE(queue.Blocks(true, group, departed));
    EXPECT_EQ(queue.Pop(), Event(kGroupPacket, group, remaining, "{}"));
    EXPECT_TRUE(queue.Pop().empty());
}

TEST(LiveLocationTransportTest, OverflowFailsClosedUntilReset) {
    Queue queue;
    const std::string target(64, 'a'), peer(64, 'b');
    for (size_t i = 0; i < kMaxPending; ++i) {
        auto unique = target;
        const auto id = std::to_string(i);
        unique.replace(0, id.size(), id);
        queue.Revoke(true, unique, peer);
    }
    queue.Revoke(true, target, peer);
    EXPECT_TRUE(queue.Blocks(false, target, peer));
    EXPECT_TRUE(queue.Blocks(true, target, peer));
    EXPECT_EQ(queue.Pop(), Event(kReset));
    EXPECT_TRUE(queue.Pop().empty());
}
}  // namespace
