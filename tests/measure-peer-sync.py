"""Measure the live pose difference between two Scarlett 1.0.2.1 replicas."""

import argparse
import csv
import ctypes as ct
from ctypes import wintypes as win
from contextlib import ExitStack, contextmanager
import math
from pathlib import Path
import struct
import time


LOCAL_PED = 0x0AB56E38
FIELDS = ("x", "y", "z", "heading")
HEADER = ["time_s"] + [
    f"{peer}_{role}_{field}"
    for peer in ("a", "b")
    for role in ("local", "replica")
    for field in FIELDS
]


@contextmanager
def open_reader(pid):
    kernel = ct.WinDLL("kernel32", use_last_error=True)
    kernel.OpenProcess.argtypes = [win.DWORD, win.BOOL, win.DWORD]
    kernel.OpenProcess.restype = win.HANDLE
    kernel.ReadProcessMemory.argtypes = [
        win.HANDLE, ct.c_void_p, ct.c_void_p, ct.c_size_t, ct.POINTER(ct.c_size_t)
    ]
    kernel.ReadProcessMemory.restype = win.BOOL
    kernel.CloseHandle.argtypes = [win.HANDLE]
    handle = kernel.OpenProcess(0x10, False, pid)
    if not handle:
        raise ct.WinError(ct.get_last_error())

    def read(address, size):
        buffer = ct.create_string_buffer(size)
        copied = ct.c_size_t()
        if kernel.ReadProcessMemory(handle, address, buffer, size, ct.byref(copied)) and copied.value == size:
            return buffer.raw
        return None

    try:
        yield read
    finally:
        kernel.CloseHandle(handle)


def live_pose(read, ped):
    block = read(ped + 0x30, 0x50)
    if not block or block[0] != 3:
        return None
    forward_x, forward_y = struct.unpack_from("<2f", block, 0x20)
    x, y, z, sector_x, sector_y = struct.unpack_from("<3f2h", block, 0x40)
    pose = (x + sector_x * 32, y + sector_y * 32, z, math.atan2(forward_x, forward_y))
    return pose if all(math.isfinite(value) for value in pose) else None


def capture(output, pids, base, replicas, seconds):
    with ExitStack() as resources:
        readers = [resources.enter_context(open_reader(pid)) for pid in pids]
        stream = resources.enter_context(output.open("x", newline="", encoding="utf-8"))
        writer = csv.writer(stream)
        writer.writerow(HEADER)
        started = time.monotonic()
        while (elapsed := time.monotonic() - started) < seconds:
            poses = []
            for read, replica in zip(readers, replicas):
                pointer = read(base + LOCAL_PED, 8)
                if not pointer:
                    break
                local = struct.unpack("<Q", pointer)[0]
                local_pose = live_pose(read, local)
                remote_pose = live_pose(read, replica)
                if not local_pose or not remote_pose or read(base + LOCAL_PED, 8) != pointer:
                    break
                poses.extend(local_pose + remote_pose)
            if len(poses) == 16:
                writer.writerow([elapsed, *poses])
            time.sleep(0.07)


def percentile(values, fraction):
    return sorted(values)[math.ceil(len(values) * fraction) - 1]


def report(source, separation, moving):
    with source.open(newline="", encoding="utf-8") as stream:
        rows = list(csv.DictReader(stream))
    if len(rows) < 20:
        raise SystemExit("Se requieren al menos 20 muestras válidas de ambas instancias.")
    print(f"Muestras simultáneas: {len(rows)}")
    for local, peer in (("a", "b"), ("b", "a")):
        position, heading = [], []
        for index, row in enumerate(rows):
            actual = [float(row[f"{peer}_local_{field}"]) for field in FIELDS]
            replica = [float(row[f"{local}_replica_{field}"]) for field in FIELDS]
            own = [float(row[f"{local}_local_{field}"]) for field in FIELDS[:3]]
            if math.dist(own, actual[:3]) < separation:
                continue
            if moving:
                if index == 0:
                    continue
                previous = [float(rows[index - 1][f"{peer}_local_{field}"]) for field in FIELDS[:3]]
                if math.dist(previous, actual[:3]) <= 0.02:
                    continue
            position.append(math.dist(actual[:3], replica[:3]))
            heading.append(abs(math.degrees(math.remainder(actual[3] - replica[3], math.tau))))
        if len(position) < 20:
            raise SystemExit(f"Faltan muestras de {local.upper()} con esos filtros.")
        print(
            f"{local.upper()} ({len(position)} muestras): posición mediana {percentile(position, .5):.3f} m, "
            f"P95 {percentile(position, .95):.3f} m. "
            f"Giro mediano {percentile(heading, .5):.2f}°, P95 {percentile(heading, .95):.2f}°."
        )


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("csv", type=Path)
    parser.add_argument("--pids", type=int, nargs=2)
    parser.add_argument("--base", type=lambda value: int(value, 16))
    parser.add_argument("--replicas", type=lambda value: int(value, 16), nargs=2)
    parser.add_argument("--seconds", type=int, default=45)
    parser.add_argument("--separation", type=float, default=0.0, help="Separación mínima entre jugadores en metros")
    parser.add_argument("--moving", action="store_true", help="Muestra al jugador que avanzó más de 2 cm entre muestras")
    args = parser.parse_args()
    if args.pids or args.base or args.replicas:
        if not (args.pids and args.base and args.replicas and 2 <= args.seconds <= 300):
            parser.error("La captura requiere --pids, --base, --replicas y de 2 a 300 segundos.")
        capture(args.csv, args.pids, args.base, args.replicas, args.seconds)
    report(args.csv, args.separation, args.moving)
