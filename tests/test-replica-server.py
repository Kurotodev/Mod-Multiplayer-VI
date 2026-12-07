"""Exercise the native server's reliable lifecycle and UDP movement on loopback."""

import argparse
import socket
import struct
import subprocess
import time
from contextlib import ExitStack, contextmanager
from pathlib import Path


CONTROL = struct.Struct("<4sII")
POSE = struct.Struct("<4sI4f")


def receive(stream, count):
    data = bytearray()
    while len(data) < count:
        chunk = stream.recv(count - len(data))
        if not chunk:
            raise AssertionError("La conexión finalizó antes del evento esperado.")
        data.extend(chunk)
    return data


def event(stream):
    return CONTROL.unpack(receive(stream, CONTROL.size))


def connect(stack, endpoint):
    udp = stack.enter_context(socket.socket(socket.AF_INET, socket.SOCK_DGRAM))
    udp.bind(("127.0.0.1", 0))
    udp.connect(endpoint)
    udp.settimeout(0.20)
    tcp = stack.enter_context(socket.create_connection(endpoint, timeout=3))
    frame = CONTROL.pack(b"D6J2", udp.getsockname()[1], 0)
    tcp.sendall(frame[:5])
    time.sleep(0.03)
    tcp.sendall(frame[5:])
    time.sleep(0.03)
    return tcp, udp


def transmit(udp, sequence, x=4.0):
    udp.send(POSE.pack(b"D6P1", sequence, x, 3.0, 2.0, 1.0))


def expect_silence(udp):
    try:
        udp.recv(128)
    except TimeoutError:
        return
    raise AssertionError("Se recibió una posición no autorizada o atrasada.")


def packet_from_host(udp):
    packet, origin = udp.recvfrom(128)
    assert origin == udp.getpeername()
    assert len(packet) == 4 + POSE.size
    return packet


def state(udp, entity):
    packet = packet_from_host(udp)
    assert struct.unpack_from("<I", packet)[0] == entity
    tag, tick, *pose = POSE.unpack(packet[4:])
    assert tag == b"D6P1"
    return tick, pose


def drain(udp):
    try:
        while True:
            udp.recv(128)
    except TimeoutError:
        pass


@contextmanager
def run_server(executable, *args):
    with subprocess.Popen([str(executable.resolve()), "0", *args], stdout=subprocess.PIPE, text=True) as server:
        try:
            address = server.stdout.readline().split()[4]
            yield ("127.0.0.1", int(address.rsplit(":", 1)[1]))
        finally:
            server.terminate()


def verify(executable):
    with run_server(executable) as endpoint, ExitStack() as stack:
        tcp_a, udp_a = connect(stack, endpoint)
        tcp_b, udp_b = connect(stack, endpoint)
        rogue = stack.enter_context(socket.socket(socket.AF_INET, socket.SOCK_DGRAM))
        rogue.connect(endpoint)
        transmit(rogue, 55)
        expect_silence(udp_b)

        transmit(udp_a, 9)
        tag, entity_a, appearance = event(tcp_b)
        assert tag == b"D6C2" and entity_a and appearance == 0
        tick, pose = state(udp_b, entity_a)
        assert pose == [4.0, 3.0, 2.0, 1.0]
        transmit(udp_a, 8, x=72.0)
        for _ in range(3):
            next_tick, next_pose = state(udp_b, entity_a)
            assert next_tick > tick and next_pose == pose
            tick = next_tick

        transmit(udp_b, 1)
        tag, entity_b, appearance = event(tcp_a)
        assert tag == b"D6C2" and entity_b != entity_a and appearance == 0
        state(udp_a, entity_b)
        tcp_a.close()
        assert event(tcp_b) == (b"D6R2", entity_a, 0)
        drain(udp_b)
        transmit(udp_a, 10)
        expect_silence(udp_b)

        tcp_new, udp_new = connect(stack, endpoint)
        assert event(tcp_new) == (b"D6C2", entity_b, 0)
        transmit(udp_new, 1)
        tag, replacement, appearance = event(tcp_b)
        assert tag == b"D6C2" and replacement not in (entity_a, entity_b) and appearance == 0
        state(udp_b, replacement)
        assert event(tcp_b) == (b"D6R2", replacement, 0)


def verify_server_ped(executable):
    with run_server(executable, "--ped", "4", "3", "2", "1") as endpoint, ExitStack() as stack:
        tcp_a, udp_a = connect(stack, endpoint)
        tcp_b, udp_b = connect(stack, endpoint)
        tag, entity, appearance = event(tcp_a)
        assert tag == b"D6C2" and entity and appearance == 0
        assert event(tcp_b) == (tag, entity, appearance)
        transmit(udp_a, 1, x=42.0)
        transmit(udp_b, 1, x=56.0)
        published = {}
        for _ in range(10):
            packet = packet_from_host(udp_a)
            tick = struct.unpack_from("<I", packet, 8)[0]
            assert struct.unpack_from("<I", packet)[0] == entity
            assert POSE.unpack(packet[4:])[2:] == (4.0, 3.0, 2.0, 1.0)
            published[tick] = packet
        equal = 0
        for _ in range(8):
            other = packet_from_host(udp_b)
            tick = struct.unpack_from("<I", other, 8)[0]
            if tick in published:
                assert other == published[tick]
                equal += 1
        assert equal >= 5


def verify_isolation(executable):
    with ExitStack() as stack:
        left = stack.enter_context(run_server(executable, "--ped", "4", "3", "2", "1"))
        right = stack.enter_context(run_server(executable, "--ped", "40", "3", "2", "1"))
        assert left != right
        tcp_left, udp_left = connect(stack, left)
        tcp_right, udp_right = connect(stack, right)
        assert event(tcp_left) == event(tcp_right) == (b"D6C2", 1, 0)
        for _ in range(3):
            assert state(udp_left, 1)[1] == [4.0, 3.0, 2.0, 1.0]
            assert state(udp_right, 1)[1] == [40.0, 3.0, 2.0, 1.0]


def verify_host_entry(executable):
    with run_server(executable, "--entry", "4", "3", "2") as endpoint, ExitStack() as stack:
        tcp_a, udp_a = connect(stack, endpoint)
        tcp_b, udp_b = connect(stack, endpoint)
        for stream in (tcp_a, tcp_b):
            assert struct.unpack("<4s3f", receive(stream, 16)) == (b"D6E2", 4.0, 3.0, 2.0)
        transmit(udp_a, 1, x=56.0)
        expect_silence(udp_b)
        transmit(udp_a, 2)
        tag, entity, appearance = event(tcp_b)
        assert tag == b"D6C2" and entity and appearance == 0
        assert state(udp_b, entity)[1] == [4.0, 3.0, 2.0, 1.0]


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("server", type=Path)
    executable = parser.parse_args().server
    verify(executable)
    verify_server_ped(executable)
    verify_isolation(executable)
    verify_host_entry(executable)
    print("Alta, posiciones, aparición del host, baja, reconexión y aislamiento entre hosts verificados.")
