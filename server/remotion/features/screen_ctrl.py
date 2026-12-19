"""Monitor control: brightness (DDC/CI via screen-brightness-control), night light
(gamma ramp), colour filters, HDR status."""

from __future__ import annotations

import ctypes
import importlib.util
import threading
import time

# Lazy import: screen_brightness_control pulls in wmi/win32com, and touching COM
# on the asyncio thread breaks WinRT async calls.  ScreenController methods are
# always executed on a dedicated worker thread (see server._screen_call).
SBC_AVAILABLE = importlib.util.find_spec("screen_brightness_control") is not None
_sbc = None


def _sbc_mod():
    global _sbc
    if _sbc is None:
        import screen_brightness_control as mod
        _sbc = mod
    return _sbc

COLOR_FILTERS = [
    {"id": "none", "name": "Нет"},
    {"id": "monochrome", "name": "Монохром"},
    {"id": "invert", "name": "Инверсия"},
]
COLOR_MODES = [
    {"id": "auto", "name": "Авто"},
    {"id": "srgb", "name": "sRGB"},
    {"id": "native", "name": "Родной"},
]


class ScreenController:
    def __init__(self, settings_provider):
        self._settings = settings_provider
        self._lock = threading.RLock()
        self._cache = {"ts": 0.0, "monitors": []}
        self._gamma = {0: {"night": False, "warmth": 4500, "filter": "none", "schedule_mode": "off",
                           "schedule_start": "22:00", "schedule_end": "07:00"}}
        self._brightness_override: dict[int, int] = {}
        self._hdr = {}
        self._last_set = 0.0
        self._device_names = self._enumerate_display_devices()
        self._gamma_works: bool | None = None

    # ---------------------------------------------------------- gamma probe
    def _probe_gamma(self) -> bool:
        """Check whether Windows allows changing the display gamma ramp here."""
        if self._gamma_works is not None:
            return self._gamma_works
        ok = False
        try:
            gdi32 = ctypes.windll.gdi32
            gdi32.CreateDCW.restype = ctypes.c_void_p
            gdi32.SetDeviceGammaRamp.argtypes = [ctypes.c_void_p, ctypes.c_void_p]
            gdi32.SetDeviceGammaRamp.restype = ctypes.c_int
            ramp = (ctypes.c_ushort * 768)()
            for i in range(256):
                ramp[i * 3] = ramp[i * 3 + 1] = ramp[i * 3 + 2] = i * 257
            for dev in self._device_names:
                hdc = gdi32.CreateDCW("DISPLAY", dev, None, None)
                if hdc:
                    if gdi32.SetDeviceGammaRamp(hdc, ctypes.byref(ramp)):
                        ok = True
                    gdi32.DeleteDC(hdc)
                if ok:
                    break
        except Exception:
            ok = False
        self._gamma_works = ok
        return ok

    # ------------------------------------------------- monitor enumeration
    @staticmethod
    def _enumerate_display_devices() -> list[str]:
        names = []
        try:
            from ctypes import wintypes
            class DISPLAY_DEVICEW(ctypes.Structure):
                _fields_ = [("cb", wintypes.DWORD), ("DeviceName", wintypes.WCHAR * 32),
                            ("DeviceString", wintypes.WCHAR * 128), ("StateFlags", wintypes.DWORD),
                            ("DeviceID", wintypes.WCHAR * 128), ("DeviceKey", wintypes.WCHAR * 128)]
            i = 0
            while True:
                dd = DISPLAY_DEVICEW()
                dd.cb = ctypes.sizeof(DISPLAY_DEVICEW)
                if not ctypes.windll.user32.EnumDisplayDevicesW(None, i, ctypes.byref(dd), 0):
                    break
                if dd.StateFlags & 0x1:  # DISPLAY_DEVICE_ATTACHED_TO_DESKTOP
                    names.append(dd.DeviceName)
                i += 1
        except Exception:
            pass
        return names or [r"\\.\DISPLAY1"]

    def _cfg(self) -> dict:
        return self._settings().get("screen", {})

    def _enumerate(self) -> list[dict]:
        monitors: list[dict] = []
        cfg = self._cfg()
        names = cfg.get("display_names", {})
        allowed = cfg.get("monitors", [])
        if not SBC_AVAILABLE:
            return monitors
        try:
            sbc = _sbc_mod()
            infos = sbc.list_monitors_info()
        except Exception:
            infos = []
        for info in infos:
            idx = info.get("index", len(monitors))
            mid = f"m{idx}"
            model = " ".join(x for x in [info.get("manufacturer"), info.get("model")] if x) or info.get("name") or f"Монитор {idx + 1}"
            name = names.get(mid) or info.get("name") or model
            if allowed and mid not in allowed:
                continue
            method_cls = info.get("method")
            mname = getattr(method_cls, "__name__", "") if method_cls else ""
            method = "ddc" if mname == "VCP" else ("wmi" if mname in ("WMI", "Wmi") else "none")
            monitors.append({
                "id": mid, "index": idx, "name": name, "model": model,
                "manufacturer": info.get("manufacturer") or "", "serial": info.get("serial") or "",
                "method": method, "software": False, "supports_brightness": method in ("ddc", "wmi"),
            })
        return monitors

    def _read_brightness(self, monitors: list[dict]) -> dict[int, int]:
        out: dict[int, int] = {}
        if not SBC_AVAILABLE:
            return out
        sbc = _sbc_mod()
        for m in monitors:
            if not m["supports_brightness"]:
                continue
            try:
                v = sbc.get_brightness(display=m["index"])
                if isinstance(v, list):
                    v = v[0] if v else None
                if v is not None:
                    out[int(m["index"])] = int(v)
            except Exception:
                try:
                    v = sbc.get_brightness()
                    if isinstance(v, list) and m["index"] < len(v):
                        out[int(m["index"])] = int(v[m["index"]])
                except Exception:
                    pass
        return out

    def _night_state(self, g: dict) -> dict:
        works = self._probe_gamma()
        return {
            "enabled": bool(g.get("night")) and works,
            "warmth": int(g.get("warmth", 4500)),
            "schedule_mode": g.get("schedule_mode", "off"),
            "schedule_start": g.get("schedule_start", "22:00"),
            "schedule_end": g.get("schedule_end", "07:00"),
            "filter": g.get("filter", "none") if works else "none",
            "supported": works,
            "reason": None if works else "Windows не разрешает изменять гамму экрана на этом ПК (ночной режим недоступен)",
        }

    def snapshot(self, force: bool = False) -> dict:
        with self._lock:
            now = time.time()
            if not force and now - self._cache["ts"] < 1.0 and self._cache["monitors"]:
                return self._cache["data"]
            monitors = self._enumerate()
            bright = self._read_brightness(monitors)
            for m in monitors:
                idx = m["index"]
                val = bright.get(idx)
                if val is None:
                    val = self._brightness_override.get(idx, 0)
                m["brightness"] = val
                m["hdr"] = {
                    "supported": False, "enabled": bool(self._hdr.get(m["id"], False)),
                    "reason": "Монитор не поддерживает HDR или управление HDR недоступно в этой версии Windows",
                    "auto_supported": False, "auto": False, "sdr_brightness": 50,
                }
                m["color_mode"] = {"value": "auto", "supported": False,
                                   "reason": "Требуется Windows 11 и поддержка монитором"}
            g = self._gamma[0]
            data = {
                "monitors": monitors,
                "night_light": self._night_state(g),
                "filters": COLOR_FILTERS,
                "filter": g.get("filter", "none"),
                "profiles": [{"id": "default", "name": "По умолчанию для устройства"},
                             {"id": "srgb", "name": "sRGB"}],
                "profile": "default",
                "color_mode": {"value": "auto", "supported": False,
                               "reason": "Требуется Windows 11 и поддержка монитором"},
                "updated": now,
            }
            self._cache = {"ts": now, "monitors": monitors, "data": data}
            return data

    # ------------------------------------------------------ gamma helpers
    def _gamma_ramp_for(self, g: dict) -> ctypes.Array:
        ramp = (ctypes.c_ushort * (256 * 3))()
        warmth = int(g.get("warmth", 4500))
        w = (6500 - max(2700, min(6500, warmth))) / (6500 - 2700)  # 0..1
        gg = 1.0 - 0.20 * w
        gb = 1.0 - 0.62 * w
        filt = g.get("filter", "none")
        night = bool(g.get("night"))
        for i in range(256):
            r = i / 255.0
            gr_ = 1.0
            gg_ = gg if night else 1.0
            gb_ = gb if night else 1.0
            if filt == "monochrome":
                lum = 0.299 * gr_ + 0.587 * gg_ + 0.114 * gb_
                gr_ = gg_ = gb_ = lum
            elif filt == "invert":
                gr_, gg_, gb_ = 1.0 - gr_, 1.0 - gg_, 1.0 - gb_
            ramp[i * 3 + 0] = max(0, min(65535, int(round(r * gr_ * 65535))))
            ramp[i * 3 + 1] = max(0, min(65535, int(round(r * gg_ * 65535))))
            ramp[i * 3 + 2] = max(0, min(65535, int(round(r * gb_ * 65535))))
        return ramp

    def _apply_gamma(self, g: dict) -> tuple[bool, str]:
        if not self._probe_gamma():
            return False, "Windows не разрешает изменять гамму экрана на этом ПК (ночной режим недоступен)"
        ramp = self._gamma_ramp_for(g)
        gdi32 = ctypes.windll.gdi32
        ok_any = False
        for dev in self._device_names:
            try:
                hdc = gdi32.CreateDCW("DISPLAY", dev, None, None)
                if hdc:
                    if gdi32.SetDeviceGammaRamp(hdc, ctypes.byref(ramp)):
                        ok_any = True
                    gdi32.DeleteDC(hdc)
            except Exception:
                continue
        return (True, "") if ok_any else (False, "Windows не разрешает изменять гамму экрана на этом ПК (ночной режим недоступен)")

    # ---------------------------------------------------------- commands
    def handle(self, msg: dict) -> tuple[bool, str]:
        cmd = msg.get("cmd")
        cfg = self._cfg()
        if cmd == "refresh":
            self.snapshot(force=True)
            return True, ""
        if cmd == "brightness":
            if not cfg.get("brightness", True):
                return False, "Яркость запрещена в настройках на ПК"
            monitor = msg.get("monitor", "all")
            value = float(msg.get("value", 0))
            lo = int(cfg.get("min_brightness", 10))
            value = max(lo, min(100, value))
            with self._lock:
                snap = self.snapshot(force=False)
                targets = [m for m in snap["monitors"] if monitor in ("all", m["id"])]
                sync = msg.get("sync", monitor == "all" or cfg.get("sync_all", True))
                if monitor != "all" and not sync:
                    targets = [m for m in snap["monitors"] if m["id"] == monitor]
                elif monitor != "all" and sync:
                    targets = [m for m in snap["monitors"] if m["id"] == monitor]
                errors = []
                for m in targets:
                    if not m["supports_brightness"]:
                        errors.append(f"{m['name']}: яркость не поддерживается")
                        continue
                    try:
                        sbc = _sbc_mod()
                        sbc.set_brightness(int(round(value)), display=m["index"])
                        self._brightness_override[m["index"]] = int(round(value))
                    except Exception as exc:
                        errors.append(f"{m['name']}: {exc}")
                self._cache["ts"] = 0.0
                if errors and len(errors) == len(targets):
                    return False, f"Монитор не отвечает на команды DDC/CI ({errors[0]})"
                return True, ""
        if cmd in ("hdr", "auto_hdr", "sdr_brightness"):
            return False, "Управление HDR недоступно на этом ПК"
        if cmd == "night_light":
            g = self._gamma[0]
            g["night"] = bool(msg.get("value"))
            ok, err = self._apply_gamma(g)
            self._cache["ts"] = 0.0
            return ok, err
        if cmd == "night_warmth":
            g = self._gamma[0]
            g["warmth"] = max(2700, min(6500, int(msg.get("value", 4500))))
            ok, err = self._apply_gamma(g)
            self._cache["ts"] = 0.0
            return ok, err
        if cmd == "night_schedule":
            g = self._gamma[0]
            g["schedule_mode"] = msg.get("mode", "off")
            if "start" in msg:
                g["schedule_start"] = msg["start"]
            if "end" in msg:
                g["schedule_end"] = msg["end"]
            self._cache["ts"] = 0.0
            return True, ""
        if cmd == "color_filter":
            val = msg.get("value", "none")
            if val not in {f["id"] for f in COLOR_FILTERS}:
                return False, "Неизвестный цветовой фильтр"
            g = self._gamma[0]
            g["filter"] = val
            ok, err = self._apply_gamma(g)
            self._cache["ts"] = 0.0
            return ok, err
        if cmd in ("color_profile", "color_mode"):
            return False, "Смена цветового профиля недоступна на этом ПК"
        return False, f"Неизвестная команда экрана: {cmd}"

    def apply_schedule_now(self):
        """Evaluate night-light schedule; called by the server loop every 30 s."""
        g = self._gamma[0]
        mode = g.get("schedule_mode", "off")
        if mode == "off":
            return
        try:
            now = time.localtime()
            cur = now.tm_hour * 60 + now.tm_min
            sh, sm = [int(x) for x in g.get("schedule_start", "22:00").split(":")]
            eh, em = [int(x) for x in g.get("schedule_end", "07:00").split(":")]
            start, end = sh * 60 + sm, eh * 60 + em
            if start <= end:
                active = start <= cur < end
            else:
                active = cur >= start or cur < end
            if mode == "custom" and active != bool(g.get("night")):
                g["night"] = active
                self._apply_gamma(g)
                self._cache["ts"] = 0.0
        except Exception:
            pass