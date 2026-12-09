"""Keeps the PC's own monitors on while Sunshine streams to Sunlink's virtual display.

Sunshine's display setting is global: with "ensure_only_display" it turns every other
monitor off for each session, and on reconnection it applies that again. This script lets
one Sunshine app extend the desktop instead, so the iPad becomes an extra monitor and the
PC keeps its own primary monitor.

1. While not streaming, remember the usual layout of the PC's monitors:

       python sunlink_display.py save

2. Use the watcher as the command of a Sunshine app (for example "Desktop (extended)"):

       pythonw.exe sunlink_display.py watch

While that app runs, the script keeps this layout whenever the virtual display is on: the
saved monitors with their saved modes and positions, the saved primary monitor primary,
and the virtual display beside them with the mode Sunshine gave it for the stream (read
while it is the only display, which Sunshine sets at each connection). Monitors are turned
on through the same Windows API Sunshine uses to turn them off (SetDisplayConfig), then
modes, positions and the primary are set with ChangeDisplaySettingsEx and checked. When
the app ends, Sunshine stops the script and reverts the displays itself.

Commands:
    status    list the displays, the saved layout and whether Windows accepts the layout
    save      remember the current layout of the PC's own monitors
    extend    extend once (the virtual display keeps its mode, or uses --width/--height/--fps)
    restore   only the saved monitors, with their saved layout (turns the virtual display off)
    watch     keep the extended layout while the process runs

Only the Python standard library is used. Windows only.
"""

import argparse
import ctypes
import datetime as dt
import json
import os
import sys
import time
from ctypes import wintypes

user32 = ctypes.WinDLL("user32", use_last_error=True)

ENUM_CURRENT_SETTINGS = -1

DM_POSITION = 0x20
DM_BITSPERPEL = 0x40000
DM_PELSWIDTH = 0x80000
DM_PELSHEIGHT = 0x100000
DM_DISPLAYFREQUENCY = 0x400000

CDS_UPDATEREGISTRY = 0x1
CDS_SET_PRIMARY = 0x10
CDS_NORESET = 0x10000000
DISP_CHANGE_SUCCESSFUL = 0

QDC_ALL_PATHS = 0x1
QDC_ONLY_ACTIVE_PATHS = 0x2
QDC_VIRTUAL_MODE_AWARE = 0x10
SDC_TOPOLOGY_SUPPLIED = 0x10
SDC_USE_SUPPLIED_DISPLAY_CONFIG = 0x20
SDC_VALIDATE = 0x40
SDC_APPLY = 0x80
SDC_SAVE_TO_DATABASE = 0x200
SDC_ALLOW_CHANGES = 0x400
SDC_ALLOW_PATH_ORDER_CHANGES = 0x2000
SDC_VIRTUAL_MODE_AWARE = 0x8000
DISPLAYCONFIG_PATH_ACTIVE = 0x1
DISPLAYCONFIG_PATH_MODE_IDX_INVALID = 0xFFFFFFFF
DISPLAYCONFIG_DEVICE_INFO_GET_SOURCE_NAME = 1
DISPLAYCONFIG_DEVICE_INFO_GET_TARGET_NAME = 2
ERROR_INSUFFICIENT_BUFFER = 122

# Hardware ID of the virtual display that Sunshine streams (Virtual Display Driver by
# MikeTheTech), as it appears in the monitor's device path.
DEFAULT_VIRTUAL_ID = "MTT1337"

DATA_DIR = os.path.join(os.environ.get("LOCALAPPDATA", "."), "Sunlink")
LOG_PATH = os.path.join(DATA_DIR, "display.log")
LAYOUT_PATH = os.path.join(DATA_DIR, "display-layout.json")


class _DISPLAY_FIELDS(ctypes.Structure):
    _fields_ = [("dmPosition", wintypes.POINTL),
                ("dmDisplayOrientation", wintypes.DWORD),
                ("dmDisplayFixedOutput", wintypes.DWORD)]


class DEVMODEW(ctypes.Structure):
    _fields_ = [("dmDeviceName", wintypes.WCHAR * 32),
                ("dmSpecVersion", wintypes.WORD),
                ("dmDriverVersion", wintypes.WORD),
                ("dmSize", wintypes.WORD),
                ("dmDriverExtra", wintypes.WORD),
                ("dmFields", wintypes.DWORD),
                ("display", _DISPLAY_FIELDS),
                ("dmColor", ctypes.c_short),
                ("dmDuplex", ctypes.c_short),
                ("dmYResolution", ctypes.c_short),
                ("dmTTOption", ctypes.c_short),
                ("dmCollate", ctypes.c_short),
                ("dmFormName", wintypes.WCHAR * 32),
                ("dmLogPixels", wintypes.WORD),
                ("dmBitsPerPel", wintypes.DWORD),
                ("dmPelsWidth", wintypes.DWORD),
                ("dmPelsHeight", wintypes.DWORD),
                ("dmDisplayFlags", wintypes.DWORD),
                ("dmDisplayFrequency", wintypes.DWORD),
                ("dmICMMethod", wintypes.DWORD),
                ("dmICMIntent", wintypes.DWORD),
                ("dmMediaType", wintypes.DWORD),
                ("dmDitherType", wintypes.DWORD),
                ("dmReserved1", wintypes.DWORD),
                ("dmReserved2", wintypes.DWORD),
                ("dmPanningWidth", wintypes.DWORD),
                ("dmPanningHeight", wintypes.DWORD)]


class LUID(ctypes.Structure):
    _fields_ = [("LowPart", wintypes.DWORD), ("HighPart", wintypes.LONG)]


class DISPLAYCONFIG_RATIONAL(ctypes.Structure):
    _fields_ = [("Numerator", ctypes.c_uint32), ("Denominator", ctypes.c_uint32)]


class DISPLAYCONFIG_PATH_SOURCE_INFO(ctypes.Structure):
    _fields_ = [("adapterId", LUID), ("id", ctypes.c_uint32), ("modeInfoIdx", ctypes.c_uint32),
                ("statusFlags", ctypes.c_uint32)]


class DISPLAYCONFIG_PATH_TARGET_INFO(ctypes.Structure):
    _fields_ = [("adapterId", LUID), ("id", ctypes.c_uint32), ("modeInfoIdx", ctypes.c_uint32),
                ("outputTechnology", ctypes.c_uint32), ("rotation", ctypes.c_uint32),
                ("scaling", ctypes.c_uint32), ("refreshRate", DISPLAYCONFIG_RATIONAL),
                ("scanLineOrdering", ctypes.c_uint32), ("targetAvailable", wintypes.BOOL),
                ("statusFlags", ctypes.c_uint32)]


class DISPLAYCONFIG_PATH_INFO(ctypes.Structure):
    _fields_ = [("sourceInfo", DISPLAYCONFIG_PATH_SOURCE_INFO),
                ("targetInfo", DISPLAYCONFIG_PATH_TARGET_INFO),
                ("flags", ctypes.c_uint32)]


class DISPLAYCONFIG_MODE_INFO(ctypes.Structure):
    # The 48-byte union (target mode, source mode or desktop image) is not read here.
    _fields_ = [("infoType", ctypes.c_uint32), ("id", ctypes.c_uint32), ("adapterId", LUID),
                ("data", ctypes.c_uint64 * 6)]


class DISPLAYCONFIG_DEVICE_INFO_HEADER(ctypes.Structure):
    _fields_ = [("type", ctypes.c_uint32), ("size", ctypes.c_uint32), ("adapterId", LUID),
                ("id", ctypes.c_uint32)]


class DISPLAYCONFIG_SOURCE_DEVICE_NAME(ctypes.Structure):
    _fields_ = [("header", DISPLAYCONFIG_DEVICE_INFO_HEADER),
                ("viewGdiDeviceName", wintypes.WCHAR * 32)]


class DISPLAYCONFIG_TARGET_DEVICE_NAME(ctypes.Structure):
    _fields_ = [("header", DISPLAYCONFIG_DEVICE_INFO_HEADER), ("flags", ctypes.c_uint32),
                ("outputTechnology", ctypes.c_uint32), ("edidManufactureId", ctypes.c_uint16),
                ("edidProductCodeId", ctypes.c_uint16), ("connectorInstance", ctypes.c_uint32),
                ("monitorFriendlyDeviceName", wintypes.WCHAR * 64),
                ("monitorDevicePath", wintypes.WCHAR * 128)]


assert ctypes.sizeof(DEVMODEW) == 220
assert ctypes.sizeof(DISPLAYCONFIG_PATH_INFO) == 72
assert ctypes.sizeof(DISPLAYCONFIG_MODE_INFO) == 64
assert ctypes.sizeof(DISPLAYCONFIG_TARGET_DEVICE_NAME) == 420
assert ctypes.sizeof(DISPLAYCONFIG_SOURCE_DEVICE_NAME) == 84

user32.EnumDisplaySettingsExW.argtypes = [wintypes.LPCWSTR, wintypes.DWORD, ctypes.POINTER(DEVMODEW), wintypes.DWORD]
user32.EnumDisplaySettingsExW.restype = wintypes.BOOL
user32.ChangeDisplaySettingsExW.argtypes = [wintypes.LPCWSTR, ctypes.POINTER(DEVMODEW), wintypes.HWND, wintypes.DWORD, wintypes.LPVOID]
user32.ChangeDisplaySettingsExW.restype = wintypes.LONG
user32.GetDisplayConfigBufferSizes.argtypes = [ctypes.c_uint32, ctypes.POINTER(ctypes.c_uint32), ctypes.POINTER(ctypes.c_uint32)]
user32.GetDisplayConfigBufferSizes.restype = wintypes.LONG
user32.QueryDisplayConfig.argtypes = [ctypes.c_uint32, ctypes.POINTER(ctypes.c_uint32), ctypes.POINTER(DISPLAYCONFIG_PATH_INFO),
                                      ctypes.POINTER(ctypes.c_uint32), ctypes.POINTER(DISPLAYCONFIG_MODE_INFO), ctypes.c_void_p]
user32.QueryDisplayConfig.restype = wintypes.LONG
user32.SetDisplayConfig.argtypes = [ctypes.c_uint32, ctypes.POINTER(DISPLAYCONFIG_PATH_INFO), ctypes.c_uint32,
                                    ctypes.POINTER(DISPLAYCONFIG_MODE_INFO), ctypes.c_uint32]
user32.SetDisplayConfig.restype = wintypes.LONG
user32.DisplayConfigGetDeviceInfo.argtypes = [ctypes.POINTER(DISPLAYCONFIG_DEVICE_INFO_HEADER)]
user32.DisplayConfigGetDeviceInfo.restype = wintypes.LONG


def log(message):
    line = f"{dt.datetime.now():%Y-%m-%d %H:%M:%S} {message}"
    if sys.stdout is not None:
        print(line, flush=True)
    try:
        os.makedirs(DATA_DIR, exist_ok=True)
        with open(LOG_PATH, "a", encoding="utf-8") as handle:
            handle.write(line + "\n")
    except OSError:
        pass


# --- Windows display configuration (CCD) -------------------------------------------------

def ccd_query(flags):
    num_paths, num_modes = ctypes.c_uint32(), ctypes.c_uint32()
    for _ in range(5):
        result = user32.GetDisplayConfigBufferSizes(flags, ctypes.byref(num_paths), ctypes.byref(num_modes))
        if result:
            raise OSError(f"GetDisplayConfigBufferSizes failed: {result}")
        paths = (DISPLAYCONFIG_PATH_INFO * max(num_paths.value, 1))()
        modes = (DISPLAYCONFIG_MODE_INFO * max(num_modes.value, 1))()
        result = user32.QueryDisplayConfig(flags, ctypes.byref(num_paths), paths, ctypes.byref(num_modes), modes, None)
        if result == ERROR_INSUFFICIENT_BUFFER:
            continue  # The configuration changed between both calls.
        if result:
            raise OSError(f"QueryDisplayConfig failed: {result}")
        return paths, num_paths.value, modes, num_modes.value
    raise OSError("QueryDisplayConfig kept changing")


def _device_info(info, info_type, adapter, target_or_source_id):
    info.header.type = info_type
    info.header.size = ctypes.sizeof(info)
    info.header.adapterId = adapter
    info.header.id = target_or_source_id
    header = ctypes.cast(ctypes.pointer(info), ctypes.POINTER(DISPLAYCONFIG_DEVICE_INFO_HEADER))
    return user32.DisplayConfigGetDeviceInfo(header)


def target_hardware_id(path):
    """Monitor hardware ID (e.g. AUS27BC) from \\\\?\\DISPLAY#AUS27BC#...; empty if unknown."""
    info = DISPLAYCONFIG_TARGET_DEVICE_NAME()
    if _device_info(info, DISPLAYCONFIG_DEVICE_INFO_GET_TARGET_NAME, path.targetInfo.adapterId, path.targetInfo.id):
        return ""
    parts = info.monitorDevicePath.split("#")
    return parts[1] if len(parts) > 1 else ""


def source_gdi_name(path):
    info = DISPLAYCONFIG_SOURCE_DEVICE_NAME()
    if _device_info(info, DISPLAYCONFIG_DEVICE_INFO_GET_SOURCE_NAME, path.sourceInfo.adapterId, path.sourceInfo.id):
        return ""
    return info.viewGdiDeviceName


def luid_key(luid):
    return (luid.HighPart, luid.LowPart)


def active_displays():
    """The displays on the desktop: GDI name, hardware ID, mode and position."""
    paths, count, _, _ = ccd_query(QDC_ONLY_ACTIVE_PATHS)
    result = []
    for path in paths[:count]:
        name = source_gdi_name(path)
        mode = DEVMODEW(dmSize=ctypes.sizeof(DEVMODEW))
        if not name or not user32.EnumDisplaySettingsExW(name, ENUM_CURRENT_SETTINGS, ctypes.byref(mode), 0):
            continue
        x, y = mode.display.dmPosition.x, mode.display.dmPosition.y
        result.append({"name": name, "id": target_hardware_id(path), "width": mode.dmPelsWidth,
                       "height": mode.dmPelsHeight, "hz": mode.dmDisplayFrequency, "x": x, "y": y,
                       "primary": x == 0 and y == 0})
    return result


def available_ids():
    """Hardware IDs of every monitor Windows can show something on right now."""
    paths, count, _, _ = ccd_query(QDC_ALL_PATHS)
    return {target_hardware_id(path) for path in paths[:count] if path.targetInfo.targetAvailable} - {""}


def validate_current():
    """What Sunshine checks before changing displays (libdisplaydevice's API access test)."""
    paths, count, modes, mode_count = ccd_query(QDC_ONLY_ACTIVE_PATHS | QDC_VIRTUAL_MODE_AWARE)
    return user32.SetDisplayConfig(count, paths, mode_count, modes,
                                   SDC_VALIDATE | SDC_USE_SUPPLIED_DISPLAY_CONFIG | SDC_VIRTUAL_MODE_AWARE)


def activate(ids):
    """Turns on exactly these monitors as an extended desktop; the rest go off.
    Active monitors keep their source; the others get a free one of their adapter."""
    paths, count, _, _ = ccd_query(QDC_ALL_PATHS)
    paths = paths[:count]
    chosen, used = {}, set()
    for only_active in (True, False):
        for path in paths:
            hw = target_hardware_id(path)
            source = (luid_key(path.sourceInfo.adapterId), path.sourceInfo.id)
            if hw not in ids or hw in chosen or source in used:
                continue
            if only_active and not path.flags & DISPLAYCONFIG_PATH_ACTIVE:
                continue
            if not only_active and not path.targetInfo.targetAvailable:
                continue
            chosen[hw] = path
            used.add(source)
    if not chosen:
        return -1, set(ids)
    new_paths = (DISPLAYCONFIG_PATH_INFO * len(chosen))(*chosen.values())
    for path in new_paths:
        path.flags = DISPLAYCONFIG_PATH_ACTIVE
        path.sourceInfo.modeInfoIdx = DISPLAYCONFIG_PATH_MODE_IDX_INVALID
        path.targetInfo.modeInfoIdx = DISPLAYCONFIG_PATH_MODE_IDX_INVALID
    # Same order as libdisplaydevice: the modes Windows remembers for this set of monitors,
    # or let Windows pick them; set_modes() fixes them afterwards either way.
    result = user32.SetDisplayConfig(len(chosen), new_paths, 0, None,
                                     SDC_APPLY | SDC_TOPOLOGY_SUPPLIED | SDC_ALLOW_PATH_ORDER_CHANGES)
    if result:
        log(f"SetDisplayConfig with the remembered layout failed ({result}); letting Windows choose the modes.")
        result = user32.SetDisplayConfig(len(chosen), new_paths, 0, None,
                                         SDC_APPLY | SDC_USE_SUPPLIED_DISPLAY_CONFIG | SDC_ALLOW_CHANGES
                                         | SDC_SAVE_TO_DATABASE)
    return result, set(ids) - set(chosen)


def stage_mode(name, width, height, hz, x, y, primary=False):
    """Queues a mode and position for one active display; apply_staged() applies them."""
    mode = DEVMODEW(dmSize=ctypes.sizeof(DEVMODEW))
    mode.dmFields = DM_POSITION | DM_BITSPERPEL | DM_PELSWIDTH | DM_PELSHEIGHT | DM_DISPLAYFREQUENCY
    mode.dmBitsPerPel = 32
    mode.dmPelsWidth, mode.dmPelsHeight, mode.dmDisplayFrequency = width, height, hz
    mode.display.dmPosition.x, mode.display.dmPosition.y = x, y
    flags = CDS_UPDATEREGISTRY | CDS_NORESET | (CDS_SET_PRIMARY if primary else 0)
    return user32.ChangeDisplaySettingsExW(name, ctypes.byref(mode), None, flags, None)


def apply_staged():
    return user32.ChangeDisplaySettingsExW(None, None, None, 0, None)


# --- Layouts --------------------------------------------------------------------------------

def describe(display):
    where = f"{display['width']}x{display['height']}@{display['hz']} at ({display['x']},{display['y']})"
    name = display.get("name", "")
    return f"{name} {display['id']} {where}{' primary' if display['primary'] else ''}".strip()


def is_virtual(display, args):
    return display["id"].upper() == args.virtual_id.upper()


def load_layout():
    try:
        with open(LAYOUT_PATH, encoding="utf-8") as handle:
            layout = json.load(handle)
        return layout if isinstance(layout, list) and layout else None
    except (OSError, ValueError):
        return None


def matches(display, wanted):
    return (display["width"] == wanted["width"] and display["height"] == wanted["height"]
            and abs(display["hz"] - wanted["hz"]) <= 1
            and display["x"] == wanted["x"] and display["y"] == wanted["y"])


def layout_matches(current, wanted):
    by_id = {d["id"]: d for d in current}
    return (all(w["id"] in by_id and matches(by_id[w["id"]], w) for w in wanted)
            and {d["id"] for d in current} == {w["id"] for w in wanted})


def extended_layout(layout, virtual_id, virtual_mode, side, available):
    """Saved monitors that are connected plus the virtual display beside them, or None
    while the saved primary monitor is not connected."""
    own = [dict(d) for d in layout if d["id"] in available]
    if not any(d["primary"] for d in own):
        return None
    width, height, hz = virtual_mode
    if side == "left":
        outer = min(own, key=lambda d: d["x"])
        x, y = outer["x"] - width, outer["y"]
    else:
        outer = max(own, key=lambda d: d["x"] + d["width"])
        x, y = outer["x"] + outer["width"], outer["y"]
    return own + [{"id": virtual_id, "width": width, "height": height, "hz": hz, "x": x, "y": y,
                   "primary": False}]


def apply_layout(wanted, label):
    """Turns on the wanted displays (and off the rest), sets their modes, positions and
    primary, and checks the result."""
    ids = {w["id"] for w in wanted}
    current = active_displays()
    if {d["id"] for d in current} != ids:
        result, missing = activate(ids)
        if missing:
            log(f"Not connected: {', '.join(sorted(missing))}.")
        if result:
            log(f"SetDisplayConfig failed: {result}")
            return False
        time.sleep(0.5)
        current = active_displays()
    names = {d["id"]: d["name"] for d in current}
    # The new primary goes first so the old one can leave 0,0.
    for w in sorted(wanted, key=lambda w: not w["primary"]):
        if w["id"] not in names:
            log(f"{w['id']} did not turn on.")
            return False
        result = stage_mode(names[w["id"]], w["width"], w["height"], w["hz"], w["x"], w["y"], w["primary"])
        if result != DISP_CHANGE_SUCCESSFUL:
            log(f"Staging {w['id']} failed: {result}")
    result = apply_staged()
    if result != DISP_CHANGE_SUCCESSFUL:
        log(f"Applying the modes failed: {result}")
        return False
    time.sleep(0.5)
    current = active_displays()
    ok = layout_matches(current, wanted)
    log(f"{label}{'' if ok else ' (differs from the wanted layout)'}: " + "; ".join(describe(d) for d in current))
    return ok


# --- Commands -------------------------------------------------------------------------------

def save(args):
    own = [d for d in active_displays() if not is_virtual(d, args)]
    if not own:
        log("No monitors of the PC are on; nothing saved.")
        return 1
    if not any(d["primary"] for d in own):
        log("The primary display is not one of the PC's monitors (is a stream running?); nothing saved.")
        return 1
    layout = [{k: d[k] for k in ("id", "width", "height", "hz", "x", "y", "primary")} for d in own]
    os.makedirs(DATA_DIR, exist_ok=True)
    with open(LAYOUT_PATH, "w", encoding="utf-8") as handle:
        json.dump(layout, handle, indent=2)
    log("Saved layout: " + "; ".join(describe(d) for d in layout))
    return 0


def need_layout():
    layout = load_layout()
    if layout is None:
        log(f"No saved layout in {LAYOUT_PATH}; run 'save' while not streaming.")
    return layout


def extend(args):
    layout = need_layout()
    if layout is None:
        return 1
    virtual = next((d for d in active_displays() if is_virtual(d, args)), None)
    mode = (virtual["width"], virtual["height"], virtual["hz"]) if virtual else (args.width, args.height, args.fps)
    wanted = extended_layout(layout, args.virtual_id, mode, args.side, available_ids())
    if wanted is None:
        log("The saved primary monitor is not connected.")
        return 1
    if args.dry_run:
        log("Dry run: " + "; ".join(describe(w) for w in wanted))
        return 0
    return 0 if apply_layout(wanted, "Extended") else 1


def restore(args):
    layout = need_layout()
    if layout is None:
        return 1
    wanted = [dict(d) for d in layout if d["id"] in available_ids()]
    if not any(d["primary"] for d in wanted):
        log("The saved primary monitor is not connected.")
        return 1
    if args.dry_run:
        log("Dry run: " + "; ".join(describe(w) for w in wanted))
        return 0
    return 0 if apply_layout(wanted, "Restored") else 1


def client_mode():
    """The stream's mode as Sunshine passes it to the app, if it does."""
    try:
        return (int(os.environ["SUNSHINE_CLIENT_WIDTH"]), int(os.environ["SUNSHINE_CLIENT_HEIGHT"]),
                int(os.environ["SUNSHINE_CLIENT_FPS"]))
    except (KeyError, ValueError):
        return None


def watch(args):
    # Sunshine ends the session when an app's command exits, so this loop never returns:
    # after repeated failures it only stops changing the displays.
    layout = need_layout()
    virtual_mode = None
    failures, last_attempt, waiting_logged = 0, 0.0, False
    log(f"Watching (virtual {args.virtual_id}; Sunshine's client mode {client_mode()}).")
    while True:
        try:
            current = active_displays()
            virtual = next((d for d in current if is_virtual(d, args)), None)
            if virtual is not None and layout is not None:
                if len(current) == 1:
                    mode = (virtual["width"], virtual["height"], virtual["hz"])
                    if mode != virtual_mode:
                        log("Sunshine streams the virtual display at {}x{}@{}.".format(*mode))
                    virtual_mode, failures = mode, 0
                mode = virtual_mode or client_mode() or (virtual["width"], virtual["height"], virtual["hz"])
                wanted = extended_layout(layout, args.virtual_id, mode, args.side, available_ids())
                if wanted is None:
                    if not waiting_logged:
                        log("Waiting for the saved primary monitor to be connected.")
                        waiting_logged = True
                elif (not layout_matches(current, wanted) and failures < 3
                      and time.monotonic() - last_attempt >= args.cooldown):
                    waiting_logged = False
                    last_attempt = time.monotonic()
                    # Let Sunshine (or Windows) finish its own change first.
                    time.sleep(args.settle)
                    if any(is_virtual(d, args) for d in active_displays()):
                        if apply_layout(wanted, "Extended"):
                            failures = 0
                        else:
                            failures += 1
                            if failures >= 3:
                                log("Extending failed three times in a row; leaving the displays as they are "
                                    "until Sunshine sets them again.")
        except Exception as error:  # Keep watching through transient API errors.
            log(f"Error: {error!r}")
        time.sleep(args.interval)


def status(args):
    for display in active_displays():
        print(describe(display))
    on = {d["id"] for d in active_displays()}
    off = sorted(available_ids() - on)
    print("Connected but off:", ", ".join(off) if off else "none")
    layout = load_layout()
    print("Saved layout:", "; ".join(describe(d) for d in layout) if layout else "none")
    print("Windows accepts the current layout (Sunshine's check):", "yes" if validate_current() == 0 else
          f"no ({validate_current()})")
    return 0


def main():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("command", choices=["status", "save", "extend", "restore", "watch"])
    parser.add_argument("--virtual-id", default=DEFAULT_VIRTUAL_ID, help="hardware ID of the streamed virtual display")
    parser.add_argument("--side", choices=["right", "left"], default="right",
                        help="where the virtual display goes relative to the saved monitors")
    parser.add_argument("--width", type=int, default=2752, help="virtual display mode for extend without a stream")
    parser.add_argument("--height", type=int, default=2064)
    parser.add_argument("--fps", type=int, default=120)
    parser.add_argument("--interval", type=float, default=1.0, help="seconds between checks in watch")
    parser.add_argument("--settle", type=float, default=1.5, help="seconds to wait before changing the displays")
    parser.add_argument("--cooldown", type=float, default=5.0, help="minimum seconds between attempts")
    parser.add_argument("--dry-run", action="store_true")
    args = parser.parse_args()
    commands = {"status": status, "save": save, "extend": extend, "restore": restore, "watch": watch}
    return commands[args.command](args)


if __name__ == "__main__":
    sys.exit(main())
