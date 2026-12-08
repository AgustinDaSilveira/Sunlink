#!/usr/bin/env python3
"""Sunlink telemetry: record and analyse streaming statistics over time.

With "Send Stats to PC" on (Mouse Input Mode), Sunlink sends one JSON datagram per
one-second statistics window to UDP port 48100 on the streaming PC, plus "stall"
records when no video arrives and an "end" record when the session closes. This tool
stores those records with PC-side GPU and CPU figures and summarises them.

    python sunlink_telemetry.py listen   [--dir DIR] [--port 48100] [--quiet]
    python sunlink_telemetry.py report   [--dir DIR] [--days 7 | --all | --session ID] [--out FILE]
    python sunlink_telemetry.py simulate [--host 127.0.0.1] [--seconds 20] [--interval 1]

Records go to DIR/sunlink-YYYY-MM-DD.jsonl, one JSON object per line. DIR defaults to
%SUNLINK_TELEMETRY_DIR%, else %LOCALAPPDATA%\\Sunlink\\telemetry (or ~/.sunlink/telemetry).
Only the Python standard library is used.
"""

import argparse
import collections
import datetime as dt
import glob
import gzip
import json
import math
import os
import random
import socket
import subprocess
import sys
import threading
import time
import uuid

DEFAULT_PORT = 48100
SCHEMA = 1
HOST_SAMPLE_MAX_AGE = 5.0   # seconds a PC sample stays attached to client records
SAMPLER_IDLE_STOP = 20.0    # stop PC sampling this long after the last datagram

GPU_FIELDS = ["utilization.gpu", "utilization.encoder", "utilization.decoder",
              "clocks.gr", "clocks.mem", "temperature.gpu", "power.draw", "pstate"]
GPU_KEYS = ["gpu_pct", "enc_pct", "dec_pct", "gpu_mhz", "mem_mhz", "gpu_temp_c", "gpu_w", "pstate"]


def default_dir():
    if os.environ.get("SUNLINK_TELEMETRY_DIR"):
        return os.environ["SUNLINK_TELEMETRY_DIR"]
    if os.environ.get("LOCALAPPDATA"):
        return os.path.join(os.environ["LOCALAPPDATA"], "Sunlink", "telemetry")
    return os.path.join(os.path.expanduser("~"), ".sunlink", "telemetry")


# ---------------------------------------------------------------------------
# PC-side sampling


class HostSampler:
    """Samples NVIDIA GPU and system CPU load once per second while sessions are active."""

    def __init__(self):
        self.lock = threading.Lock()
        self.latest = {}
        self.latest_time = 0.0
        self.running = False
        self.last_demand = 0.0
        self.process = None

    def demand(self):
        """Called for every datagram; starts sampling if needed."""
        self.last_demand = time.time()
        if not self.running:
            self.running = True
            threading.Thread(target=self._gpu_loop, daemon=True).start()
            threading.Thread(target=self._cpu_loop, daemon=True).start()

    def snapshot(self):
        with self.lock:
            if time.time() - self.latest_time > HOST_SAMPLE_MAX_AGE:
                return None
            return dict(self.latest)

    def _update(self, values):
        with self.lock:
            self.latest.update(values)
            self.latest_time = time.time()

    def _idle(self):
        return time.time() - self.last_demand > SAMPLER_IDLE_STOP

    def _gpu_loop(self):
        command = ["nvidia-smi", "--query-gpu=" + ",".join(GPU_FIELDS),
                   "--format=csv,noheader,nounits", "--loop-ms=1000"]
        flags = getattr(subprocess, "CREATE_NO_WINDOW", 0)
        try:
            self.process = subprocess.Popen(command, stdout=subprocess.PIPE, stderr=subprocess.DEVNULL,
                                            text=True, creationflags=flags)
        except OSError:
            self.process = None
        try:
            # Without nvidia-smi only the CPU is sampled; this thread still marks the end.
            while self.process is None and not self._idle():
                time.sleep(1.0)
            while self.process is not None and not self._idle():
                line = self.process.stdout.readline()
                if not line:
                    break
                parts = [p.strip() for p in line.split(",")]
                if len(parts) != len(GPU_KEYS):
                    continue
                values = {}
                for key, raw in zip(GPU_KEYS, parts):
                    try:
                        values[key] = raw if key == "pstate" else round(float(raw), 1)
                    except ValueError:
                        pass
                self._update(values)
        finally:
            if self.process is not None:
                self.process.kill()
                self.process.wait()
            self.process = None
            self.running = False

    def _cpu_loop(self):
        if os.name != "nt":
            return
        import ctypes
        from ctypes import wintypes

        def times():
            idle, kernel, user = wintypes.FILETIME(), wintypes.FILETIME(), wintypes.FILETIME()
            ctypes.windll.kernel32.GetSystemTimes(ctypes.byref(idle), ctypes.byref(kernel), ctypes.byref(user))
            as_int = lambda f: (f.dwHighDateTime << 32) | f.dwLowDateTime
            return as_int(idle), as_int(kernel), as_int(user)

        previous = times()
        while self.running and not self._idle():
            time.sleep(1.0)
            current = times()
            idle = current[0] - previous[0]
            total = (current[1] - previous[1]) + (current[2] - previous[2])  # kernel includes idle
            previous = current
            if total > 0:
                self._update({"cpu_pct": round(100.0 * (total - idle) / total, 1)})


# ---------------------------------------------------------------------------
# listen


def open_socket(port):
    try:
        sock = socket.socket(socket.AF_INET6, socket.SOCK_DGRAM)
        sock.setsockopt(socket.IPPROTO_IPV6, socket.IPV6_V6ONLY, 0)
        sock.bind(("::", port))
        return sock
    except OSError:
        sock = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
        sock.bind(("0.0.0.0", port))
        return sock


def listen(args):
    os.makedirs(args.dir, exist_ok=True)
    try:
        sock = open_socket(args.port)
    except OSError as error:
        print(f"Cannot listen on UDP {args.port}: {error}. Is another logger running?", file=sys.stderr)
        return 1
    sock.settimeout(1.0)
    sampler = HostSampler()
    log(args, f"Listening on UDP {args.port}, writing to {args.dir}")

    current_day, handle = None, None
    last_status = 0.0
    sessions = {}
    try:
        while True:
            try:
                data, source = sock.recvfrom(65535)
            except socket.timeout:
                continue
            try:
                record = json.loads(data.decode("utf-8"))
            except (UnicodeDecodeError, ValueError):
                continue
            if not isinstance(record, dict) or "session" not in record or "type" not in record:
                continue

            now = time.time()
            sampler.demand()
            record["recv_t"] = round(now, 3)
            record["src"] = source[0].replace("::ffff:", "")
            host = sampler.snapshot()
            if host:
                record["pc"] = host

            day = dt.datetime.now().strftime("%Y-%m-%d")
            if day != current_day:
                if handle:
                    handle.close()
                handle = open(os.path.join(args.dir, f"sunlink-{day}.jsonl"), "a", encoding="utf-8")
                current_day = day
            handle.write(json.dumps(record, separators=(",", ":")) + "\n")
            handle.flush()

            session = record["session"]
            if session not in sessions:
                stream = record.get("stream", {})
                log(args, f"Session {session} from {record['src']}: {stream.get('width')}x{stream.get('height')} "
                          f"{stream.get('fps')} fps {stream.get('codec')} {stream.get('pipeline')}")
            sessions[session] = record
            if record["type"] == "end":
                log(args, f"Session {session} ended (error {record.get('error', 0)})")
            elif record["type"] == "stall":
                log(args, f"Session {session} stalled {record.get('stalled_s')} s")
            elif now - last_status >= 10 and record["type"] == "window":
                last_status = now
                pc = record.get("pc", {})
                log(args, f"{session}: {record.get('fps')} fps, latency {record.get('latency_ms')} ms "
                          f"(host {record.get('host_ms')}, queue {record.get('queue_ms')}), "
                          f"RTT {record.get('rtt_ms')} ms, loss {record.get('loss_pct')} %, "
                          f"{record.get('mbps')} Mbps, NVENC {pc.get('enc_pct', '?')} %")
    except KeyboardInterrupt:
        pass
    finally:
        if handle:
            handle.close()
    return 0


def log(args, message):
    if not args.quiet:
        print(time.strftime("%H:%M:%S"), message, flush=True)


# ---------------------------------------------------------------------------
# report


def load_records(directory):
    records = []
    paths = sorted(glob.glob(os.path.join(directory, "sunlink-*.jsonl")) +
                   glob.glob(os.path.join(directory, "sunlink-*.jsonl.gz")))
    for path in paths:
        opener = gzip.open if path.endswith(".gz") else open
        with opener(path, "rt", encoding="utf-8") as handle:
            for line in handle:
                try:
                    record = json.loads(line)
                except ValueError:
                    continue
                if isinstance(record, dict) and "session" in record:
                    records.append(record)
    return records


def numbers(records, key, sub=None):
    values = []
    for record in records:
        value = record.get(sub, {}).get(key) if sub else record.get(key)
        if isinstance(value, (int, float)) and not isinstance(value, bool) and math.isfinite(value):
            values.append(float(value))
    return values


def percentile(values, p):
    if not values:
        return None
    ordered = sorted(values)
    position = (len(ordered) - 1) * p / 100.0
    low, high = math.floor(position), math.ceil(position)
    return ordered[low] + (ordered[high] - ordered[low]) * (position - low)


def mean(values):
    return sum(values) / len(values) if values else None


def fmt(value, digits=1, unit=""):
    if value is None:
        return "n/a"
    return f"{value:.{digits}f}{unit}"


def config_key(record):
    stream = record.get("stream", {})
    return (f"{stream.get('width')}x{stream.get('height')}@{stream.get('fps')} "
            f"{stream.get('codec')} {round((stream.get('bitrate_kbps') or 0) / 1000)} Mbps "
            f"{stream.get('pipeline')}")


def summarise(session, records):
    windows = [r for r in records if r.get("type") == "window"]
    stalls = [r for r in records if r.get("type") == "stall"]
    ends = [r for r in records if r.get("type") == "end"]
    first = records[0]
    stream = first.get("stream", {})
    target = stream.get("fps") or 0

    # A stall is re-reported every second while it lasts; keep the longest of each run.
    stall_runs, last_seq, run_max = [], None, 0.0
    for record in stalls:
        seq = record.get("seq", 0)
        if last_seq is not None and seq != last_seq + 1:
            stall_runs.append(run_max)
            run_max = 0.0
        run_max = max(run_max, record.get("stalled_s") or 0.0)
        last_seq = seq
    if stalls:
        stall_runs.append(run_max)

    seqs = sorted({r.get("seq") for r in records if isinstance(r.get("seq"), int)})
    expected = (seqs[-1] - seqs[0] + 1) if seqs else 0
    frames = sum(numbers(windows, "frames"))
    dropped = sum(numbers(windows, "dropped"))
    fps = numbers(windows, "fps")
    pointer = [v for v in numbers(windows, "pointer_hz", "input") if v > 0]

    s = {
        "session": session,
        "start": dt.datetime.fromtimestamp(first.get("recv_t", first.get("t", 0))),
        "minutes": len(windows) / 60.0,
        "config": config_key(first),
        "client": first.get("client", {}),
        "stream": stream,
        "display": (first.get("display_w"), first.get("display_h")),
        "windows": len(windows),
        "latency": numbers(windows, "latency_ms"),
        "host": numbers(windows, "host_ms"),
        "network": numbers(windows, "network_ms"),
        "receive": numbers(windows, "receive_ms"),
        "queue": numbers(windows, "queue_ms"),
        "queue_max": numbers(windows, "queue_max_ms"),
        "submit": numbers(windows, "submit_ms"),
        "display_ms": numbers(windows, "display_ms"),
        "rtt": numbers(windows, "rtt_ms"),
        "rtt_var": numbers(windows, "rtt_var_ms"),
        "mbps": numbers(windows, "mbps"),
        "gap": numbers(windows, "gap_max_ms"),
        "refresh": numbers(windows, "refresh_hz"),
        "fps": fps,
        "fps_low_pct": 100.0 * sum(1 for v in fps if target and v < 0.95 * target) / len(fps) if fps else None,
        "loss_pct": 100.0 * dropped / frames if frames else None,
        "idr_per_min": sum(numbers(windows, "idr")) / (len(windows) / 60.0) if windows else None,
        "stalls": len(stall_runs),
        "stall_s": sum(stall_runs),
        "thermal_max": max(numbers(records, "thermal"), default=None),
        "thermal_serious_pct": (100.0 * sum(1 for v in numbers(windows, "thermal") if v >= 2) / len(windows)
                                if windows else None),
        "low_power": any(r.get("low_power") for r in records),
        "pointer": pointer,
        "enc": numbers(windows, "enc_pct", "pc"),
        "gpu": numbers(windows, "gpu_pct", "pc"),
        "cpu": numbers(windows, "cpu_pct", "pc"),
        "gpu_temp": numbers(windows, "gpu_temp_c", "pc"),
        "telemetry_loss_pct": 100.0 * (expected - len(seqs)) / expected if expected else None,
        "end_error": ends[-1].get("error") if ends else None,
    }
    return s


def advice(s):
    tips = []
    stream, target = s["stream"], s["stream"].get("fps") or 0
    queue50, host95 = percentile(s["queue"], 50), percentile(s["host"], 95)
    rtt95, var95 = percentile(s["rtt"], 95), percentile(s["rtt_var"], 95)
    if stream.get("pipeline") != "immediate decode" and queue50 is not None and target and queue50 > 250.0 / target:
        tips.append(f"Queue median {queue50:.1f} ms: try Immediate Video Decode (Frame Pacing off).")
    if s["loss_pct"] and s["loss_pct"] > 0.2 or s["stalls"]:
        tips.append("Lost frames or stalls: lower the bitrate, use 5 GHz/6 GHz Wi-Fi close to the router, "
                    "or wire the PC.")
    if rtt95 is not None and (rtt95 > 10 or (var95 or 0) > 5):
        tips.append(f"RTT p95 {rtt95:.0f} ms (variance p95 {fmt(var95, 0)} ms): the Wi-Fi link adds delay; "
                    "check interference, band and distance.")
    if host95 is not None and host95 > 8:
        tips.append(f"Host capture+encode p95 {host95:.1f} ms: use a faster NVENC preset in Sunshine "
                    "or a lighter codec/resolution.")
    enc95 = percentile(s["enc"], 95)
    if enc95 is not None and enc95 > 85:
        tips.append(f"NVENC load p95 {enc95:.0f} %: the encoder is near its limit.")
    display = s["display"]
    if display[0] and (abs(display[0] - (stream.get("width") or 0)) > 1 or abs(display[1] - (stream.get("height") or 0)) > 1):
        tips.append(f"Video is scaled from {stream.get('width')}x{stream.get('height')} to "
                    f"{display[0]:.0f}x{display[1]:.0f}: stream at the panel resolution for 1:1 pixels.")
    max_fps = s["client"].get("max_fps") or 0
    if target and max_fps and target < max_fps:
        tips.append(f"Stream at {target} FPS on a {max_fps} Hz panel: 120 FPS halves the frame interval.")
    if s["fps_low_pct"] and s["fps_low_pct"] > 5 and not s["loss_pct"]:
        tips.append(f"{s['fps_low_pct']:.0f} % of seconds below 95 % of the target FPS without loss: "
                    "the host is not producing frames (static desktop or capture limit).")
    if s["thermal_serious_pct"]:
        tips.append(f"iPad thermal state serious or worse {s['thermal_serious_pct']:.0f} % of the time.")
    if s["low_power"]:
        tips.append("Low Power Mode was on: it can cap the refresh rate.")
    return tips


def report(args):
    records = load_records(args.dir)
    if args.session:
        records = [r for r in records if r.get("session") == args.session]
    elif not args.all:
        cutoff = time.time() - args.days * 86400
        records = [r for r in records if r.get("recv_t", r.get("t", 0)) >= cutoff]

    by_session = collections.OrderedDict()
    for record in sorted(records, key=lambda r: (r.get("recv_t", r.get("t", 0)), r.get("seq", 0))):
        by_session.setdefault(record["session"], []).append(record)
    summaries = [summarise(k, v) for k, v in by_session.items()]
    summaries = [s for s in summaries if s["windows"] > 0]

    out = []
    span = "all records" if args.all else (f"session {args.session}" if args.session else f"last {args.days} days")
    out.append(f"# Sunlink telemetry report ({span})\n")
    out.append(f"Directory: `{args.dir}`. Sessions with video: {len(summaries)}, "
               f"streaming time {sum(s['minutes'] for s in summaries):.1f} min.\n")
    if not summaries:
        out.append("No statistics windows recorded yet. Enable Send Stats to PC in Sunlink and keep "
                   "`sunlink_telemetry.py listen` running while streaming.\n")
        return emit(args, out)

    out.append("Latency is Sunlink's estimate from capture to screen without hardware decode. "
               "pN = Nth percentile over one-second windows.\n")

    # Comparison across configurations, pooling all windows.
    groups = collections.OrderedDict()
    for s in summaries:
        groups.setdefault(s["config"], []).append(s)
    out.append("## Configurations\n")
    out.append("| Configuration | Min | Latency p50 | p95 | Queue p50 | Host p95 | RTT p95 | FPS p5 | Loss | Stalls/h |")
    out.append("| --- | --- | --- | --- | --- | --- | --- | --- | --- | --- |")
    for key, group in groups.items():
        pool = lambda name: [v for s in group for v in s[name]]
        minutes = sum(s["minutes"] for s in group)
        frames_loss = [s["loss_pct"] for s in group if s["loss_pct"] is not None]
        stalls = sum(s["stalls"] for s in group)
        out.append(f"| {key} | {minutes:.1f} | {fmt(percentile(pool('latency'), 50))} | "
                   f"{fmt(percentile(pool('latency'), 95))} | {fmt(percentile(pool('queue'), 50))} | "
                   f"{fmt(percentile(pool('host'), 95))} | {fmt(percentile(pool('rtt'), 95), 0)} | "
                   f"{fmt(percentile(pool('fps'), 5))} | {fmt(mean(frames_loss), 2, ' %')} | "
                   f"{fmt(stalls / (minutes / 60.0) if minutes else None, 1)} |")
    out.append("")

    out.append("## Sessions\n")
    for s in summaries:
        client = s["client"]
        out.append(f"### {s['start']:%Y-%m-%d %H:%M} · {s['session']} · {s['minutes']:.1f} min\n")
        out.append(f"- {s['config']}; {client.get('app')} on {client.get('device')} iPadOS {client.get('os')}; "
                   f"panel up to {client.get('max_fps')} Hz, measured {fmt(percentile(s['refresh'], 50), 0)} Hz; "
                   f"view {fmt(s['display'][0], 0)}x{fmt(s['display'][1], 0)} px.")
        out.append(f"- Latency p50 {fmt(percentile(s['latency'], 50))} ms, p95 {fmt(percentile(s['latency'], 95))}, "
                   f"p99 {fmt(percentile(s['latency'], 99))}, max {fmt(max(s['latency'], default=None))}.")
        out.append(f"- Parts p50/p95 (ms): host {fmt(percentile(s['host'], 50))}/{fmt(percentile(s['host'], 95))}, "
                   f"network {fmt(percentile(s['network'], 50))}/{fmt(percentile(s['network'], 95))}, "
                   f"receive {fmt(percentile(s['receive'], 50))}/{fmt(percentile(s['receive'], 95))}, "
                   f"queue {fmt(percentile(s['queue'], 50))}/{fmt(percentile(s['queue'], 95))} "
                   f"(worst frame {fmt(max(s['queue_max'], default=None))}), "
                   f"submit {fmt(percentile(s['submit'], 50), 2)}/{fmt(percentile(s['submit'], 95), 2)}, "
                   f"display {fmt(percentile(s['display_ms'], 50))}.")
        out.append(f"- Frames: mean {fmt(mean(s['fps']))} FPS, p5 {fmt(percentile(s['fps'], 5))}, "
                   f"{fmt(s['fps_low_pct'], 0)} % of seconds under 95 % of target; worst gap p95 "
                   f"{fmt(percentile(s['gap'], 95))} ms, max {fmt(max(s['gap'], default=None))} ms; "
                   f"key frames {fmt(s['idr_per_min'], 1)}/min.")
        out.append(f"- Network: RTT p50 {fmt(percentile(s['rtt'], 50), 0)} ms, p95 {fmt(percentile(s['rtt'], 95), 0)} ms, "
                   f"variance p95 {fmt(percentile(s['rtt_var'], 95), 0)} ms; lost frames {fmt(s['loss_pct'], 3)} %; "
                   f"stalls {s['stalls']} ({s['stall_s']:.1f} s); bitrate mean {fmt(mean(s['mbps']))} Mbps, "
                   f"p95 {fmt(percentile(s['mbps'], 95))}.")
        out.append(f"- PC: NVENC p50/p95 {fmt(percentile(s['enc'], 50), 0)}/{fmt(percentile(s['enc'], 95), 0)} %, "
                   f"GPU {fmt(percentile(s['gpu'], 50), 0)}/{fmt(percentile(s['gpu'], 95), 0)} %, "
                   f"CPU {fmt(percentile(s['cpu'], 50), 0)}/{fmt(percentile(s['cpu'], 95), 0)} %, "
                   f"GPU temperature max {fmt(max(s['gpu_temp'], default=None), 0)} °C.")
        out.append(f"- iPad: thermal max {fmt(s['thermal_max'], 0)} (0 nominal … 3 critical), "
                   f"Low Power Mode {'on' if s['low_power'] else 'off'}; pointer p50 "
                   f"{fmt(percentile(s['pointer'], 50), 0)} Hz while moving; telemetry datagrams lost "
                   f"{fmt(s['telemetry_loss_pct'], 1)} %; end code {s['end_error'] if s['end_error'] is not None else 'none'}.")
        tips = advice(s)
        if tips:
            out.append("- To improve: " + " ".join(tips))
        out.append("")
    return emit(args, out)


def emit(args, lines):
    text = "\n".join(lines) + "\n"
    if args.out:
        with open(args.out, "w", encoding="utf-8") as handle:
            handle.write(text)
        print(f"Report written to {args.out}")
    else:
        sys.stdout.reconfigure(encoding="utf-8")
        sys.stdout.write(text)
    return 0


# ---------------------------------------------------------------------------
# simulate


def simulate(args):
    """Sends synthetic records, for checking the logger and the report."""
    sock = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
    session = uuid.uuid4().hex[:8]
    base = {
        "v": SCHEMA, "session": session,
        "client": {"app": "Sunlink simulate", "device": "iPad16,6", "os": "26.1", "max_fps": 120},
        "stream": {"width": 2752, "height": 2064, "fps": 120, "bitrate_kbps": 100000, "codec": "HEVC",
                   "pipeline": "immediate decode", "frame_pacing": False, "immediate": True,
                   "host_version": "7.1.431.-1", "app_name": "Desktop"},
        "thermal": 0, "low_power": False, "display_w": 2752, "display_h": 2064,
    }
    seq = 0

    def send(record):
        nonlocal seq
        record = dict(base, **record, seq=seq, t=round(time.time(), 3))
        seq += 1
        sock.sendto(json.dumps(record).encode(), (args.host, args.port))

    count = max(1, int(args.seconds))
    for i in range(count):
        host = random.uniform(3.5, 6.0)
        rtt = random.choice([3, 4, 4, 5, 6, 12])
        queue = random.uniform(0.1, 0.9)
        dropped = 1 if random.random() < 0.05 else 0
        send({"type": "window", "interval_s": 1.0, "fps": round(random.uniform(117, 120), 2),
              "mbps": round(random.uniform(40, 95), 2), "frames": 120, "received": 120 - dropped,
              "dropped": dropped, "submitted": 120 - dropped, "idr": dropped, "loss_pct": round(dropped / 1.2, 3),
              "host_ms": round(host, 2), "host_min_ms": 3.1, "host_max_ms": round(host + 3, 1),
              "rtt_ms": rtt, "rtt_var_ms": random.choice([1, 1, 2, 4]), "network_ms": rtt / 2,
              "receive_ms": round(random.uniform(0.8, 2.5), 2), "receive_max_ms": 4.0,
              "queue_ms": round(queue, 2), "queue_max_ms": round(queue + 1.5, 2),
              "submit_ms": 0.12, "submit_max_ms": 0.4, "gap_max_ms": round(random.uniform(9, 14), 2),
              "refresh_hz": 120.0, "display_ms": 4.17,
              "latency_ms": round(host + rtt / 2 + 1.6 + queue + 0.12 + 4.17, 2),
              "input": {"mode": "Native Desktop Mode", "absolute": True, "pointer_hz": random.choice([0, 118, 120]),
                        "host_cursor": "hidden by Sunlink (stock shortcut)"}})
        if i == count // 2:
            for stalled in (2.0, 3.0):
                send({"type": "stall", "stalled_s": stalled, "rtt_ms": 40, "rtt_var_ms": 20})
        time.sleep(args.interval)
    send({"type": "end", "error": 0})
    print(f"Sent {seq} records for session {session} to {args.host}:{args.port}")
    return 0


def main():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    sub = parser.add_subparsers(dest="command", required=True)

    p = sub.add_parser("listen", help="record datagrams from Sunlink")
    p.add_argument("--dir", default=default_dir())
    p.add_argument("--port", type=int, default=DEFAULT_PORT)
    p.add_argument("--quiet", action="store_true", help="no console output")
    p.set_defaults(func=listen)

    p = sub.add_parser("report", help="summarise recorded sessions as Markdown")
    p.add_argument("--dir", default=default_dir())
    p.add_argument("--days", type=float, default=7)
    p.add_argument("--all", action="store_true")
    p.add_argument("--session")
    p.add_argument("--out")
    p.set_defaults(func=report)

    p = sub.add_parser("simulate", help="send synthetic records for testing")
    p.add_argument("--host", default="127.0.0.1")
    p.add_argument("--port", type=int, default=DEFAULT_PORT)
    p.add_argument("--seconds", type=float, default=20)
    p.add_argument("--interval", type=float, default=1.0)
    p.set_defaults(func=simulate)

    args = parser.parse_args()
    return args.func(args)


if __name__ == "__main__":
    sys.exit(main())
