"""Exercise the native live-location FFI on three real loopback-only Tox instances."""

import argparse
import ctypes as c
import tempfile
import time
from pathlib import Path

WATCH = b'{"v":1,"type":"watch","viewerId":"0123456789abcdef0123456789abcdef","watchSeq":1}'
FIX = (b'{"v":1,"type":"fix","shareId":"11111111111111111111111111111111",'
       b'"leaseId":"22222222222222222222222222222222","seq":1,'
       b'"latE7":10000000,"lonE7":20000000,"precision":"approximate"}')
EVENT_SIZE = 641


def require(condition, description):
    if not condition:
        raise AssertionError(description)


class Loopback:
    def __init__(self, library):
        lib = c.CDLL(str(library))
        i, i64, text = c.c_int, c.c_int64, c.c_char_p

        def bind(name, output, *args):
            method = getattr(lib, 'tim2tox_ffi_' + name)
            method.restype = output
            method.argtypes = args
            setattr(self, name, method)

        bind('set_log_file', None, text)
        bind('set_default_test_mode', i, i)
        bind('set_virtual_time_ms', i, c.c_uint64)
        bind('create_test_instance_ex', i64, text, i, i)
        bind('destroy_test_instance', i, i64)
        bind('set_current_instance', i, i64)
        bind('get_session_epoch', i64, i64)
        bind('get_udp_port', i, i64)
        bind('get_dht_id_for_instance', i, i64, text, i)
        bind('add_bootstrap_node', i, i64, text, i, text)
        bind('iterate_instance', i, i64)
        bind('create_group', i, text, text, text, i)
        bind('join_group', i, text, text)
        bind('live_location_chat_id', i, i64, i64, text, text, i)
        bind('get_self_tox_id', i, text, i)
        bind('add_friend', i, text, text)
        bind('get_friend_applications_for_instance', i, i64, text, i)
        bind('accept_friend', i, text)
        bind('poll_text', i, i64, text, i)
        bind('live_location_send', i, i64, i64, i, text, text, text, i)
        bind('live_location_poll', i, i64, i64, text, i)
        bind('live_location_roster', i, i64, i64, text, text, i)
        self.nodes = []
        self.clock = 100_000

    def create(self, path):
        require(self.set_default_test_mode(1) == 1, 'manual local test mode')
        self.set_virtual_time_ms(self.clock)
        for name in ('alpha', 'beta', 'gamma'):
            node_path = path / name
            node_path.mkdir()
            node = self.create_test_instance_ex(str(node_path).encode(), 0, 0)
            require(node > 0, f'{name}: init')
            self.nodes.append(node)
        for source, target in ((0, 1), (1, 0), (2, 0), (0, 2), (1, 2), (2, 1)):
            dht = c.create_string_buffer(65)
            remote = self.nodes[target]
            require(self.get_dht_id_for_instance(remote, dht, len(dht)) == 64, 'DHT key')
            require(self.add_bootstrap_node(self.nodes[source], b'127.0.0.1',
                                            self.get_udp_port(remote), dht.value) == 1,
                    'local-only bootstrap')

    def pump(self):
        self.clock += 50
        self.set_virtual_time_ms(self.clock)
        for node in self.nodes:
            require(self.iterate_instance(node) == 1, 'native iteration')
        time.sleep(0.006)

    def until(self, predicate, description, attempts=1200):
        for _ in range(attempts):
            self.pump()
            value = predicate()
            if value:
                return value
        raise AssertionError('Timed out: ' + description)

    def roster(self, node, chat_id):
        buffer = c.create_string_buffer(64 * 32)
        size = self.live_location_roster(node, self.get_session_epoch(node),
                                         chat_id, buffer, len(buffer))
        if size < 0:
            return set()
        require(size % 64 == 0, 'native roster width')
        return {buffer.raw[i:i + 64] for i in range(0, size, 64)}

    def events(self, node):
        output = c.create_string_buffer(EVENT_SIZE)
        events = []
        for _ in range(128):
            count = self.live_location_poll(node, self.get_session_epoch(node),
                                            output, len(output))
            if count <= 0:
                break
            events.append(output.raw[:count])
        return events

    def address(self, node):
        self.set_current_instance(node)
        output = c.create_string_buffer(77)
        require(self.get_self_tox_id(output, len(output)) == 76, 'self Tox address')
        return output.value.lower()

    def send(self, node, chat_id, target, wire, group=True, epoch=None):
        session = self.get_session_epoch(node) if epoch is None else epoch
        return self.live_location_send(node, session, int(group), chat_id, target, wire, len(wire))

    def check(self):
        alpha, beta, gamma = self.nodes
        self.set_current_instance(alpha)
        group_alias = c.create_string_buffer(128)
        require(self.create_group(b'Private packet test', b'Public',
                                  group_alias, len(group_alias)) > 0, 'NGC group creation')
        chat_buffer = c.create_string_buffer(65)
        require(self.live_location_chat_id(alpha, self.get_session_epoch(alpha), group_alias.value,
                                           chat_buffer, len(chat_buffer)) == 1,
                'stable NGC chat ID')
        chat = chat_buffer.value.lower()
        self.pump()

        for node in (beta, gamma):
            self.set_current_instance(node)
            require(self.join_group(chat, b'') == 1, 'NGC group join')

        def all_rosters():
            rosters = [self.roster(node, chat) for node in self.nodes]
            return rosters if all(len(peers) == 2 for peers in rosters) else None

        a_peers, b_peers, c_peers = self.until(all_rosters, 'three authenticated group rosters')
        a_key, = b_peers - a_peers
        b_key, = a_peers - b_peers
        require(c_peers == {a_key, b_key}, 'recipient and sender group identities')
        for node in self.nodes:
            self.events(node)

        require(self.send(alpha, chat, a_key, FIX) == 0, 'self is excluded')
        require(self.send(alpha, b'0' * 64, b_key, FIX) == 0, 'different chat ID refused')
        require(self.send(alpha, chat, b_key, FIX, epoch=self.get_session_epoch(alpha) + 1) == 0,
                'stale session epoch rejected')
        require(self.send(alpha, chat, b_key, FIX) == 1, 'targeted private packet')
        self.until(lambda: any(event == b'\x02' + chat + a_key + FIX
                               for event in self.events(beta)), 'fix delivered to the selected peer')
        for _ in range(10):
            self.pump()
        require(not any(event[:1] == b'\x02' for event in self.events(gamma)),
                'third group member saw no live location')
        require(not any(event[:1] == b'\x02' for event in self.events(alpha)),
                'group sender saw no self echo')

        a_address, c_address = self.address(alpha), self.address(gamma)
        self.set_current_instance(alpha)
        require(self.send(alpha, c_address[:64], c_address[:64], WATCH, group=False) == 0,
                'nonfriend not reachable via the friend path')
        require(self.add_friend(c_address, b'loopback fixture') == 1, 'friend request submitted')
        apps = c.create_string_buffer(8192)

        def incoming():
            self.get_friend_applications_for_instance(gamma, apps, len(apps))
            return a_address[:64] in apps.value.lower()

        self.until(incoming, 'friend request arrived')
        self.set_current_instance(gamma)
        require(self.accept_friend(a_address[:64]) == 1, 'friend accepted')
        self.until(lambda: self.send(alpha, c_address[:64], c_address[:64],
                                     WATCH, group=False) == 1, 'C2C direct connection')
        self.until(lambda: any(event == b'\x01' + a_address[:64] * 2 + WATCH
                               for event in self.events(gamma)), 'C2C location control received')
        require(not any(event[:1] == b'\x01' for event in self.events(beta)),
                'C2C packet never reached a third instance')

        output = c.create_string_buffer(8192)
        for node in self.nodes:
            for _ in range(128):
                count = self.poll_text(node, output, len(output))
                if count <= 0:
                    break
                require(WATCH not in output.value and FIX not in output.value,
                        'live payload absent from ordinary message queue')
        print('Three native Tox instances passed private NGC and direct C2C live-location isolation.')

    def close(self):
        for node in reversed(self.nodes):
            self.destroy_test_instance(node)
        self.set_default_test_mode(0)
        self.set_log_file(None)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('library', type=Path, help='Path to a tim2tox FFI shared library')
    args = parser.parse_args()
    test = Loopback(args.library.resolve(strict=True))
    with tempfile.TemporaryDirectory(prefix='tim2tox-live-location-') as directory:
        path = Path(directory)
        test.set_log_file(str(path / 'native.log').encode())
        try:
            test.create(path)
            test.check()
        finally:
            test.close()


if __name__ == '__main__':
    main()
