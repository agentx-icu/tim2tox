// Regression: the Tox handle must survive a concurrent teardown for as long as
// an in-flight operation is using it.
//
// WHY THIS EXISTS: every FFI entry point used to do
//
//     ToxManager* m = GetToxManager();
//     Tox* tox = m ? m->getTox() : nullptr;      // raw, unpinned
//     ... several tox_*() calls ...
//
// while UnInitSDK() on another thread destroys the ToxManager and tox_kill()s
// the instance. Codex flagged SendGroupReceipt's
// tox_group_self_get_public_key + tox_group_send_custom_private_packet pair as
// reachable (2026-09-23), and the shape recurred throughout the file. Taking
// ToxManager's mutex for the whole sequence is NOT the fix: shutdown() takes
// iterate_mutex_ first and callers legitimately take it through lockIterate(),
// so a lock held across an operation deadlocks one way or the other, and
// blocking teardown would break deferred-teardown-from-a-callback.
//
// The fix is a refcount: ToxManager::acquireTox() hands out a shared_ptr that
// keeps the instance alive, and V2TIMManagerImpl::AcquireToxSession() wraps it
// together with the ToxManager itself. shutdown() still returns immediately; it
// just hands the tox_kill() to whoever is still inside an operation.

#include <gtest/gtest.h>

#include <algorithm>
#include <atomic>
#include <fstream>
#include <filesystem>
#include <future>
#include <memory>
#include <sstream>
#include <string>
#include <thread>

#include "ToxManager.h"
#include "toxcore/tox.h"

#ifndef TIM2TOX_MANAGER_SOURCE_PATH
#error "TIM2TOX_MANAGER_SOURCE_PATH is required"
#endif
#ifndef TIM2TOX_MANAGER_HEADER_PATH
#error "TIM2TOX_MANAGER_HEADER_PATH is required"
#endif
#ifndef TIM2TOX_FFI_SOURCE_PATH
#error "TIM2TOX_FFI_SOURCE_PATH is required"
#endif
#ifndef TIM2TOX_TOX_MANAGER_SOURCE_PATH
#error "TIM2TOX_TOX_MANAGER_SOURCE_PATH is required"
#endif
#ifndef TIM2TOX_GROUP_MANAGER_SOURCE_PATH
#error "TIM2TOX_GROUP_MANAGER_SOURCE_PATH is required"
#endif
#ifndef TIM2TOX_FRIENDSHIP_MANAGER_SOURCE_PATH
#error "TIM2TOX_FRIENDSHIP_MANAGER_SOURCE_PATH is required"
#endif
#ifndef TIM2TOX_CONVERSATION_MANAGER_SOURCE_PATH
#error "TIM2TOX_CONVERSATION_MANAGER_SOURCE_PATH is required"
#endif

// ToxManager.cpp reaches for the FFI layer's instance registry in one group
// callback; nothing in this test drives a callback, and linking libtim2tox_ffi
// here would pull in the whole Dart bridge. Stub it, like the other unit tests
// that link only the static core.
extern "C++" int64_t GetCurrentInstanceId() { return 0; }

struct ToxManagerSaveTestAccess {
    static bool IsQuiescing(const ToxManager& manager) {
        auto state = manager.pin_state_;
        std::lock_guard<std::mutex> lock(state->mutex);
        return state->quiescing;
    }
};

namespace {

std::string ReadSource(const char* path) {
    std::ifstream input(path, std::ios::binary);
    EXPECT_TRUE(input.good()) << path;
    std::ostringstream contents;
    contents << input.rdbuf();
    return contents.str();
}

// The text from start_marker up to end_marker, or to the end of the file when
// end_marker is null (RejoinKnownGroups is the last function in the file).
std::string SourceSection(
    const std::string& source,
    const char* start_marker,
    const char* end_marker) {
    const std::size_t start = source.find(start_marker);
    EXPECT_NE(start, std::string::npos) << start_marker;
    if (start == std::string::npos) return {};
    if (end_marker == nullptr) return source.substr(start);
    const std::size_t end = source.find(end_marker, start + 1);
    EXPECT_NE(end, std::string::npos) << end_marker;
    if (end == std::string::npos) return {};
    return source.substr(start, end - start);
}

// Drops `// ...` comments so the assertions below are about CODE. (A comment
// explaining the old idiom is not a use of it.)
std::string StripLineComments(const std::string& source) {
    std::string out;
    out.reserve(source.size());
    for (std::size_t i = 0; i < source.size();) {
        if (source[i] == '/' && i + 1 < source.size() && source[i + 1] == '/') {
            while (i < source.size() && source[i] != '\n') ++i;
            continue;
        }
        out.push_back(source[i]);
        ++i;
    }
    return out;
}

// A ToxManager with a live Tox, or nullptr when this host cannot create one
// (no sockets in the sandbox); the caller skips rather than fails.
std::unique_ptr<ToxManager> MakeLiveManager() {
    auto manager = std::make_unique<ToxManager>();
    try {
        manager->initialize();
    } catch (...) {
        return nullptr;
    }
    return manager->getTox() != nullptr ? std::move(manager) : nullptr;
}

std::string SelfPublicKeyHex(Tox* tox) {
    uint8_t key[TOX_PUBLIC_KEY_SIZE];
    tox_self_get_public_key(tox, key);
    std::ostringstream out;
    for (uint8_t byte : key) {
        out << std::hex << (static_cast<unsigned>(byte) >> 4)
            << (static_cast<unsigned>(byte) & 0xF);
    }
    return out.str();
}

TEST(ToxSessionPinTest, AcquireRefusesWhenThereIsNoSession) {
    ToxManager manager;
    EXPECT_EQ(manager.acquireTox(), nullptr)
        << "no Tox has been created yet: the operation must refuse, not "
           "receive a handle";
}

TEST(ToxSessionPinTest, ProfileStorageKeySurvivesRekeyAndRejectsTampering) {
    const auto dir = std::filesystem::temp_directory_path() /
        ("tim2tox-storage-key-" + std::to_string(
             std::chrono::steady_clock::now().time_since_epoch().count()));
    ASSERT_TRUE(std::filesystem::create_directory(dir));
    struct RemoveDirectory {
        std::filesystem::path path;
        ~RemoveDirectory() {
            std::error_code error;
            std::filesystem::remove_all(path, error);
        }
    } remove_directory{dir};
    const auto path = (dir / "account.tox").string();
    const uint8_t first_password[] = {'o', 'l', 'd'};
    const uint8_t new_password[] = {'n', 'e', 'w'};
    const uint8_t message[] = {'s', 'e', 'c', 'r', 'e', 't'};
    std::vector<uint8_t> sealed(sizeof(message) + 40);
    auto manager = MakeLiveManager();
    if (!manager) GTEST_SKIP() << "tox_new unavailable on this host";
    EXPECT_EQ(manager->prepareProfileStorage(path), 0);
    ASSERT_TRUE(manager->rekeyAndSave(path, first_password, sizeof(first_password)));
    ASSERT_EQ(manager->prepareProfileStorage(path), 1);
    ASSERT_EQ(manager->cryptProfileStorage(1, true, message, sizeof(message),
                                          sealed.data(), sealed.size()), sealed.size());
    EXPECT_FALSE(manager->rekeyAndSave((dir / "absent" / "profile.tox").string(),
                                      new_password, sizeof(new_password)));
    EXPECT_TRUE(manager->rekeyAndSave(path, new_password, sizeof(new_password)));
    manager.reset();

    ToxManager old_password;
    old_password.setProfilePassphrase(first_password, sizeof(first_password));
    EXPECT_EQ(old_password.loadFromEx(path), ToxManager::LoadOutcome::kBadPassphrase);
    ToxManager reopened;
    reopened.setProfilePassphrase(new_password, sizeof(new_password));
    ASSERT_TRUE(reopened.loadFrom(path));
    ASSERT_EQ(reopened.prepareProfileStorage(path), 1);
    std::vector<uint8_t> plain(sizeof(message));
    ASSERT_EQ(reopened.cryptProfileStorage(1, false, sealed.data(), sealed.size(),
                                           plain.data(), plain.size()), plain.size());
    EXPECT_TRUE(std::equal(plain.begin(), plain.end(), std::begin(message)));
    EXPECT_EQ(reopened.cryptProfileStorage(2, false, sealed.data(), sealed.size(),
                                           plain.data(), plain.size()), -1);
    sealed.back() ^= 1;
    EXPECT_EQ(reopened.cryptProfileStorage(1, false, sealed.data(), sealed.size(),
                                           plain.data(), plain.size()), -1);
    sealed.back() ^= 1;

    ASSERT_TRUE(reopened.rekeyAndSave(path, nullptr, 0));
    ToxManager unprotected;
    ASSERT_TRUE(unprotected.loadFrom(path));
    ASSERT_EQ(unprotected.prepareProfileStorage(path), 1);
    EXPECT_EQ(unprotected.cryptProfileStorage(1, false, sealed.data(), sealed.size(),
                                              plain.data(), plain.size()), plain.size());
    EXPECT_TRUE(std::equal(plain.begin(), plain.end(), std::begin(message)));
}

TEST(ToxSessionPinTest, PinnedHandleOutlivesShutdown) {
    std::unique_ptr<ToxManager> manager = MakeLiveManager();
    if (!manager) GTEST_SKIP() << "tox_new unavailable on this host";

    // What an FFI entry point does at its boundary.
    std::shared_ptr<Tox> pin = manager->acquireTox();
    ASSERT_NE(pin, nullptr);
    const std::string before = SelfPublicKeyHex(pin.get());

    // ... and what UnInitSDK does meanwhile.
    manager->shutdown();

    // New callers are refused: the session is over.
    EXPECT_EQ(manager->getTox(), nullptr);
    EXPECT_EQ(manager->acquireTox(), nullptr);
    EXPECT_TRUE(manager->isShuttingDown());

    // The in-flight operation still has a LIVE instance: before the pin,
    // tox_kill() ran inside shutdown() and every tox_*() after it was a
    // use-after-free.
    ASSERT_NE(pin.get(), nullptr);
    EXPECT_EQ(SelfPublicKeyHex(pin.get()), before);
    uint8_t address[TOX_ADDRESS_SIZE];
    tox_self_get_address(pin.get(), address);

    // tox_kill() happens here, on the operation's thread.
    pin.reset();
}

TEST(ToxSessionPinTest, ShutdownDoesNotBlockOnAPinAndThePinStaysUsable) {
    std::unique_ptr<ToxManager> manager = MakeLiveManager();
    if (!manager) GTEST_SKIP() << "tox_new unavailable on this host";

    std::shared_ptr<Tox> pin = manager->acquireTox();
    ASSERT_NE(pin, nullptr);

    // Teardown must complete while the pin is held — it must not wait for the
    // operation (that is the deadlock the refcount design avoids).
    std::promise<void> shutdown_done;
    auto completion = shutdown_done.get_future();
    std::thread tearer([&] {
        manager->shutdown();
        shutdown_done.set_value();
    });
    const auto status = completion.wait_for(std::chrono::seconds(2));
    if (status != std::future_status::ready) {
        pin.reset();
    }
    tearer.join();
    ASSERT_EQ(status, std::future_status::ready)
        << "shutdown waited for an outstanding pin";

    for (int i = 0; i < 64; ++i) {
        uint8_t key[TOX_PUBLIC_KEY_SIZE];
        tox_self_get_public_key(pin.get(), key);
    }
    pin.reset();
}

TEST(ToxSessionPinTest, NextSessionIsIndependentOfAnOldPin) {
    std::unique_ptr<ToxManager> manager = MakeLiveManager();
    if (!manager) GTEST_SKIP() << "tox_new unavailable on this host";

    std::shared_ptr<Tox> old_pin = manager->acquireTox();
    ASSERT_NE(old_pin, nullptr);
    const std::string old_key = SelfPublicKeyHex(old_pin.get());
    manager->shutdown();

    // An account switch (UnInitSDK -> InitSDK) while an operation is still
    // finishing: the new session gets its own instance, the old pin keeps
    // pointing at the old one.
    try {
        manager->initialize();
    } catch (...) {
        GTEST_SKIP() << "second tox_new unavailable on this host";
    }
    std::shared_ptr<Tox> fresh = manager->acquireTox();
    ASSERT_NE(fresh, nullptr);
    EXPECT_NE(fresh.get(), old_pin.get());
    EXPECT_EQ(SelfPublicKeyHex(old_pin.get()), old_key);

    old_pin.reset();
    fresh.reset();
    manager->shutdown();
}

// The conversion itself: the entry points reachable from a thread other than
// the tox-iterate one must take a session pin, not a raw handle. (Handle*
// callbacks deliberately keep the raw idiom — they run inside tox_iterate,
// where UnInitSDK / ToxManager::shutdown defer themselves.)
TEST(ToxSessionPinTest, FfiReachableEntryPointsPinTheSession) {
    const std::string manager = ReadSource(TIM2TOX_MANAGER_SOURCE_PATH);
    const std::string header = ReadSource(TIM2TOX_MANAGER_HEADER_PATH);

    EXPECT_NE(header.find("class ToxSessionGuard"), std::string::npos);
    EXPECT_NE(header.find("ToxSessionGuard AcquireToxSession() const"),
              std::string::npos);
    EXPECT_NE(header.find("std::shared_ptr<ToxManager> tox_manager_"),
              std::string::npos)
        << "the manager must be refcounted for a guard to pin it";

    struct Section {
        const char* name;
        const char* start;
        const char* end;
    };
    const Section sections[] = {
        {"SendGroupReceipt", "int V2TIMManagerImpl::SendGroupReceipt(",
         "void V2TIMManagerImpl::HandleGroupPrivateMessage("},
        {"SendGroupPrivateTextMessage",
         "V2TIMString V2TIMManagerImpl::SendGroupPrivateTextMessage(",
         "// Send group custom message"},
        {"SendGroupCustomMessage",
         "V2TIMString V2TIMManagerImpl::SendGroupCustomMessage(",
         "void V2TIMManagerImpl::CreateGroup("},
        {"CreateGroup", "void V2TIMManagerImpl::CreateGroup(",
         "void V2TIMManagerImpl::JoinGroup("},
        {"JoinGroup", "void V2TIMManagerImpl::JoinGroup(",
         "void V2TIMManagerImpl::QuitGroup("},
        {"GetUsersInfo", "void V2TIMManagerImpl::GetUsersInfo(",
         "void V2TIMManagerImpl::SubscribeUserInfo("},
        {"SetSelfInfo", "void V2TIMManagerImpl::SetSelfInfo(",
         "void V2TIMManagerImpl::SearchUsers("},
        {"ResolveGroupPeerIdForKey",
         "Tox_Group_Peer_Number V2TIMManagerImpl::ResolveGroupPeerIdForKey(",
         "V2TIMString V2TIMManagerImpl::SendGroupPrivateTextMessage("},
        {"RejoinKnownGroups", "void V2TIMManagerImpl::RejoinKnownGroups(",
         nullptr},
    };
    for (const Section& section : sections) {
        const std::string body =
            StripLineComments(SourceSection(manager, section.start, section.end));
        EXPECT_NE(body.find("AcquireToxSession()"), std::string::npos)
            << section.name << " must pin the session at its boundary";
        EXPECT_EQ(body.find("GetToxManager()->getTox()"), std::string::npos)
            << section.name << " must not re-fetch a raw, unpinned handle";
        EXPECT_EQ(body.find("tox_manager_->"), std::string::npos)
            << section.name
            << " must not reach through the member pointer: UnInitSDK nulls it";
    }

    // JoinGroup pumps tox_iterate() on the caller's thread; a teardown that a
    // callback deferred runs when that iterate returns, so every pump must be
    // followed by a currency check (the pin keeps the memory valid, not the
    // session current).
    const std::string join = SourceSection(manager,
                                           "void V2TIMManagerImpl::JoinGroup(",
                                           "void V2TIMManagerImpl::QuitGroup(");
    EXPECT_NE(join.find("session.Expired()"), std::string::npos);
    EXPECT_NE(join.find("join_session_ended()"), std::string::npos);
}

// --- codex 2026-09-24: the conversion was incomplete in these places --------

// Finding 1. ResolveFilePeer took the guard as a LOCAL, copied the raw Tox* into
// ResolvedFilePeer and returned — destroying the pin. Every caller then did its
// file sizing, context setup and tox_file_send() on an unpinned handle, and the
// comment claiming the pin covered "friend lookup + file_send + first chunk"
// was false. The guard now lives IN the struct.
TEST(ToxSessionPinTest, TheFilePathKeepsItsPinPastResolve) {
    const std::string ffi = StripLineComments(ReadSource(TIM2TOX_FFI_SOURCE_PATH));
    const std::string resolved =
        SourceSection(ffi, "struct ResolvedFilePeer {", "bool DecodePeerPublicKey(");
    EXPECT_NE(resolved.find("ToxSessionGuard session;"), std::string::npos)
        << "ResolvedFilePeer must CARRY the pin, not a raw handle";
    EXPECT_EQ(resolved.find("Tox* tox = nullptr;"), std::string::npos)
        << "a raw Tox* member is exactly the copy that outlived the pin";

    const std::string legacy_send = SourceSection(
        ffi, "int tim2tox_ffi_send_file(", "int64_t tim2tox_ffi_send_file_tracked(");
    EXPECT_NE(legacy_send.find("SendFile(instance_id, user_id, file_path, 0)"),
              std::string::npos);
    const std::string tracked_send = SourceSection(
        ffi, "int64_t tim2tox_ffi_send_file_tracked(", "int tim2tox_ffi_send_avatar(");
    EXPECT_NE(tracked_send.find("SendFile(instance_id, user_id, file_path, transfer_id)"),
              std::string::npos);

    const std::string file = SourceSection(
        ffi, "static int SendFile(", "int tim2tox_ffi_send_file(");
    const std::string avatar = SourceSection(
        ffi, "int tim2tox_ffi_send_avatar(", "int tim2tox_ffi_delete_avatar(");
    EXPECT_NE(file.find("DispatchFileOffer(peer, TOX_FILE_KIND_DATA"),
              std::string::npos);
    EXPECT_NE(avatar.find("DispatchFileOffer(peer, TOX_FILE_KIND_AVATAR"),
              std::string::npos);

    const std::string offer =
        SourceSection(ffi, "int DispatchFileOffer(", "static int SendFile(");
    const size_t release_pin = offer.find("peer.session = {};");
    const size_t iterate_lock = offer.find("manager->lockIterate()");
    const size_t get_tox = offer.find("manager->getTox()");
    ASSERT_NE(get_tox, std::string::npos);
    EXPECT_LT(release_pin, iterate_lock);
    EXPECT_LT(iterate_lock, get_tox);
    EXPECT_NE(offer.find("manager->isAdmissionClosed()"), std::string::npos);

    const std::string delete_avatar = SourceSection(
        ffi, "int tim2tox_ffi_delete_avatar(", "int tim2tox_ffi_iterate_current_instance(");
    EXPECT_NE(delete_avatar.find("peer.tox()"), std::string::npos);
    EXPECT_NE(delete_avatar.find("peer.session_ended()"), std::string::npos);
}

// Finding 4. Two Dart-exposed entry points still used unpinned managers: one
// null-checked GetToxManager() and then dereferenced a SECOND lookup, the other
// retained the raw ToxManager* across the call.
TEST(ToxSessionPinTest, TheLastTwoFfiEntryPointsPinTheirManager) {
    const std::string ffi = StripLineComments(ReadSource(TIM2TOX_FFI_SOURCE_PATH));
    struct Entry {
        const char* name;
        const char* start;
        const char* end;
    };
    const Entry entries[] = {
        {"group_wire_ready", "int tim2tox_ffi_group_wire_ready(",
         "int tim2tox_ffi_send_group_action("},
        {"get_friend_connection_status", "int tim2tox_ffi_get_friend_connection_status(",
         "#ifdef BUILD_TOXAV"},
    };
    for (const Entry& entry : entries) {
        const std::string body = SourceSection(ffi, entry.start, entry.end);
        EXPECT_NE(body.find("AcquireToxSession()"), std::string::npos)
            << entry.name << " is reachable from Dart and must pin the session";
        EXPECT_EQ(body.find("GetToxManager()"), std::string::npos)
            << entry.name << " must not reach for the unpinned manager";
    }
}

// Finding 3. Pinning keeps the memory valid; it does not make the session
// current. A logout that stops the event thread mid-send leaves the fragments
// on an instance nothing will ever iterate, so OnSuccess would be a lie.
TEST(ToxSessionPinTest, C2CSendRejectsAnEndedSession) {
    const std::string manager = ReadSource(TIM2TOX_MANAGER_SOURCE_PATH);
    const std::string body = StripLineComments(SourceSection(
        manager, "V2TIMString V2TIMManagerImpl::SendC2CTextMessage(",
        "V2TIMString V2TIMManagerImpl::SendC2CCustomMessage("));
    EXPECT_NE(body.find("AcquireToxSession()"), std::string::npos);
    // Once before the send loop, once before the result is published.
    std::size_t checks = 0;
    for (std::size_t at = body.find("session.Expired()"); at != std::string::npos;
         at = body.find("session.Expired()", at + 1)) {
        ++checks;
    }
    EXPECT_GE(checks, 2u)
        << "the send must be refused both before it starts and before its "
           "success is published";
}

// Finding 5. HandleGroupSelfJoin dereferenced a raw manager, and CreateGroup
// invokes it MANUALLY from the FFI caller's thread after the inner guard ended
// — outside IterateReentryScope, so teardown does not defer there.
TEST(ToxSessionPinTest, ManualSelfJoinRunsOnAPinnedSession) {
    const std::string manager = ReadSource(TIM2TOX_MANAGER_SOURCE_PATH);
    const std::string body = StripLineComments(SourceSection(
        manager, "void V2TIMManagerImpl::HandleGroupSelfJoin(",
        "void V2TIMManagerImpl::HandleGroupJoinFail("));
    EXPECT_NE(body.find("AcquireToxSession()"), std::string::npos)
        << "the handler itself must pin, so every manual call site is covered";
    EXPECT_EQ(body.find("GetToxManager()->"), std::string::npos)
        << "no raw manager dereference may remain in the handler";

    const std::string group_manager =
        StripLineComments(ReadSource(TIM2TOX_GROUP_MANAGER_SOURCE_PATH));
    const std::string create = SourceSection(
        group_manager, "void V2TIMGroupManagerImpl::CreateGroup(",
        "void V2TIMGroupManagerImpl::GetGroupsInfo(");
    EXPECT_NE(create.find("AcquireToxSession()"), std::string::npos)
        << "the outer create must pin for its whole span";
    EXPECT_EQ(create.find("GetToxManagerFromImpl(manager_impl_)->"), std::string::npos)
        << "the create path must not re-fetch a raw manager per call";
    EXPECT_NE(create.find("session.Expired()"), std::string::npos)
        << "a create finished after a logout must not publish a self-join";
    // A create whose session ended is still a create: the group exists in Tox
    // and in the profile, so it is reported as done and only the session-scoped
    // publication is skipped. Answering OnError instead invited a retry that
    // created a second group (codex 2026-09-26).
    EXPECT_EQ(create.find("session ended during group creation"), std::string::npos)
        << "a committed create must not be reported as a failure";
}

// Finding 2. tox_get_savedata_size() and tox_get_savedata() take toxcore's
// (non-recursive) instance mutex separately, so a mutation landing between them
// makes toxcore write more bytes than the buffer we sized. The save therefore
// quiesces the mutators Tim2Tox owns: tox_iterate and every pin.
TEST(ToxSessionPinTest, SaveDataWaitsForAnInFlightOperation) {
    std::unique_ptr<ToxManager> manager = MakeLiveManager();
    if (!manager) GTEST_SKIP() << "tox_new unavailable on this host";

    // An operation on another thread that could still enlarge the savedata.
    std::shared_ptr<Tox> pin = manager->acquireTox();
    ASSERT_NE(pin, nullptr);

    std::promise<bool> result;
    auto saved = result.get_future();
    std::thread saver([&] { result.set_value(!manager->getSaveData().empty()); });

    const auto deadline = std::chrono::steady_clock::now() + std::chrono::seconds(2);
    bool quiescing = false;
    do {
        quiescing = ToxManagerSaveTestAccess::IsQuiescing(*manager);
        if (quiescing || saved.wait_for(std::chrono::milliseconds(1)) == std::future_status::ready) {
            break;
        }
    } while (std::chrono::steady_clock::now() < deadline);
    EXPECT_TRUE(quiescing) << "the saver never closed the admission gate";
    EXPECT_EQ(saved.wait_for(std::chrono::seconds(0)), std::future_status::timeout)
        << "the save read the savedata while a mutator was still in flight";

    pin.reset();
    saver.join();
    EXPECT_TRUE(saved.get());
}

// ... and it must NOT wait for a pin the saving thread holds itself: a profile
// save reached from a tox callback on the manually-iterating FFI thread would
// otherwise stall for the whole quiesce timeout and then skip the save.
TEST(ToxSessionPinTest, SaveDataDoesNotWaitForItsOwnPin) {
    std::unique_ptr<ToxManager> manager = MakeLiveManager();
    if (!manager) GTEST_SKIP() << "tox_new unavailable on this host";

    std::shared_ptr<Tox> pin = manager->acquireTox();
    ASSERT_NE(pin, nullptr);

    const auto started = std::chrono::steady_clock::now();
    const std::vector<uint8_t> data = manager->getSaveData();
    const auto elapsed = std::chrono::steady_clock::now() - started;

    EXPECT_FALSE(data.empty());
    EXPECT_LT(elapsed, std::chrono::seconds(2))
        << "a save on the pin's own thread waited for itself";
}

// The poll loop is the one hot caller of the pin-then-iterate order, and the
// thing that made the stall above happen on ordinary use: it must keep the
// ToxManager alive across the iterate WITHOUT still holding the Tox pin.
TEST(ToxSessionPinTest, PollLoopDoesNotHoldAPinAcrossTheIterate) {
    const std::string ffi = StripLineComments(ReadSource(TIM2TOX_FFI_SOURCE_PATH));
    const std::string loop =
        SourceSection(ffi, "int tim2tox_ffi_iterate_current_instance(",
                      "extern \"C\" uint64_t tim2tox_virtual_time_cb(");
    ASSERT_FALSE(loop.empty()) << "the poll loop moved; update this test";
    EXPECT_EQ(loop.find("session.manager()->iterate("), std::string::npos)
        << "iterating through the guard holds the pin across the iterate";
    EXPECT_NE(loop.find("manager_shared()"), std::string::npos)
        << "the loop must keep the manager, not the pin, across the iterate";
}

// The lock order the quiesce has to survive: a caller holds a pin and THEN
// waits for iterate_mutex_ (the FFI poll loop did exactly that every round).
// A saver that took iterate_mutex_ first would hold the lock that caller is
// waiting for while waiting for its pin — so every save overlapping the poll
// loop burned the full timeout and was skipped (codex 2026-09-26). Quiescing
// before taking the iterate lock holds nothing while waiting, so the pin
// holder always gets through.
TEST(ToxSessionPinTest, SaveDataDoesNotStallAgainstAPinnedIterateLock) {
    std::unique_ptr<ToxManager> manager = MakeLiveManager();
    if (!manager) GTEST_SKIP() << "tox_new unavailable on this host";

    std::atomic<bool> pinned{false};
    std::atomic<bool> got_iterate{false};
    std::thread worker([&] {
        std::shared_ptr<Tox> pin = manager->acquireTox();
        EXPECT_NE(pin, nullptr);
        pinned.store(true, std::memory_order_release);
        // Let the saver reach its quiesce, then do what the poll loop does:
        // take the iterate lock while still holding the pin.
        std::this_thread::sleep_for(std::chrono::milliseconds(300));
        {
            auto iterate_lock = manager->lockIterate();
            got_iterate.store(true, std::memory_order_release);
            std::this_thread::sleep_for(std::chrono::milliseconds(50));
        }
        pin.reset();
    });
    while (!pinned.load(std::memory_order_acquire)) {
        std::this_thread::sleep_for(std::chrono::milliseconds(1));
    }

    const auto started = std::chrono::steady_clock::now();
    const std::vector<uint8_t> data = manager->getSaveData();
    const auto elapsed = std::chrono::steady_clock::now() - started;
    worker.join();

    EXPECT_TRUE(got_iterate.load(std::memory_order_acquire))
        << "the pinned caller never got the iterate lock";
    EXPECT_FALSE(data.empty())
        << "the save was skipped: it deadlocked against a pinned iterate until "
           "the quiesce timed out";
    EXPECT_LT(elapsed, ToxManager::kSaveQuiesceTimeout)
        << "the save waited out a timeout it should never have hit";
}

// The residual cycle the quiesce order cannot break: a save reached from a tox
// callback owns iterate_mutex_, so a pin holder waiting for that mutex can only
// let go once the callback returns. Such a save is DEFERRED to the end of the
// iterate rather than left to time out.
TEST(ToxSessionPinTest, SaveFromInsideAnIterateIsDeferredNotStalled) {
    const std::string manager = StripLineComments(ReadSource(TIM2TOX_TOX_MANAGER_SOURCE_PATH));
    const std::string save = SourceSection(manager, "bool ToxManager::saveTo(",
                                           "bool ToxManager::loadFrom(");
    ASSERT_FALSE(save.empty());
    const std::size_t owner_check = save.find("isIterateOwner()");
    const std::size_t defer = save.find("IterateReentryScope::Defer");
    const std::size_t quiesce = save.find("getSaveData(");
    ASSERT_NE(owner_check, std::string::npos)
        << "a save on the iterating thread must be recognised";
    ASSERT_NE(defer, std::string::npos)
        << "it must be deferred to the end of the iterate";
    ASSERT_NE(quiesce, std::string::npos);
    EXPECT_LT(defer, quiesce)
        << "the deferral has to happen BEFORE the quiesce it cannot win";
    // A strong reference for the deferred run: the deferred work happens after
    // iterate_mutex_ is released, so a weak liveness token alone can be locked
    // just as a teardown starts destroying the manager.
    EXPECT_NE(save.find("weak_from_this()"), std::string::npos)
        << "the deferred save must hold the manager alive while it runs";
    // ...and the caller must be able to tell a queued save from a written one.
    EXPECT_NE(save.find("*queued = true"), std::string::npos)
        << "a deferred save must not be reported as durable";
    // The teardown save gets the longer quiesce budget: it is the save an
    // in-flight operation (a group create racing logout) has to land in, and
    // there is no later save to retry.
    EXPECT_NE(save.find("kFinalSaveQuiesceAttempts"), std::string::npos)
        << "the final save must get more than the ordinary quiesce budget";
    const std::string uninit = StripLineComments(SourceSection(
        ReadSource(TIM2TOX_MANAGER_SOURCE_PATH), "void V2TIMManagerImpl::UnInitSDK(",
        "void V2TIMManagerImpl::SaveToxProfile("));
    EXPECT_NE(uninit.find("/*final_save=*/true"), std::string::npos)
        << "the logout save must ask for the final-save budget";
}

// Admission order: a pin must be COUNTED before its holder can read the Tox
// handle, or a save can quiesce against a count of zero while an operation is
// already under way with the handle in hand (codex 2026-09-26).
TEST(ToxSessionPinTest, AcquireCountsThePinBeforeItReadsTheHandle) {
    const std::string manager = StripLineComments(ReadSource(TIM2TOX_TOX_MANAGER_SOURCE_PATH));
    const std::string acquire = SourceSection(manager, "std::shared_ptr<Tox> ToxManager::acquireTox(",
                                              "ToxManager::SaveQuiesce::SaveQuiesce(");
    ASSERT_FALSE(acquire.empty());
    const std::size_t admit = acquire.find("++state->count");
    const std::size_t read_handle = acquire.find("tox = tox_;");
    ASSERT_NE(admit, std::string::npos);
    ASSERT_NE(read_handle, std::string::npos);
    EXPECT_LT(admit, read_handle)
        << "the handle must not be read before the pin is admitted";
    EXPECT_NE(acquire.find("AdmissionRelease"), std::string::npos)
        << "an admitted pin must be released on every failure path";
}

// Admission closes for good at teardown, BEFORE the final save, so no operation
// can be admitted between that save's snapshot and the shutdown and then do work
// nothing will ever persist (codex 2026-09-26).
TEST(ToxSessionPinTest, ClosedAdmissionRefusesNewPinsAndLogoutClosesItFirst) {
    std::unique_ptr<ToxManager> manager = MakeLiveManager();
    if (!manager) GTEST_SKIP() << "tox_new unavailable on this host";

    std::shared_ptr<Tox> before = manager->acquireTox();
    EXPECT_NE(before, nullptr);
    manager->closeAdmission();
    // The pin taken earlier stays valid — the final save is waiting for exactly
    // that work — and the thread holding it may still nest, so an operation
    // already under way is not broken half-way through.
    EXPECT_NE(before, nullptr);
    std::shared_ptr<Tox> nested = manager->acquireTox();
    EXPECT_NE(nested, nullptr) << "an admitted operation must still be able to nest";
    nested.reset();
    // Another thread, which holds nothing, is refused.
    std::atomic<bool> other_got_a_pin{true};
    std::thread other([&] {
        other_got_a_pin.store(manager->acquireTox() != nullptr, std::memory_order_release);
    });
    other.join();
    EXPECT_FALSE(other_got_a_pin.load(std::memory_order_acquire))
        << "a pin was handed out after admission closed";
    before.reset();
    std::atomic<bool> later_got_a_pin{true};
    std::thread later([&] {
        later_got_a_pin.store(manager->acquireTox() != nullptr, std::memory_order_release);
    });
    later.join();
    EXPECT_FALSE(later_got_a_pin.load(std::memory_order_acquire))
        << "closing is irreversible";
    // ...and the savedata is still readable, so the final save can run.
    EXPECT_FALSE(manager->getSaveData().empty());

    const std::string uninit = StripLineComments(SourceSection(
        ReadSource(TIM2TOX_MANAGER_SOURCE_PATH), "void V2TIMManagerImpl::UnInitSDK(",
        "void V2TIMManagerImpl::SaveToxProfile("));
    const std::size_t close_at = uninit.find("closeAdmission()");
    const std::size_t save_at = uninit.find("saveTo(save_path");
    ASSERT_NE(close_at, std::string::npos) << "logout must close admission";
    ASSERT_NE(save_at, std::string::npos);
    EXPECT_LT(close_at, save_at) << "admission must close BEFORE the final save";
}

// The receipt budget needs BOTH halves: a per-sender window (so one member is
// bounded) and a shared ceiling (so 1024 of them multiplying does not become two
// million forwards a minute, each costing Dart two history scans). The shared one
// is charged SECOND, so a flooder is bounded to its own window before it can
// spend from the pool (codex 2026-09-27).
TEST(ToxSessionPinTest, GroupReceiptsAreCappedPerSenderAndGlobally) {
    const std::string manager = StripLineComments(ReadSource(TIM2TOX_MANAGER_SOURCE_PATH));
    const std::string handler = SourceSection(
        manager, "void V2TIMManagerImpl::HandleGroupCustomPrivatePacket(",
        "int V2TIMManagerImpl::SendGroupReceipt(");
    ASSERT_FALSE(handler.empty());
    const std::size_t per_sender = handler.find("TakeGroupSenderReceiptBudgetLocked");
    const std::size_t global = handler.find("kMaxGroupReceiptsGlobal");
    const std::size_t replay = handler.find("seen_group_receipts_.count");
    const std::size_t hand_off = handler.find("NotifyGroupActionMessage");
    ASSERT_NE(per_sender, std::string::npos);
    ASSERT_NE(global, std::string::npos) << "the shared ceiling must be charged";
    ASSERT_NE(replay, std::string::npos);
    ASSERT_NE(hand_off, std::string::npos);
    EXPECT_LT(per_sender, global)
        << "the sender's own window must be charged before the shared pool";
    EXPECT_LT(global, replay) << "both budgets precede the replay insert";
    EXPECT_LT(global, hand_off) << "both budgets precede the Dart hand-off";
    // The global window is its own, not the proofs': a receipt flood must not
    // spend the budget a challenged member's proof needs.
    EXPECT_NE(handler.find("group_receipt_rate_global_"), std::string::npos);
    EXPECT_EQ(handler.find("identity_rate_global_"), std::string::npos)
        << "receipts must not charge the proof budget's global window";

    // Both caps carry a written derivation, and the per-sender one is no longer
    // the number derived from the unclaimed markGroupMessageAsRead path.
    const std::string raw = ReadSource(TIM2TOX_MANAGER_SOURCE_PATH);
    EXPECT_NE(raw.find("1000 + 50 + 120 + 200 = 1370"), std::string::npos)
        << "the per-sender cap must state what it was derived from";
    EXPECT_NE(raw.find("honest worst case"), std::string::npos)
        << "the global cap must state what it was derived from";
    EXPECT_EQ(raw.find("kMaxGroupReceiptsPerSender = 4096"), std::string::npos)
        << "the stale cap was derived from a path that now claims its rows";
    // Reset with the other windows on an account switch, or the next account
    // inherits a spent budget.
    const std::string reset = SourceSection(
        manager, "identity_rate_global_ = IdentityRateWindow{};", "mm6_diag_");
    EXPECT_NE(reset.find("group_receipt_rate_global_ = IdentityRateWindow{};"),
              std::string::npos)
        << "the shared receipt window must be reset per account";
}

// A pin taken while a save is quiescing must wait for it, which is what makes
// the size/copy pair atomic.
TEST(ToxSessionPinTest, SaveDataBlocksNewPinsWhileItReads) {
    std::unique_ptr<ToxManager> manager = MakeLiveManager();
    if (!manager) GTEST_SKIP() << "tox_new unavailable on this host";

    std::shared_ptr<Tox> blocker = manager->acquireTox();
    ASSERT_NE(blocker, nullptr);

    std::atomic<bool> save_running{false};
    std::thread saver([&] {
        save_running.store(true, std::memory_order_release);
        (void)manager->getSaveData();
    });
    while (!save_running.load(std::memory_order_acquire)) {
        std::this_thread::sleep_for(std::chrono::milliseconds(1));
    }
    std::this_thread::sleep_for(std::chrono::milliseconds(100));

    std::atomic<bool> pinned{false};
    std::thread latecomer([&] {
        std::shared_ptr<Tox> late = manager->acquireTox();
        pinned.store(late != nullptr, std::memory_order_release);
    });
    std::this_thread::sleep_for(std::chrono::milliseconds(150));
    EXPECT_FALSE(pinned.load(std::memory_order_acquire))
        << "a new operation started while the save was quiescing";

    blocker.reset();
    saver.join();
    latecomer.join();
    EXPECT_TRUE(pinned.load(std::memory_order_acquire));
}

// The MM-6 caps must agree: the issuing side may never create more unexpired
// challenges for one (group, member) than HandleGroupIdentityProof scans, and a
// received proof must be metered by its authenticated sender BEFORE the scan.
TEST(ToxSessionPinTest, Mm6ProofWorkIsMeteredAndTheCandidateSetCannotOverflow) {
    const std::string manager = ReadSource(TIM2TOX_MANAGER_SOURCE_PATH);

    const std::string issue = StripLineComments(SourceSection(
        manager, "void V2TIMManagerImpl::IssueIdentityChallenges(",
        "void V2TIMManagerImpl::HandleGroupIdentityAnnouncement("));
    EXPECT_NE(issue.find("pending_for_member >= kMaxClaimantsPerDigest"), std::string::npos)
        << "without a per-(group, member) cap the verifier truncates the "
           "candidate set in hash order and can drop the honest asker";

    const std::string proof = StripLineComments(SourceSection(
        manager, "void V2TIMManagerImpl::HandleGroupIdentityProof(",
        "std::string V2TIMManagerImpl::FriendForGroupMemberKey("));
    const std::size_t meter = proof.find("TakeGroupSenderProofBudgetLocked");
    const std::size_t record = proof.find("last_proof_payload_hex");
    const std::size_t scan = proof.find("for (const auto& [nonce_hex, pending]");
    const std::size_t cheap_gate = proof.find("HasPendingChallengeForSenderLocked");
    ASSERT_NE(cheap_gate, std::string::npos)
        << "an unchallenged sender must be dropped before it can reserve one of "
           "the bounded per-sender metering windows";
    EXPECT_LT(cheap_gate, meter);
    ASSERT_NE(meter, std::string::npos)
        << "a received proof must be charged to its authenticated NGC sender";
    ASSERT_NE(record, std::string::npos);
    ASSERT_NE(scan, std::string::npos);
    // The payload hex is recorded BEFORE the meter, on purpose: the packet is
    // fixed-size (rejected at entry otherwise), so it is one bounded 200-byte
    // conversion, and the "is the payload really opaque to a member that was
    // merely named?" diagnostic can only answer that if it sees the proofs
    // NOBODY challenged for — which is exactly what the gates below drop.
    EXPECT_LT(record, meter)
        << "the payload diagnostic must see dropped proofs too";
    EXPECT_NE(proof.find("length != kIdentityProofPacketSize"), std::string::npos)
        << "recording before the meter is only bounded because the packet size "
           "is validated at entry";
    // What must stay behind a gate is the state and the crypto.
    EXPECT_LT(meter, scan)
        << "scanning the pending challenges is work an unchallenged member got "
           "for free";
    EXPECT_NE(proof.find("DropStaleChallengesForMemberLocked"), std::string::npos)
        << "askers that no longer claim the member only occupy scan slots";
    EXPECT_NE(proof.find("kMaxProofVerifiesGlobal"), std::string::npos)
        << "the global crypto cap stays";

    // A friend going offline must take its pending challenges with its claims;
    // leaving them behind is what let hostile claimants starve an honest one.
    const std::string offline = StripLineComments(SourceSection(
        manager, "void V2TIMManagerImpl::NoteFriendConnectionForIdentity(",
        "void V2TIMManagerImpl::PurgeFriendIdentityState("));
    EXPECT_NE(offline.find("pending_identity_challenges_.erase"), std::string::npos)
        << "an offline friend cannot answer a challenge; the entry must go";
}

// The same conversion, applied to the three per-feature managers. CreateGroup
// (above) was converted first and the shape spread from there; these eleven
// entry points were still doing
//
//     ToxManager* m = GetToxManager();            // or GetToxManagerFromImpl(...)
//     Tox* tox = m->getTox();                     // raw, unpinned
//     ... a SEQUENCE of tox_*() / ToxManager calls ...
//
// which is the exact use-after-free the guard exists for: it is the SEQUENCE
// that matters, because a concurrent UnInitSDK can tox_kill() the instance
// between two of its calls. Several of them additionally re-fetched a raw
// ToxManager* inside their loops (GetGroupMemberList did it five times), so one
// operation could straddle two different sessions' managers.
TEST(ToxSessionPinTest, PerFeatureManagersPinTheirWholeCallSequence) {
    const std::string group =
        StripLineComments(ReadSource(TIM2TOX_GROUP_MANAGER_SOURCE_PATH));
    const std::string friendship =
        StripLineComments(ReadSource(TIM2TOX_FRIENDSHIP_MANAGER_SOURCE_PATH));
    const std::string conversation =
        StripLineComments(ReadSource(TIM2TOX_CONVERSATION_MANAGER_SOURCE_PATH));

    struct Site {
        const char* name;
        const std::string* source;
        const char* start;
        const char* end;
        // The raw-fetch spelling THIS function used; it must be gone.
        const char* banned;
        // Also banned, where the function has no legitimate remaining use of
        // it. The four group-manager sites keep CreateGroup's `tox_manager ?
        // tox_manager->getTox() : nullptr` tail for the (test-only) manager_impl
        // == nullptr shape, which is the one path with no session to pin, so
        // they are exempt from this one — their `banned` entry above is what
        // proves the real path goes through the guard.
        const char* also_banned;
    };
    const Site sites[] = {
        // --- group manager -------------------------------------------------
        {"GetGroupMemberList", &group,
         "void V2TIMGroupManagerImpl::GetGroupMemberList(",
         "void V2TIMGroupManagerImpl::GetGroupMembersInfo(",
         "GetToxManagerFromImpl(target_manager_impl)", nullptr},
        {"GetGroupMembersInfo", &group,
         "void V2TIMGroupManagerImpl::GetGroupMembersInfo(",
         "void V2TIMGroupManagerImpl::SearchGroupMembers(",
         "GetToxManagerFromImpl(manager_impl_)", nullptr},
        {"QuitGroup", &group, "void V2TIMGroupManagerImpl::QuitGroup(",
         "void V2TIMGroupManagerImpl::DismissGroup(",
         "GetToxManagerFromImpl(manager_impl_)", nullptr},
        {"SetGroupMemberInfo", &group,
         "void V2TIMGroupManagerImpl::SetGroupMemberInfo(",
         "void V2TIMGroupManagerImpl::MuteGroupMember(",
         "GetToxManagerFromImpl(manager_impl_)", nullptr},
        // ResolveGroupName is the pin holder for the GetLiveGroupName helper
        // (asserted separately below).
        {"ResolveGroupName", &group,
         "std::string V2TIMGroupManagerImpl::ResolveGroupName(",
         "void V2TIMGroupManagerImpl::ClearAllState(",
         "GetLiveGroupName(manager_impl_", "->getTox()"},
        // --- friendship manager --------------------------------------------
        {"GetFriendList", &friendship,
         "void V2TIMFriendshipManagerImpl::GetFriendList(",
         "void V2TIMFriendshipManagerImpl::GetFriendsInfo(", "GetToxManager()",
         "->getTox()"},
        {"GetFriendsInfo", &friendship,
         "void V2TIMFriendshipManagerImpl::GetFriendsInfo(",
         "void V2TIMFriendshipManagerImpl::SetFriendInfo(", "GetToxManager()",
         "->getTox()"},
        {"SearchFriends", &friendship,
         "void V2TIMFriendshipManagerImpl::SearchFriends(",
         "void V2TIMFriendshipManagerImpl::AddFriend(", "GetToxManager()",
         "->getTox()"},
        {"AddFriend", &friendship, "void V2TIMFriendshipManagerImpl::AddFriend(",
         "void V2TIMFriendshipManagerImpl::DeleteFromFriendList(",
         "GetToxManager()", "->getTox()"},
        {"DeleteFromFriendList", &friendship,
         "void V2TIMFriendshipManagerImpl::DeleteFromFriendList(",
         "void V2TIMFriendshipManagerImpl::CheckFriend(", "GetToxManager()",
         "->getTox()"},
        // --- conversation manager ------------------------------------------
        {"RefreshConversationCache", &conversation,
         "void V2TIMConversationManagerImpl::RefreshConversationCache(",
         "void V2TIMConversationManagerImpl::DeleteConversation(",
         "GetToxManager()", "->getTox()"},
        {"GetConversation", &conversation,
         "void V2TIMConversationManagerImpl::GetConversation(const V2TIMString& conversationID,",
         "void V2TIMConversationManagerImpl::GetConversationList(const V2TIMStringVector&",
         "GetToxManager()", "->getTox()"},
    };
    for (const Site& site : sites) {
        const std::string body =
            SourceSection(*site.source, site.start, site.end);
        EXPECT_NE(body.find("AcquireToxSession()"), std::string::npos)
            << site.name << " is reachable from the FFI surface and must pin the "
                            "session for its whole call sequence";
        EXPECT_EQ(body.find(site.banned), std::string::npos)
            << site.name << " must not re-fetch an unpinned manager (" << site.banned
            << ")";
        if (site.also_banned != nullptr) {
            EXPECT_EQ(body.find(site.also_banned), std::string::npos)
                << site.name << " must read the handle through the pin: "
                << site.also_banned << " is a raw re-fetch";
        }
        // ORDER, not just presence: the pin must be taken before the first
        // toxcore call, so a guard acquired half-way down (leaving the earlier
        // calls unpinned, which is how several of these were half-converted)
        // still fails. A source assertion cannot prove the guard stays in
        // SCOPE — that is what the runtime tests above the source ones are for —
        // but it can prove nothing touches Tox ahead of it.
        //
        // The probe includes GetLiveGroupName(, the pinned helper, because
        // ResolveGroupName reaches toxcore ONLY through it — without that entry
        // the order check found nothing to compare against and passed vacuously
        // for that one site (codex 2026-09-26). A section where no probe hits is
        // therefore a FAILURE, not a skip: it means this list has gone stale
        // against the code.
        const std::size_t pin = body.find("AcquireToxSession()");
        std::size_t first_tox_reach = std::string::npos;
        for (const char* probe : {"tox_self_", "tox_friend_", "tox_group_",
                                  "tox_conference_", "GetLiveGroupName("}) {
            first_tox_reach = std::min(first_tox_reach, body.find(probe));
        }
        EXPECT_NE(first_tox_reach, std::string::npos)
            << site.name << " reaches toxcore by a spelling this test does not "
                            "probe for; the order check would pass vacuously";
        if (first_tox_reach != std::string::npos) {
            EXPECT_LT(pin, first_tox_reach)
                << site.name << " reaches toxcore before it pins the session";
        }
    }

    // The helper must not re-fetch behind its caller's pin: it takes the pinned
    // handle, and ResolveGroupName holds the pin across the whole helper.
    // NOTE: `group` has already had its // comments stripped, so every marker
    // here must be CODE (the old banner-comment end marker would never match).
    const std::string live = SourceSection(
        group, "static std::string GetLiveGroupName(",
        "void V2TIMGroupManagerImpl::CreateGroup(");
    EXPECT_NE(live.find("GetLiveGroupName(Tox* tox"), std::string::npos)
        << "the helper must take the caller's pinned Tox*, not a V2TIMManagerImpl* "
           "it re-resolves";
    EXPECT_EQ(live.find("GetToxManagerFromImpl("), std::string::npos)
        << "re-fetching inside the helper defeats the caller's pin";
    const std::string resolve =
        SourceSection(group, "std::string V2TIMGroupManagerImpl::ResolveGroupName(",
                      "void V2TIMGroupManagerImpl::ClearAllState(");
    EXPECT_NE(resolve.find("GetLiveGroupName(session.tox()"), std::string::npos)
        << "the caller must hand the helper the PINNED handle";

    // Two of these both commit something in Tox and then publish it. Pinning
    // keeps the memory valid; it does not make the session current, so the
    // session-scoped publication (listeners, profile save, conversation cache —
    // all of which belong to the account that just left) is skipped when the
    // guard's epoch is stale. The operation itself stays a SUCCESS: it happened,
    // and answering OnError invites a retry that duplicates it (CreateGroup's
    // rule).
    struct Publisher {
        const char* name;
        const char* start;
        const char* end;
    };
    const Publisher publishers[] = {
        {"AddFriend", "void V2TIMFriendshipManagerImpl::AddFriend(",
         "void V2TIMFriendshipManagerImpl::DeleteFromFriendList("},
        {"DeleteFromFriendList",
         "void V2TIMFriendshipManagerImpl::DeleteFromFriendList(",
         "void V2TIMFriendshipManagerImpl::CheckFriend("},
    };
    for (const Publisher& publisher : publishers) {
        const std::string body =
            SourceSection(friendship, publisher.start, publisher.end);
        // At least TWICE, and that is the point: the listener notification runs
        // SYNCHRONOUSLY on this thread, so a listener can log out (and log back
        // in) inside it — the pin does not stop a same-thread teardown. One
        // check before the notification would still let the profile save and the
        // cache refresh after it land on the NEXT session (codex 2026-09-26).
        std::size_t checks = 0;
        for (std::size_t at = body.find("session.Expired()"); at != std::string::npos;
             at = body.find("session.Expired()", at + 1)) {
            ++checks;
        }
        EXPECT_GE(checks, 2u)
            << publisher.name
            << " must re-check currency after the synchronous notification, not "
               "only before it";
        EXPECT_NE(body.find("OnSuccess"), std::string::npos)
            << publisher.name
            << " must still report a committed operation as done";
    }

    // QuitGroup publishes the same way, and its Dart notification carries the
    // session stamp the handler filters on. That stamp must come from the PIN:
    // the DeleteConversation just above it fires OnConversationDeleted
    // listeners synchronously, and a fresh GetSessionEpoch() read after one of
    // them switched accounts would stamp this quit with the NEW session's epoch
    // — exactly what the stamp exists to prevent (codex 2026-09-26).
    const std::string quit = SourceSection(
        group, "void V2TIMGroupManagerImpl::QuitGroup(",
        "void V2TIMGroupManagerImpl::DismissGroup(");
    EXPECT_NE(quit.find("session.epoch()"), std::string::npos)
        << "the quit notification must be stamped with the pinned session";
    EXPECT_EQ(quit.find("GetSessionEpoch()"), std::string::npos)
        << "a fresh epoch read can pick up the session that REPLACED this one";
    EXPECT_NE(quit.find("session.Expired()"), std::string::npos)
        << "the conversation-cache cleanup belongs to the session that owned the "
           "group";
}

// Inbound group receipts and MM-6 identity proofs are both metered per
// authenticated NGC sender, and both tables are BOUNDED — so sharing one table
// made them each other's DoS: across public groups, kMaxProofVerifySenders
// distinct member keys can each send one structurally valid receipt with an
// invented msgID, fill the shared table, and have it refuse both the next
// honest reader's receipt AND a challenged member's proof until the entries
// expire (codex 2026-09-26). Separate tables, separate caps, both pruned.
TEST(ToxSessionPinTest, GroupReceiptMeterHasItsOwnTableAndCannotStarveTheProofBudget) {
    const std::string manager = ReadSource(TIM2TOX_MANAGER_SOURCE_PATH);
    const std::string header = ReadSource(TIM2TOX_MANAGER_HEADER_PATH);

    // 1. The receipt meter must key into its OWN table with its OWN cap.
    const std::string meter = StripLineComments(SourceSection(
        manager, "bool V2TIMManagerImpl::TakeGroupSenderReceiptBudgetLocked(",
        "void V2TIMManagerImpl::DropStaleChallengesForMemberLocked("));
    ASSERT_FALSE(meter.empty())
        << "TakeGroupSenderReceiptBudgetLocked moved or was renamed; this test "
           "would pass vacuously";
    EXPECT_NE(meter.find("group_receipt_rate_by_sender_"), std::string::npos)
        << "receipts must be metered in their own bounded table";
    EXPECT_EQ(meter.find("identity_rate_by_group_sender_"), std::string::npos)
        << "sharing the proof table lets a receipt flood fill it and starve the "
           "MM-6 proofs";
    EXPECT_EQ(meter.find("kMaxProofVerifySenders"), std::string::npos)
        << "the receipt table must not be sized by the proof table's cap";
    EXPECT_NE(meter.find("kMaxGroupReceiptSenders"), std::string::npos)
        << "the receipt table needs its own fill-up bound";
    // Fail-closed on a full table, as on the proof side.
    EXPECT_NE(meter.find("return false"), std::string::npos)
        << "a full receipt table must refuse rather than grow without bound";
    // And the proof meter must still be the one keeping the proof table.
    const std::string proof_meter = StripLineComments(SourceSection(
        manager, "bool V2TIMManagerImpl::TakeGroupSenderProofBudgetLocked(",
        "bool V2TIMManagerImpl::TakeGroupSenderReceiptBudgetLocked("));
    ASSERT_FALSE(proof_meter.empty());
    EXPECT_NE(proof_meter.find("identity_rate_by_group_sender_"), std::string::npos)
        << "the proof budget keeps the identity table; the two must not be merged "
           "back together";
    EXPECT_EQ(proof_meter.find("group_receipt_rate_by_sender_"), std::string::npos)
        << "the proof budget must not spend the receipt table either";

    // 2. A table nobody prunes is a leak, and the fail-closed refusal above
    //    only drains because of this loop.
    const std::string prune = StripLineComments(SourceSection(
        manager, "void V2TIMManagerImpl::PruneIdentityStateLocked(",
        "void V2TIMManagerImpl::SyncMemberDigestIndex("));
    ASSERT_FALSE(prune.empty());
    EXPECT_NE(prune.find("group_receipt_rate_by_sender_.erase("), std::string::npos)
        << "the receipt table must be pruned where the rest of the identity rate "
           "state is, or a full table never drains";
    EXPECT_NE(prune.find("identity_rate_by_group_sender_.erase("), std::string::npos)
        << "the proof table's prune must survive the split";
    // Declared next to the table it was split from, so the next reader sees both.
    EXPECT_NE(header.find("group_receipt_rate_by_sender_"), std::string::npos)
        << "the new table must be a member of V2TIMManagerImpl";
    // Reset with the rest of the per-account identity state.
    EXPECT_NE(manager.find("group_receipt_rate_by_sender_.clear()"), std::string::npos)
        << "a new account must not inherit the previous one's receipt windows";

    // 3. The cap is a derived number, not a guess. 128 came from the on-view
    //    walk's 50 rows, which is a bound PER VIEW and not per minute, and it
    //    ignored both the per-message 'received' receipt and
    //    Tim2ToxSdkPlatform.markGroupMessageAsRead, which walks the whole loaded
    //    window with no per-row claim. A refusal happens on the RECEIVER with no
    //    signal back to the sender, so an honest reader clipped here is silent.
    const std::string cap = SourceSection(
        manager, "// DERIVATION of the per-minute ceiling",
        "constexpr size_t kMaxGroupReceiptSenders");
    ASSERT_FALSE(cap.empty())
        << "the per-sender receipt cap must carry the derivation it was picked "
           "from; a bare number cannot be reviewed";
    for (const char* path : {"markGroupMessageAsRead", "_maxMessagesInMemory",
                             "_sendGroupReadReceiptsOnView", "'received'",
                             "_maxPendingGroupReadReceiptsPerAuthor"}) {
        EXPECT_NE(cap.find(path), std::string::npos)
            << "the derivation must account for the " << path << " send path";
    }
    EXPECT_EQ(manager.find("kMaxGroupReceiptsPerSender = 128"), std::string::npos)
        << "128 is below one single markGroupMessageAsRead walk of a full "
           "1000-row window";
    EXPECT_NE(manager.find("constexpr uint32_t kMaxGroupReceiptsPerSender ="), std::string::npos)
        << "the cap itself must stay — bounded still matters";

    // 4. METER FIRST is the whole point of the budget: the ordering must not
    //    regress into "charge after we already paid for the packet".
    const std::string handler = StripLineComments(SourceSection(
        manager, "void V2TIMManagerImpl::HandleGroupCustomPrivatePacket(",
        "void V2TIMManagerImpl::NotifyGroupActionMessage("));
    ASSERT_FALSE(handler.empty());
    const std::size_t charge = handler.find("TakeGroupSenderReceiptBudgetLocked(");
    const std::size_t replay_slot = handler.find("seen_group_receipts_.emplace(");
    const std::size_t notify = handler.find("NotifyGroupActionMessage(group_id");
    ASSERT_NE(charge, std::string::npos)
        << "a received receipt must be charged to its authenticated NGC sender";
    ASSERT_NE(replay_slot, std::string::npos)
        << "the replay-cache insert moved; the ordering check would pass vacuously";
    ASSERT_NE(notify, std::string::npos)
        << "the Dart hand-off moved; the ordering check would pass vacuously";
    EXPECT_LT(charge, replay_slot)
        << "an over-budget sender must not get a replay-cache slot";
    EXPECT_LT(charge, notify)
        << "an over-budget sender must not get the Dart event and the two "
           "history scans behind it";
}

// The MM-6 crafted-challenge primitive is an attack shape with no honest use.
// Gating only its C wrapper (tim2tox_ffi_mm6_send_crafted_challenge) was not
// enough: V2TIMManagerImpl::Mm6SendCraftedChallenge stayed compiled into
// libtim2tox.a, and on Linux its mangled symbol stays exported — so a shipped
// library still carried the primitive (codex 2026-09-26). Declaration,
// definition and wrapper must all sit behind the SAME macro, and CMake must
// define it for the tim2tox target as well, or the ON build cannot link.
TEST(ToxSessionPinTest, TheCraftedChallengePrimitiveIsGatedWithItsFfiWrapper) {
    const std::string manager = ReadSource(TIM2TOX_MANAGER_SOURCE_PATH);
    const std::string header = ReadSource(TIM2TOX_MANAGER_HEADER_PATH);
    const std::string ffi = ReadSource(TIM2TOX_FFI_SOURCE_PATH);

    // Exactly one guarded region per file, so "between an #ifdef and an #endif"
    // below cannot be satisfied by some unrelated pair.
    struct Gated {
        const char* name;
        const std::string* source;
        const char* symbol;
    };
    const Gated gated[] = {
        {"the definition in V2TIMManagerImpl.cpp", &manager,
         "int V2TIMManagerImpl::Mm6SendCraftedChallenge("},
        {"the declaration in V2TIMManagerImpl.h", &header,
         "int Mm6SendCraftedChallenge("},
        {"the C wrapper in tim2tox_ffi.cpp", &ffi,
         "int tim2tox_ffi_mm6_send_crafted_challenge("},
    };
    for (const Gated& site : gated) {
        std::size_t opens = 0;
        for (std::size_t at = site.source->find("#ifdef TIM2TOX_ENABLE_TEST_HOOKS");
             at != std::string::npos;
             at = site.source->find("#ifdef TIM2TOX_ENABLE_TEST_HOOKS", at + 1)) {
            ++opens;
        }
        ASSERT_EQ(opens, 1u)
            << site.name << ": expected exactly one TIM2TOX_ENABLE_TEST_HOOKS "
                            "region, otherwise the containment check below is "
                            "meaningless";
        const std::size_t guard = site.source->find("#ifdef TIM2TOX_ENABLE_TEST_HOOKS");
        const std::size_t close = site.source->find("#endif  // TIM2TOX_ENABLE_TEST_HOOKS");
        const std::size_t symbol = site.source->find(site.symbol);
        ASSERT_NE(close, std::string::npos)
            << site.name << ": the guard must be closed with the commented #endif "
                            "this test keys on";
        ASSERT_NE(symbol, std::string::npos)
            << site.name << ": " << site.symbol
            << " not found — the probe is stale, not the code clean";
        EXPECT_LT(guard, symbol)
            << site.name << " must sit INSIDE the test-hook guard, not before it";
        EXPECT_LT(symbol, close)
            << site.name << " must sit INSIDE the test-hook guard, not after it";
    }

    // The option has to reach BOTH targets: the wrapper lives in tim2tox_ffi,
    // the primitive in the tim2tox static library. Same condition or the ON
    // build fails to link (and the OFF build ships the symbol again).
    const std::string manager_path = TIM2TOX_MANAGER_SOURCE_PATH;
    const std::string suffix = "/source/V2TIMManagerImpl.cpp";
    const std::size_t root = manager_path.rfind(suffix);
    ASSERT_NE(root, std::string::npos)
        << "cannot locate the project root from " << manager_path;
    const std::string cmake =
        ReadSource((manager_path.substr(0, root) + "/CMakeLists.txt").c_str());
    ASSERT_NE(cmake.find("option(TIM2TOX_ENABLE_TEST_HOOKS"), std::string::npos)
        << "the test-hook option moved out of the top-level CMakeLists";
    EXPECT_NE(cmake.find("target_compile_definitions(tim2tox PRIVATE TIM2TOX_ENABLE_TEST_HOOKS=1)"),
              std::string::npos)
        << "the static library must get the macro too, or the hook's definition "
           "is either always compiled in or never compiled at all";
    EXPECT_NE(cmake.find("target_compile_definitions(tim2tox_ffi PRIVATE TIM2TOX_ENABLE_TEST_HOOKS=1)"),
              std::string::npos)
        << "the FFI wrapper's gate must stay";
}

// The SECOND batch of per-feature-manager sites, the ones 6aaa4d7 listed as
// still unpinned in its own commit message. Same bug, same shape: a raw
// GetToxManagerFromImpl(manager_impl_) / GetToxManager() followed by a SEQUENCE
// of toxcore calls, which a concurrent UnInitSDK can tox_kill() the instance in
// the middle of. Several of these were worse than the first batch's: they
// dereferenced the raw fetch WITHOUT a null check, so a logged-out call was a
// null deref rather than a refusal, and InviteUserToGroup /
// SetGroupMemberToxRole re-fetched four and five times inside one operation.
//
// Two sites here do not pin at all, by design, and are asserted separately at
// the bottom: ResolveGroupName's live-name helper path now accepts the CALLER's
// pinned handle (SearchGroups hoists one pin for a whole search instead of
// taking two per matched group), and CreateConversationFromFriend takes its
// caller's pinned handle instead of re-resolving one for a single
// tox_friend_get_public_key.
TEST(ToxSessionPinTest, TheSecondBatchOfPerFeatureManagerSitesPinsItsCallSequence) {
    const std::string group =
        StripLineComments(ReadSource(TIM2TOX_GROUP_MANAGER_SOURCE_PATH));
    const std::string friendship =
        StripLineComments(ReadSource(TIM2TOX_FRIENDSHIP_MANAGER_SOURCE_PATH));
    const std::string conversation =
        StripLineComments(ReadSource(TIM2TOX_CONVERSATION_MANAGER_SOURCE_PATH));

    struct Site {
        const char* name;
        const std::string* source;
        const char* start;
        const char* end;
        // The raw-fetch spelling THIS function used; it must be gone.
        const char* banned;
        // Also banned, where the function has no legitimate remaining use of it.
        // The sites that keep CreateGroup's `tox_manager ? tox_manager->getTox()
        // : nullptr` tail for the (test-only) manager_impl_ == nullptr shape are
        // exempt from this one — their `banned` entry is what proves the real
        // path goes through the guard.
        const char* also_banned;
    };
    const Site sites[] = {
        // --- group manager -------------------------------------------------
        {"GetGroupsInfo", &group, "void V2TIMGroupManagerImpl::GetGroupsInfo(",
         "void V2TIMGroupManagerImpl::QuitGroup(",
         "GetToxManagerFromImpl(manager_impl_)", "->getTox()"},
        {"GetJoinedGroupList", &group,
         "void V2TIMGroupManagerImpl::GetJoinedGroupList(",
         "void V2TIMGroupManagerImpl::SearchGroups(",
         "GetToxManagerFromImpl(manager_impl_)", "->getTox()"},
        // SearchGroups reaches toxcore ONLY through ResolveGroupName, and the
        // banned spelling is the un-pinned one-argument call it used to make
        // twice per matched group.
        {"SearchGroups", &group, "void V2TIMGroupManagerImpl::SearchGroups(",
         "void V2TIMGroupManagerImpl::SearchCloudGroups(",
         "ResolveGroupName(groupID)", "->getTox()"},
        {"SetGroupInfo", &group, "void V2TIMGroupManagerImpl::SetGroupInfo(",
         "void V2TIMGroupManagerImpl::UpdateGroupInfoFromTopic(",
         "GetToxManagerFromImpl(manager_impl_)", nullptr},
        {"InviteUserToGroup", &group,
         "void V2TIMGroupManagerImpl::InviteUserToGroup(",
         "void V2TIMGroupManagerImpl::KickGroupMember(",
         "GetToxManagerFromImpl(manager_impl_)", nullptr},
        {"KickGroupMember", &group,
         "void V2TIMGroupManagerImpl::KickGroupMember(",
         "void V2TIMGroupManagerImpl::SetGroupMemberRole(",
         "GetToxManagerFromImpl(manager_impl_)", nullptr},
        {"SetGroupMemberToxRole", &group,
         "void V2TIMGroupManagerImpl::SetGroupMemberToxRole(",
         "void V2TIMGroupManagerImpl::MarkGroupMemberList(",
         "GetToxManagerFromImpl(manager_impl_)", nullptr},
        {"TransferGroupOwner", &group,
         "void V2TIMGroupManagerImpl::TransferGroupOwner(",
         "void V2TIMGroupManagerImpl::GetGroupApplicationList(",
         "GetToxManagerFromImpl(manager_impl_)", nullptr},
        {"GetAllGroupIDsSync", &group,
         "std::vector<std::string> V2TIMGroupManagerImpl::GetAllGroupIDsSync(",
         "Tox_Group_Role V2TIMGroupManagerImpl::v2timRoleToToxRole(",
         "GetToxManagerFromImpl(manager_impl_)", "->getTox()"},
        // --- friendship manager --------------------------------------------
        {"CheckFriend", &friendship,
         "void V2TIMFriendshipManagerImpl::CheckFriend(",
         "void V2TIMFriendshipManagerImpl::GetFriendApplicationList(",
         "GetToxManager()", "->getTox()"},
        {"AcceptFriendApplication", &friendship,
         "void V2TIMFriendshipManagerImpl::AcceptFriendApplication(const V2TIMFriendApplication& application, V2TIMFriendAcceptType acceptType, V2TIMValueCallback",
         "void V2TIMFriendshipManagerImpl::RefuseFriendApplication(",
         "GetToxManager()", "->getTox()"},
        // --- conversation manager ------------------------------------------
        {"GetConversationList(nextSeq)", &conversation,
         "void V2TIMConversationManagerImpl::GetConversationList(uint64_t nextSeq,",
         "V2TIMConversation V2TIMConversationManagerImpl::CreateConversationFromFriend(",
         "GetToxManager()", "->getTox()"},
    };
    for (const Site& site : sites) {
        const std::string body =
            SourceSection(*site.source, site.start, site.end);
        EXPECT_NE(body.find("AcquireToxSession()"), std::string::npos)
            << site.name << " is reachable from the FFI surface and must pin the "
                            "session for its whole call sequence";
        EXPECT_EQ(body.find(site.banned), std::string::npos)
            << site.name << " must not re-fetch an unpinned handle ("
            << site.banned << ")";
        if (site.also_banned != nullptr) {
            EXPECT_EQ(body.find(site.also_banned), std::string::npos)
                << site.name << " must read the handle through the pin: "
                << site.also_banned << " is a raw re-fetch";
        }
        // ORDER, not just presence: a guard acquired half-way down leaves the
        // calls above it unpinned, which is exactly how these were half-broken.
        // A section where NO probe hits is a FAILURE, not a skip — it means this
        // list has gone stale against the code and the order check below would
        // pass vacuously (the trap codex found in the first batch).
        const std::size_t pin = body.find("AcquireToxSession()");
        std::size_t first_tox_reach = std::string::npos;
        for (const char* probe : {"tox_self_", "tox_friend_", "tox_group_",
                                  "tox_conference_", "tox_manager->",
                                  "ResolveGroupName(groupID"}) {
            first_tox_reach = std::min(first_tox_reach, body.find(probe));
        }
        EXPECT_NE(first_tox_reach, std::string::npos)
            << site.name << " reaches toxcore by a spelling this test does not "
                            "probe for; the order check would pass vacuously";
        if (first_tox_reach != std::string::npos) {
            EXPECT_LT(pin, first_tox_reach)
                << site.name << " reaches toxcore before it pins the session";
        }
        // LOCK ORDER, the trap the first batch hit on cache_mutex_: acquiring a
        // pin can WAIT (a profile save quiesces the pins in
        // ToxManager::getSaveData) and pinned operations legitimately take these
        // mutexes afterwards, so a pin taken UNDER one of them closes a cycle.
        // Every site in this batch that takes one of them must pin FIRST.
        //
        // The three probed mutexes are the ones a PINNED operation is known to
        // take: cache_mutex_ (AddFriend / DeleteFromFriendList publish through
        // RefreshCache while holding their pin), group_mutex_ and the manager's
        // own mutex_ (GetGroupMemberList and friends). The conversation
        // manager's manager_impl_mutex_ is deliberately NOT probed: it is a leaf
        // held only long enough to copy a pointer, in a scope that always closes
        // before any pin is taken, so requiring the pin ahead of it would be a
        // false positive (it is the one this assertion first reported). Sites
        // that take none of the three (CheckFriend, AcceptFriendApplication)
        // have no order to get wrong, so this check is conditional by
        // construction.
        std::size_t first_lock = std::string::npos;
        for (const char* mutex : {"cache_mutex_", "group_mutex_",
                                  "manager_impl_->mutex_"}) {
            first_lock = std::min(first_lock, body.find(mutex));
        }
        if (first_lock != std::string::npos) {
            EXPECT_LT(pin, first_lock)
                << site.name
                << " takes a lock before it pins: AcquireToxSession() can block "
                   "on a save's quiesce, so pinning under a lock a pinned "
                   "operation also takes is a deadlock";
        }
    }

    // ResolveGroupName: unchanged for callers that hold no pin (it still takes
    // one for itself — the first batch's test asserts that), plus a new
    // pass-down path so SearchGroups can hoist ONE pin over a whole search
    // instead of taking two per matched group.
    const std::string resolve =
        SourceSection(group, "std::string V2TIMGroupManagerImpl::ResolveGroupName(",
                      "void V2TIMGroupManagerImpl::ClearAllState(");
    EXPECT_NE(resolve.find("Tox* pinned_tox"), std::string::npos)
        << "ResolveGroupName must accept the caller's already-pinned handle";
    EXPECT_NE(resolve.find("GetLiveGroupName(pinned_tox"), std::string::npos)
        << "the caller's pinned handle must be the one handed to the helper";
    const std::string search =
        SourceSection(group, "void V2TIMGroupManagerImpl::SearchGroups(",
                      "void V2TIMGroupManagerImpl::SearchCloudGroups(");
    std::size_t hoisted = 0;
    for (std::size_t at = search.find("ResolveGroupName(groupID, session.tox())");
         at != std::string::npos;
         at = search.find("ResolveGroupName(groupID, session.tox())", at + 1)) {
        ++hoisted;
    }
    // BOTH call sites, and that is the point: the keyword test and the result
    // row each resolved a name, so leaving either one un-hoisted would both keep
    // the per-call pin and let one result set mix names from two sessions.
    EXPECT_EQ(hoisted, 2u)
        << "every ResolveGroupName call in SearchGroups must run on the search's "
           "own hoisted pin";
    const std::size_t sweep = search.find("for (const std::string& groupID");
    ASSERT_NE(sweep, std::string::npos)
        << "SearchGroups' candidate sweep is spelled differently now; the check "
           "below would pass vacuously";
    EXPECT_EQ(search.find("AcquireToxSession()", sweep), std::string::npos)
        << "the hoisted pin must be taken once before the sweep, not inside it";

    // CreateConversationFromFriend: the helper takes the caller's pinned handle
    // and does not resolve one of its own, exactly like GetLiveGroupName.
    const std::string create_conv = SourceSection(
        conversation,
        "V2TIMConversation V2TIMConversationManagerImpl::CreateConversationFromFriend(",
        "void V2TIMConversationManagerImpl::RefreshConversationCache(");
    EXPECT_NE(create_conv.find("CreateConversationFromFriend(Tox* tox"),
              std::string::npos)
        << "the helper must take the caller's pinned Tox*, not re-resolve one "
           "through manager_impl_";
    EXPECT_EQ(create_conv.find("GetToxManager()"), std::string::npos)
        << "re-fetching inside the helper defeats the caller's pin";
    EXPECT_EQ(create_conv.find("->getTox()"), std::string::npos)
        << "re-fetching inside the helper defeats the caller's pin";
    EXPECT_EQ(create_conv.find("AcquireToxSession()"), std::string::npos)
        << "the helper must not take a pin of its own per friend; its two "
           "callers already hold one across the friend-list walk";
    // Both callers hand it the handle they pinned.
    const std::string refresh = SourceSection(
        conversation, "void V2TIMConversationManagerImpl::RefreshConversationCache(",
        "void V2TIMConversationManagerImpl::DeleteConversation(");
    EXPECT_NE(refresh.find("CreateConversationFromFriend(tox, friend_number)"),
              std::string::npos)
        << "RefreshConversationCache must pass its pinned handle down";
    const std::size_t owner_pin = refresh.find("manager_impl->AcquireToxSession()");
    ASSERT_NE(owner_pin, std::string::npos);
    EXPECT_LT(owner_pin, refresh.find("refresh_debounce_mutex_"));
    EXPECT_LT(owner_pin, refresh.find("deleted_ids_mutex_"))
        << "Refresh must pin before capturing another profile's deleted IDs";
    const std::string get_conv = SourceSection(
        conversation,
        "void V2TIMConversationManagerImpl::GetConversation(const V2TIMString& conversationID,",
        "void V2TIMConversationManagerImpl::GetConversationList(const V2TIMStringVector&");
    EXPECT_NE(get_conv.find("CreateConversationFromFriend(tox, friend_number)"),
              std::string::npos)
        << "GetConversation must pass its pinned handle down";

    // AcceptFriendApplication is a PUBLISHER, like AddFriend: it commits
    // tox_friend_add_norequest and then notifies listeners, saves the profile and
    // rebuilds the conversation cache. Pinning keeps the memory valid; it does
    // not make the session current, so the publication is skipped on a stale
    // epoch while the accept is still reported as done. At least TWICE, because
    // the listeners run SYNCHRONOUSLY and one of them can log out inside the
    // callback — a single check before them would let the cache refresh land on
    // the NEXT session.
    const std::string accept = SourceSection(
        friendship,
        "void V2TIMFriendshipManagerImpl::AcceptFriendApplication(const V2TIMFriendApplication& application, V2TIMFriendAcceptType acceptType, V2TIMValueCallback",
        "void V2TIMFriendshipManagerImpl::RefuseFriendApplication(");
    std::size_t accept_checks = 0;
    for (std::size_t at = accept.find("session.Expired()"); at != std::string::npos;
         at = accept.find("session.Expired()", at + 1)) {
        ++accept_checks;
    }
    EXPECT_GE(accept_checks, 2u)
        << "AcceptFriendApplication must re-check currency after the synchronous "
           "notification, not only before it";
    EXPECT_NE(accept.find("OnSuccess"), std::string::npos)
        << "AcceptFriendApplication must still report a committed accept as done";

    // SetGroupMemberToxRole publishes too, in a way that is easy to miss: its
    // timed-mute bookkeeping persists into `save_path_ + ".timed_mutes"`, and
    // save_path_ belongs to whoever is logged in NOW. On a stale epoch that
    // writes this session's mute decision into the NEXT account's store, where
    // CheckMuteExpiries would later act on it — the same class of bug as
    // PurgeFriendIdentityState in the first batch (state that outlives the
    // session must not be written for one that has ended). The role change
    // itself stays a success.
    const std::string role = SourceSection(
        group, "void V2TIMGroupManagerImpl::SetGroupMemberToxRole(",
        "void V2TIMGroupManagerImpl::MarkGroupMemberList(");
    const std::size_t bookkeeping = role.find("RecordTimedMute(");
    ASSERT_NE(bookkeeping, std::string::npos)
        << "SetGroupMemberToxRole no longer records timed mutes; this check would "
           "pass vacuously";
    const std::size_t currency = role.find("session.Expired()");
    EXPECT_NE(currency, std::string::npos)
        << "the timed-mute store belongs to the logged-in account; writing it for "
           "an ended session lands it in the NEXT account's store";
    if (currency != std::string::npos) {
        EXPECT_LT(currency, bookkeeping)
            << "the currency check must gate the store write, not follow it";
    }
}

}  // namespace
