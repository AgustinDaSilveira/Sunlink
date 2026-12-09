#!/usr/bin/env python3
"""Sunlink telemetry: record and analyse streaming statistics over time.

With "Send Stats to PC" on (Mouse Input Mode), Sunlink sends one JSON datagram per
one-second statistics window to UDP port 48100 on the streaming PC, plus "stall"
records when no video arrives and an "end" record when the session closes. This tool
stores those records with PC-side GPU and CPU figures and summarises them.

    python sunlink_telemetry.py listen   [--dir DIR] [--port 48100] [--http-port 48101] [--no-ping] [--quiet]
    python sunlink_telemetry.py report   [--dir DIR] [--days 7 | --all | --session ID] [--out FILE]
    python sunlink_telemetry.py simulate [--host 127.0.0.1] [--seconds 20] [--interval 1]

While listening it also serves a live dashboard at http://<PC>:48101 (dashboard.html next
to this script) and, during sessions, pings the iPad and the router every 20 ms so Wi-Fi
hiccups show up next to the stream figures.

Records go to DIR/sunlink-YYYY-MM-DD.jsonl, one JSON object per line. DIR defaults to
%SUNLINK_TELEMETRY_DIR%, else %LOCALAPPDATA%\\Sunlink\\telemetry (or ~/.sunlink/telemetry).
Only the Python standard library is used.
"""

import argparse
import collections
import datetime as dt
import glob
import gzip
import http.server
import json
import math
import os
import random
import socket
import subprocess
import sys
import threading
import time
import urllib.parse
import uuid

DEFAULT_PORT = 48100
DEFAULT_HTTP_PORT = 48101
PING_INTERVAL = 0.02        # seconds between pings to each target
PING_SPIKE_MS = 30.0        # a ping slower than this counts as a spike
STORE_DAYS = 7              # days of history the dashboard keeps in memory
STUTTER_GAP_MS = 50.0       # a frame gap above this is a visible hitch
HOST_SPIKE_MS = 30.0        # a host processing latency above this is a pause on the PC
SCHEMA = 2
# Schema 1 counted repeated frames as late by the network; those two fields are ignored.
BIASED_IN_SCHEMA_1 = ("late_frames", "extra_delay_max_ms")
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


def end_with_this_process(process):
    """On Windows, puts a child process in a job that is killed when this process exits,
    even if it is killed abruptly (for example when the scheduled task is restarted).
    Returns the job handle, which must stay referenced; None elsewhere or on failure."""
    if os.name != "nt":
        return None
    import ctypes
    from ctypes import wintypes

    class BasicLimits(ctypes.Structure):
        _fields_ = [("PerProcessUserTimeLimit", ctypes.c_int64), ("PerJobUserTimeLimit", ctypes.c_int64),
                    ("LimitFlags", wintypes.DWORD), ("MinimumWorkingSetSize", ctypes.c_size_t),
                    ("MaximumWorkingSetSize", ctypes.c_size_t), ("ActiveProcessLimit", wintypes.DWORD),
                    ("Affinity", ctypes.c_size_t), ("PriorityClass", wintypes.DWORD), ("SchedulingClass", wintypes.DWORD)]

    class ExtendedLimits(ctypes.Structure):
        _fields_ = [("BasicLimitInformation", BasicLimits), ("IoInfo", ctypes.c_uint64 * 6),
                    ("ProcessMemoryLimit", ctypes.c_size_t), ("JobMemoryLimit", ctypes.c_size_t),
                    ("PeakProcessMemoryUsed", ctypes.c_size_t), ("PeakJobMemoryUsed", ctypes.c_size_t)]

    kernel32 = ctypes.WinDLL("kernel32", use_last_error=True)
    kernel32.CreateJobObjectW.restype = wintypes.HANDLE
    kernel32.CreateJobObjectW.argtypes = (wintypes.LPVOID, wintypes.LPCWSTR)
    kernel32.SetInformationJobObject.argtypes = (wintypes.HANDLE, ctypes.c_int, wintypes.LPVOID, wintypes.DWORD)
    kernel32.AssignProcessToJobObject.argtypes = (wintypes.HANDLE, wintypes.HANDLE)
    kernel32.CloseHandle.argtypes = (wintypes.HANDLE,)
    job = kernel32.CreateJobObjectW(None, None)
    if not job:
        return None
    limits = ExtendedLimits()
    limits.BasicLimitInformation.LimitFlags = 0x2000  # JOB_OBJECT_LIMIT_KILL_ON_JOB_CLOSE
    if not kernel32.SetInformationJobObject(job, 9, ctypes.byref(limits), ctypes.sizeof(limits)) or \
            not kernel32.AssignProcessToJobObject(job, int(process._handle)):
        kernel32.CloseHandle(job)
        return None
    return job


class HostSampler:
    """Samples NVIDIA GPU and system CPU load once per second while sessions are active."""

    def __init__(self):
        self.lock = threading.Lock()
        self.latest = {}
        self.latest_time = 0.0
        self.running = False
        self.last_demand = 0.0
        self.process = None
        self.job = None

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
            self.job = end_with_this_process(self.process)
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
            if self.job:
                import ctypes
                ctypes.windll.kernel32.CloseHandle(ctypes.c_void_p(self.job))
            self.job = None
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
# Wi-Fi probe: pings the iPad and the router while a session is active


def default_gateway():
    """IPv4 default gateway with the lowest metric, from `route print`."""
    if os.name != "nt":
        return None
    try:
        output = subprocess.run(["route", "print", "-4", "0.0.0.0"], capture_output=True, text=True,
                                timeout=10, creationflags=getattr(subprocess, "CREATE_NO_WINDOW", 0)).stdout
    except (OSError, subprocess.SubprocessError):
        return None
    best = None
    for line in output.splitlines():
        parts = line.split()
        if len(parts) >= 5 and parts[0] == "0.0.0.0" and parts[1] == "0.0.0.0":
            try:
                metric = int(parts[-1])
                socket.inet_aton(parts[2])
            except (ValueError, OSError):
                continue
            if best is None or metric < best[0]:
                best = (metric, parts[2])
    return best[1] if best else None


class PingMonitor:
    """Pings each target every 20 ms with IcmpSendEcho (no admin rights) and keeps
    per-second summaries: median, maximum, lost and spikes over 30 ms."""

    def __init__(self):
        self.lock = threading.Lock()
        self.targets = {}        # name -> address
        self.threads = {}
        self.summary = {}        # name -> {"t": time, ...}
        self.last_demand = 0.0
        self.available = os.name == "nt"

    def demand(self, name, address):
        if not self.available or not address:
            return
        self.last_demand = time.time()
        with self.lock:
            if self.targets.get(name) != address or name not in self.threads:
                self.targets[name] = address
                thread = threading.Thread(target=self._loop, args=(name, address), daemon=True)
                self.threads[name] = thread
                thread.start()

    def snapshot(self):
        now = time.time()
        with self.lock:
            return {name: {k: v for k, v in data.items() if k != "t"}
                    for name, data in self.summary.items() if now - data["t"] < 2.5}

    def _loop(self, name, address):
        import ctypes
        from ctypes import wintypes
        iphlpapi = ctypes.windll.iphlpapi
        iphlpapi.IcmpCreateFile.restype = wintypes.HANDLE
        iphlpapi.IcmpSendEcho.argtypes = [wintypes.HANDLE, wintypes.DWORD, ctypes.c_void_p, wintypes.WORD,
                                          ctypes.c_void_p, ctypes.c_void_p, wintypes.DWORD, wintypes.DWORD]
        iphlpapi.IcmpCloseHandle.argtypes = [wintypes.HANDLE]
        try:
            destination = int.from_bytes(socket.inet_aton(address), "little")
        except OSError:
            return
        handle = iphlpapi.IcmpCreateFile()
        payload = b"sunlink-probe-32-bytes-payload!!"
        reply = ctypes.create_string_buffer(28 + len(payload) + 8 + 64)
        samples, lost, window_start = [], 0, time.time()
        try:
            while self.targets.get(name) == address and time.time() - self.last_demand < SAMPLER_IDLE_STOP:
                start = time.perf_counter()
                ok = iphlpapi.IcmpSendEcho(handle, destination, payload, len(payload), None, reply,
                                           ctypes.sizeof(reply), 500)
                elapsed = (time.perf_counter() - start) * 1000.0
                if ok:
                    samples.append(elapsed)
                else:
                    lost += 1
                now = time.time()
                if now - window_start >= 1.0:
                    ordered = sorted(samples)
                    with self.lock:
                        self.summary[name] = {
                            "t": now,
                            "p50": round(ordered[len(ordered) // 2], 1) if ordered else None,
                            "max": round(ordered[-1], 1) if ordered else None,
                            "lost": lost,
                            # Isolated lost replies also happen towards the router (ICMP rate limits),
                            # so only slow replies count as spikes; losses are reported apart.
                            "spikes": sum(1 for v in samples if v > PING_SPIKE_MS),
                            "n": len(samples) + lost,
                        }
                    samples, lost, window_start = [], 0, now
                time.sleep(max(0.0, PING_INTERVAL - (time.perf_counter() - start)))
        finally:
            iphlpapi.IcmpCloseHandle(handle)
            with self.lock:
                if self.threads.get(name) is threading.current_thread():
                    del self.threads[name]


# ---------------------------------------------------------------------------
# In-memory history for the dashboard


def drop_biased_fields(record):
    if record.get("v", 1) < 2:
        for key in BIASED_IN_SCHEMA_1:
            record.pop(key, None)
    return record


def display_direct_pct(record):
    """Share of the frames the iPad showed that went to the panel without compositing
    (iPadOS 17.4+ renderer counters; overlays and the stream format can prevent it)."""
    frames, skipped, direct = (record.get(k) for k in ("display_frames", "display_skipped", "display_direct"))
    if not all(isinstance(v, (int, float)) for v in (frames, skipped, direct)):
        return None
    shown = frames - skipped
    return round(100.0 * direct / shown, 1) if shown > 0 else None


def compact(record):
    """The fields the dashboard draws, flattened."""
    record = drop_biased_fields(dict(record))
    pc = record.get("pc") or {}
    ping = record.get("ping") or {}
    ipad, router = ping.get("ipad") or {}, ping.get("router") or {}
    out = {"seq": record.get("seq"), "t": record.get("recv_t", record.get("t")), "type": record.get("type")}
    for key in ("latency_ms", "host_ms", "network_ms", "receive_ms", "queue_ms", "submit_ms", "display_ms",
                "fps", "gap_max_ms", "host_gap_max_ms", "late_frames", "extra_delay_max_ms",
                "receive_max_ms", "queue_max_ms", "rtt_ms", "rtt_var_ms", "mbps",
                "loss_pct", "dropped", "frames", "idr", "refresh_hz", "stalled_s", "thermal", "error"):
        if key in record:
            out[key] = record[key]
    if isinstance(record.get("queue_ms"), (int, float)) and isinstance(record.get("submit_ms"), (int, float)):
        out["queue_submit_ms"] = round(record["queue_ms"] + record["submit_ms"], 2)
    for key in ("display_skipped", "display_corrupt", "display_delay_ms", "meter_visible", "meter_style"):
        if key in record:
            out[key] = record[key]
    direct = display_direct_pct(record)
    if direct is not None:
        out["display_direct_pct"] = direct
    pointer = (record.get("input") or {}).get("pointer_hz")
    if pointer is not None:
        out["pointer_hz"] = pointer
    for key, name in (("enc_pct", "enc"), ("gpu_pct", "gpu"), ("cpu_pct", "cpu"), ("gpu_temp_c", "gpu_temp")):
        if key in pc:
            out[name] = pc[key]
    for prefix, data in (("ping_ipad", ipad), ("ping_router", router)):
        for key in ("p50", "max", "lost", "spikes"):
            if data.get(key) is not None:
                out[f"{prefix}_{key}"] = data[key]
    return out


class Store:
    """Recent sessions for the dashboard, loaded from the log files and kept current."""

    def __init__(self, directory):
        self.lock = threading.Lock()
        self.sessions = collections.OrderedDict()
        cutoff = time.time() - STORE_DAYS * 86400
        for record in load_records(directory):
            if record.get("recv_t", 0) >= cutoff:
                self.add(record)

    def add(self, record):
        session = record.get("session")
        if not session:
            return
        with self.lock:
            entry = self.sessions.get(session)
            if entry is None:
                entry = {"meta": {"session": session, "start": record.get("recv_t"), "src": record.get("src"),
                                  "client": record.get("client", {}), "stream": record.get("stream", {}),
                                  "display": [record.get("display_w"), record.get("display_h")]},
                         "records": []}
                self.sessions[session] = entry
            entry["meta"]["last"] = record.get("recv_t")
            entry["meta"]["stream"] = record.get("stream", entry["meta"]["stream"])
            if record.get("type") == "end":
                entry["meta"]["ended"] = True
            entry["records"].append(compact(record))

    def list(self):
        with self.lock:
            items = []
            for entry in self.sessions.values():
                meta = dict(entry["meta"])
                meta["windows"] = sum(1 for r in entry["records"] if r.get("type") == "window")
                items.append(meta)
        return sorted(items, key=lambda m: m.get("start") or 0, reverse=True)

    def records(self, session, after):
        with self.lock:
            entry = self.sessions.get(session)
            if entry is None:
                return None
            return [r for r in entry["records"] if (r.get("seq") or 0) > after]


def make_dashboard_server(store, port):
    page_path = os.path.join(os.path.dirname(os.path.abspath(__file__)), "dashboard.html")

    class Handler(http.server.BaseHTTPRequestHandler):
        def log_message(self, *args):
            pass

        def send(self, code, body, kind):
            self.send_response(code)
            self.send_header("Content-Type", kind)
            self.send_header("Cache-Control", "no-store")
            self.send_header("Content-Length", str(len(body)))
            self.end_headers()
            self.wfile.write(body)

        def do_GET(self):
            url = urllib.parse.urlparse(self.path)
            query = urllib.parse.parse_qs(url.query)
            if url.path in ("/", "/index.html"):
                try:
                    with open(page_path, "rb") as handle:
                        self.send(200, handle.read(), "text/html; charset=utf-8")
                except OSError:
                    self.send(500, b"dashboard.html not found", "text/plain")
            elif url.path == "/api/sessions":
                self.send(200, json.dumps(store.list()).encode(), "application/json")
            elif url.path == "/api/records":
                session = (query.get("session") or [""])[0]
                try:
                    after = int((query.get("after") or ["-1"])[0])
                except ValueError:
                    after = -1
                rows = store.records(session, after)
                if rows is None:
                    self.send(404, b"[]", "application/json")
                else:
                    self.send(200, json.dumps(rows, separators=(",", ":")).encode(), "application/json")
            else:
                self.send(404, b"not found", "text/plain")

    class Server(http.server.ThreadingHTTPServer):
        daemon_threads = True
        address_family = socket.AF_INET6

        def server_bind(self):
            self.socket.setsockopt(socket.IPPROTO_IPV6, socket.IPV6_V6ONLY, 0)
            super().server_bind()

    try:
        return Server(("::", port), Handler)
    except OSError:
        Server.address_family = socket.AF_INET
        Server.server_bind = http.server.ThreadingHTTPServer.server_bind
        return Server(("0.0.0.0", port), Handler)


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
    pinger = PingMonitor()
    gateway = None if args.no_ping else default_gateway()
    store = Store(args.dir)
    if args.http_port:
        try:
            server = make_dashboard_server(store, args.http_port)
            threading.Thread(target=server.serve_forever, daemon=True).start()
            log(args, f"Dashboard on http://localhost:{args.http_port}")
        except OSError as error:
            log(args, f"Dashboard disabled: {error}")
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
            if not args.no_ping and record["type"] != "end":
                pinger.demand("ipad", record["src"] if "." in record["src"] else None)
                pinger.demand("router", gateway)
                ping = pinger.snapshot()
                if ping:
                    record["ping"] = ping
            store.add(record)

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
                    records.append(drop_biased_fields(record))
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


STARTUP_LIMIT_S = 30.0


def steady_start(records):
    """Index of the first record after the start-up phase.

    Stalls, lost frames or near-empty windows in the first 30 s belong to start-up
    (display switching, first key frame); they are reported apart so they do not
    distort the figures for normal use.
    """
    if not records:
        return 0
    t0 = records[0].get("recv_t", records[0].get("t", 0))
    start = 0
    for index, record in enumerate(records):
        if record.get("recv_t", record.get("t", 0)) - t0 > STARTUP_LIMIT_S:
            break
        kind = record.get("type")
        if kind == "stall" or (kind == "window" and ((record.get("dropped") or 0) > 0 or (record.get("fps") or 0) < 5)):
            start = index + 1
    return start


def host_spikes(windows):
    """Seconds whose slowest frame spent over HOST_SPIKE_MS on the PC, per minute, and the
    median time between them (a steady period points to a timer on the PC)."""
    with_host = [r for r in windows if isinstance(r.get("host_max_ms"), (int, float))]
    if not with_host:
        return None, None
    times = [r.get("recv_t", r.get("t", 0)) for r in with_host if r["host_max_ms"] > HOST_SPIKE_MS]
    gaps = sorted(b - a for a, b in zip(times, times[1:]) if b - a > 1.5)
    period = gaps[len(gaps) // 2] if len(gaps) >= 3 else None
    return len(times) / (len(with_host) / 60.0), period


def summarise(session, all_records):
    start = steady_start(all_records)
    startup = all_records[:start]
    records = all_records[start:] or all_records[-1:]
    t0 = all_records[0].get("recv_t", all_records[0].get("t", 0))
    startup_info = None
    if startup:
        startup_info = {
            "seconds": records[0].get("recv_t", records[0].get("t", 0)) - t0,
            "stall_s": max(numbers(startup, "stalled_s"), default=0.0),
            "lost": int(sum(numbers(startup, "dropped"))),
            "first_receive_ms": max(numbers(startup, "receive_max_ms"), default=None),
        }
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

    seqs = sorted({r.get("seq") for r in all_records if isinstance(r.get("seq"), int)})
    expected = (seqs[-1] - seqs[0] + 1) if seqs else 0
    frames = sum(numbers(windows, "frames"))
    dropped = sum(numbers(windows, "dropped"))
    fps = numbers(windows, "fps")
    pointer = [v for v in numbers(windows, "pointer_hz", "input") if v > 0]
    gaps = numbers(windows, "gap_max_ms")

    def ping_values(target, key):
        values = []
        for record in windows:
            value = ((record.get("ping") or {}).get(target) or {}).get(key)
            if isinstance(value, (int, float)):
                values.append(float(value))
        return values

    s = {
        "session": session,
        "start": dt.datetime.fromtimestamp(t0),
        "startup": startup_info,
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
        "gap": gaps,
        "stutters_per_min": (sum(1 for v in gaps if v > STUTTER_GAP_MS) / (len(windows) / 60.0)
                             if windows else None),
        # Sunlink 23373e2+ compares each frame's arrival with its capture time on the host.
        "late_per_min": (sum(numbers(windows, "late_frames")) / (len(numbers(windows, "late_frames")) / 60.0)
                         if numbers(windows, "late_frames") else None),
        "extra_delay": numbers(windows, "extra_delay_max_ms"),
        "host_gap": numbers(windows, "host_gap_max_ms"),
        "host_spikes": host_spikes(windows),
        "ping_ipad_max": ping_values("ipad", "max"),
        "ping_ipad_spikes_per_min": (sum(ping_values("ipad", "spikes")) / (len(ping_values("ipad", "spikes")) / 60.0)
                                     if ping_values("ipad", "spikes") else None),
        "ping_router_max": ping_values("router", "max"),
        "refresh": numbers(windows, "refresh_hz"),
        "fps": fps,
        "fps_low_pct": 100.0 * sum(1 for v in fps if target and v < 0.95 * target) / len(fps) if fps else None,
        "loss_pct": 100.0 * dropped / frames if frames else None,
        "idr_per_min": sum(numbers(windows, "idr")) / (len(windows) / 60.0) if windows else None,
        "stalls": len(stall_runs),
        "stall_s": sum(stall_runs),
        "thermal_max": max(numbers(all_records, "thermal"), default=None),
        "thermal_serious_pct": (100.0 * sum(1 for v in numbers(windows, "thermal") if v >= 2) / len(windows)
                                if windows else None),
        "low_power": any(r.get("low_power") for r in all_records),
        "pointer": pointer,
        "enc": numbers(windows, "enc_pct", "pc"),
        "gpu": numbers(windows, "gpu_pct", "pc"),
        "cpu": numbers(windows, "cpu_pct", "pc"),
        "gpu_temp": numbers(windows, "gpu_temp_c", "pc"),
        "telemetry_loss_pct": 100.0 * (expected - len(seqs)) / expected if expected else None,
        "end_error": ends[-1].get("error") if ends else None,
    }
    # The iPad's own video renderer counters (Sunlink with iPadOS 17.4+). Frames it skipped
    # were received but never shown. Direct display is split by whether the meter was on
    # screen, because any overlay forces compositing.
    shown_windows = [r for r in windows if isinstance(r.get("display_frames"), (int, float))]
    s["display_windows"] = len(shown_windows)
    s["display_skipped_per_min"] = (sum(numbers(shown_windows, "display_skipped")) / (len(shown_windows) / 60.0)
                                    if shown_windows else None)
    s["display_corrupt"] = int(sum(numbers(shown_windows, "display_corrupt")))
    s["display_delay"] = numbers(shown_windows, "display_delay_ms")
    # By meter state: "off", "compact" or "full" (records before meter_style only say "on").
    s["display_direct_by_meter"] = {}
    for record in shown_windows:
        state = record.get("meter_style") or ("on" if record.get("meter_visible") else "off")
        group = s["display_direct_by_meter"].setdefault(state, [0, 0])
        group[0] += record.get("display_direct") or 0
        group[1] += record["display_frames"] - (record.get("display_skipped") or 0)
    return s


def advice(s):
    tips = []
    stream, target = s["stream"], s["stream"].get("fps") or 0
    queue50, host95 = percentile(s["queue"], 50), percentile(s["host"], 95)
    rtt95, var95 = percentile(s["rtt"], 95), percentile(s["rtt_var"], 95)
    if stream.get("pipeline") != "immediate decode" and queue50 is not None and target and queue50 > 250.0 / target:
        tips.append(f"Queue median {queue50:.1f} ms: try Immediate Video Decode (Frame Pacing off).")
    skipped = s.get("display_skipped_per_min")
    if skipped is not None and skipped > 60 and stream.get("pipeline") == "immediate decode":
        tips.append(f"The iPad skipped {skipped:.0f} received frames/min without showing them (frames that "
                    "arrive together replace each other): if motion looks uneven, Frame Pacing (Smoothest Video) "
                    "spaces them evenly at the cost of about one frame of latency.")
    ipad95, router95 = percentile(s["ping_ipad_max"], 95), percentile(s["ping_router_max"], 95)
    if ipad95 is not None and ipad95 > 40 and (router95 is None or router95 < 20):
        tips.append(f"Ping to the iPad reaches {ipad95:.0f} ms each second while the router stays fast: the iPad's "
                    "Wi-Fi link is weak or scanning; move closer to the router or keep it on 5/6 GHz.")
    if s["late_per_min"] is not None and s["late_per_min"] > 3:
        tips.append(f"The network delayed {s['late_per_min']:.0f} frames per minute by more than 40 ms: "
                    "the Wi-Fi link (usually the iPad's) is pausing.")
    if s["stutters_per_min"] and s["stutters_per_min"] > 3:
        tips.append(f"{s['stutters_per_min']:.0f} hitches per minute (frame gaps over {STUTTER_GAP_MS:.0f} ms).")
    if s["loss_pct"] and s["loss_pct"] > 0.2 or s["stalls"]:
        tips.append("Lost frames or stalls: lower the bitrate, use 5 GHz/6 GHz Wi-Fi close to the router, "
                    "or wire the PC.")
    if rtt95 is not None and (rtt95 > 10 or (var95 or 0) > 5):
        tips.append(f"RTT p95 {rtt95:.0f} ms (variance p95 {fmt(var95, 0)} ms): the Wi-Fi link adds delay; "
                    "check interference, band and distance.")
    spikes_per_min, period = s["host_spikes"]
    if spikes_per_min and spikes_per_min > 2:
        every = f", about every {period:.0f} s" if period else ""
        tips.append(f"The PC paused frames for over {HOST_SPIKE_MS:.0f} ms {spikes_per_min:.1f} times per minute{every}: "
                    "the delay is between capture and sending (Sunshine conversion or encoding), not the network. "
                    "With an NVIDIA GPU, a pause every 12 s came from Sunshine's realtime GPU priority: "
                    "turn off \"Use realtime priority in hardware accelerated gpu scheduling\" (nvenc_realtime_hags) "
                    "with HAGS on, which drops to high priority.")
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
        tips.append(f"{s['fps_low_pct']:.0f} % of seconds below 95 % of the target FPS without loss: the host "
                    "sends fewer frames while the screen does not change (Sunshine keeps at least 60 FPS); "
                    "this only matters if it also happens during motion.")
    startup = s["startup"]
    if startup and startup["seconds"] > 5:
        tips.append(f"Start-up took {startup['seconds']:.0f} s ({startup['lost']} frames lost, stall "
                    f"{startup['stall_s']:.1f} s): check whether it repeats in other sessions.")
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
    out.append("| Configuration | Min | Latency p50 | p95 | Queue p50 | Host p95 | RTT p95 | FPS p5 | Loss | Hitches/min | Stalls/h |")
    out.append("| --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- |")
    for key, group in groups.items():
        pool = lambda name: [v for s in group for v in s[name]]
        minutes = sum(s["minutes"] for s in group)
        frames_loss = [s["loss_pct"] for s in group if s["loss_pct"] is not None]
        stalls = sum(s["stalls"] for s in group)
        out.append(f"| {key} | {minutes:.1f} | {fmt(percentile(pool('latency'), 50))} | "
                   f"{fmt(percentile(pool('latency'), 95))} | {fmt(percentile(pool('queue'), 50))} | "
                   f"{fmt(percentile(pool('host'), 95))} | {fmt(percentile(pool('rtt'), 95), 0)} | "
                   f"{fmt(percentile(pool('fps'), 5))} | {fmt(mean(frames_loss), 2, ' %')} | "
                   f"{fmt(mean([s['stutters_per_min'] for s in group if s['stutters_per_min'] is not None]), 1)} | "
                   f"{fmt(stalls / (minutes / 60.0) if minutes else None, 1)} |")
    out.append("")

    out.append("## Sessions\n")
    for s in summaries:
        client = s["client"]
        out.append(f"### {s['start']:%Y-%m-%d %H:%M} · {s['session']} · {s['minutes']:.1f} min\n")
        out.append(f"- {s['config']}; {client.get('app')} on {client.get('device')} iPadOS {client.get('os')}; "
                   f"panel up to {client.get('max_fps')} Hz, measured {fmt(percentile(s['refresh'], 50), 0)} Hz; "
                   f"view {fmt(s['display'][0], 0)}x{fmt(s['display'][1], 0)} px.")
        if s["startup"]:
            st = s["startup"]
            out.append(f"- Start-up: stable video after {st['seconds']:.1f} s (stall {st['stall_s']:.1f} s, "
                       f"{st['lost']} frames lost, slowest first frame {fmt(st['first_receive_ms'])} ms); "
                       "excluded from the figures below.")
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
                   f"{fmt(s['fps_low_pct'], 0)} % of seconds under 95 % of target; hitches (gap > "
                   f"{STUTTER_GAP_MS:.0f} ms) {fmt(s['stutters_per_min'], 1)}/min; frames delayed by the network "
                   f"over 40 ms {fmt(s['late_per_min'], 1)}/min (extra delay p95 {fmt(percentile(s['extra_delay'], 95))} ms); "
                   f"host capture gap p95 {fmt(percentile(s['host_gap'], 95))} ms; worst gap p95 "
                   f"{fmt(percentile(s['gap'], 95))} ms, max {fmt(max(s['gap'], default=None))} ms; "
                   f"key frames {fmt(s['idr_per_min'], 1)}/min.")
        spikes_per_min, period = s["host_spikes"]
        if spikes_per_min is not None:
            out.append(f"- PC pauses (host latency over {HOST_SPIKE_MS:.0f} ms): {fmt(spikes_per_min, 1)}/min"
                       + (f", median interval {period:.1f} s." if period else "."))
        out.append(f"- Network: RTT p50 {fmt(percentile(s['rtt'], 50), 0)} ms, p95 {fmt(percentile(s['rtt'], 95), 0)} ms, "
                   f"variance p95 {fmt(percentile(s['rtt_var'], 95), 0)} ms; lost frames {fmt(s['loss_pct'], 3)} %; "
                   f"stalls {s['stalls']} ({s['stall_s']:.1f} s); bitrate mean {fmt(mean(s['mbps']))} Mbps, "
                   f"p95 {fmt(percentile(s['mbps'], 95))}.")
        if s["ping_ipad_max"]:
            out.append(f"- Wi-Fi probe (ping every 20 ms): iPad worst per second p50 {fmt(percentile(s['ping_ipad_max'], 50), 0)} ms, "
                       f"p95 {fmt(percentile(s['ping_ipad_max'], 95), 0)} ms, spikes over {PING_SPIKE_MS:.0f} ms "
                       f"{fmt(s['ping_ipad_spikes_per_min'], 1)}/min; router worst per second p95 "
                       f"{fmt(percentile(s['ping_router_max'], 95), 0)} ms.")
        out.append(f"- PC: NVENC p50/p95 {fmt(percentile(s['enc'], 50), 0)}/{fmt(percentile(s['enc'], 95), 0)} %, "
                   f"GPU {fmt(percentile(s['gpu'], 50), 0)}/{fmt(percentile(s['gpu'], 95), 0)} %, "
                   f"CPU {fmt(percentile(s['cpu'], 50), 0)}/{fmt(percentile(s['cpu'], 95), 0)} %, "
                   f"GPU temperature max {fmt(max(s['gpu_temp'], default=None), 0)} °C.")
        if s["display_windows"]:
            direct = ", ".join(f"meter {state} {fmt(100.0 * d / n if n else None, 0, ' %')}"
                               for state, (d, n) in sorted(s["display_direct_by_meter"].items()))
            out.append(f"- iPad video renderer: frames skipped (received, never shown) "
                       f"{fmt(s['display_skipped_per_min'], 1)}/min, corrupt {s['display_corrupt']}; shown directly "
                       f"without compositing: {direct}; renderer delay per frame p50 "
                       f"{fmt(percentile(s['display_delay'], 50), 2)} ms, p95 {fmt(percentile(s['display_delay'], 95), 2)}.")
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
        skipped = random.choice([0, 0, 0, 1, 2])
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
              "meter_visible": i % 20 < 5, "meter_style": ("compact" if i % 2 else "full") if i % 20 < 5 else "off",
              "display_frames": 120 - dropped, "display_skipped": skipped,
              "display_corrupt": 0, "display_direct": 0 if i % 20 < 5 else 120 - dropped - skipped,
              "display_delay_ms": round(random.uniform(0.5, 3.0), 2),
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
    p.add_argument("--http-port", type=int, default=DEFAULT_HTTP_PORT, help="dashboard port, 0 to disable")
    p.add_argument("--no-ping", action="store_true", help="do not ping the iPad and the router")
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
