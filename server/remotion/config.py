"""Configuration storage for REMOTION server.

Settings live in ``settings.json`` inside the program data directory
(``C:\\ProgramData\\REMOTION`` by default).  The file contains named profiles
(each a complete set of server settings), the active profile, auto-switch
rules, trusted devices and per-device synchronized settings.
"""

from __future__ import annotations

import copy
import json
import os
import sys
import threading
import time
from pathlib import Path

DEFAULT_DATA_DIR = Path(os.environ.get("PROGRAMDATA", r"C:\ProgramData")) / "REMOTION"


def default_profile(name: str = "Дом") -> dict:
    return {
        "name": name,
        "network": {
            "pc_name": os.environ.get("COMPUTERNAME", "PC"),
            "port": 47801,
            "discovery_port": 47800,
            "bind": "all",              # all | local | adapter
            "adapter": "",
            "allow_external": False,
            "external_address": "",
            "external_mode": "port",    # port | relay
            "discovery": True,
            "max_devices": 4,
            "keepalive": 15,
            "timeout": 120,
            "tls": "auto",
        },
        "security": {
            "code_length": 6,
            "code_ttl": 60,
            "confirm_new_device": False,
            "max_attempts": 5,
            "lockout_sec": 300,
            "readonly": False,
            "block_input_when_locked": True,
            "guest_readonly": True,
        },
        "permissions": {
            "touchpad": True,
            "gamepad": True,
            "monitoring": True,
            "media": {
                "enabled": True,
                "playback": True,
                "seek": True,
                "volume": True,
                "output_select": True,
                "app_volume": True,
            },
            "screen": {
                "enabled": True,
                "brightness": True,
                "hdr": True,
                "night_light": True,
                "color_filters": True,
                "color_profile": True,
            },
            "power": {
                "enabled": True,
                "sleep": True,
                "hibernate": True,
                "restart": True,
                "shutdown": True,
                "lock": True,
                "schedule": True,
                "cancel": True,
                "wol": False,
            },
        },
        "gamepad": {
            "driver": "vigem",
            "xbox": True,
            "ps": True,
            "slots": 2,
            "rate_hz": 125,
            "hide_physical": False,
            "allow_admin": False,
        },
        "media": {
            "sources": "all",           # all | whitelist
            "whitelist": [],
            "priority": "playing",      # playing | last | order
            "volume": True,
            "volume_min": 0,
            "volume_max": 100,
            "output_select": True,
            "app_volume": True,
            "media_keys": True,
            "send_cover": True,
            "cover_max_size": 512,
        },
        "screen": {
            "monitors": [],             # list of visible monitor ids ([] = all)
            "display_names": {},
            "order": [],
            "brightness_method": "auto",  # auto | ddc | software
            "hdr": True,
            "night_light": True,
            "color_filters": True,
            "color_profile": True,
            "min_brightness": 10,
            "sync_all": True,
        },
        "monitoring": {
            "blocks": {
                "cpu": True, "ram": True, "gpu": True, "disks": True,
                "network": True, "temps": True, "fans": True,
            },
            "interval": 1.0,
            "history_minutes": 60,
            "ping_target": "gateway",   # gateway | 8.8.8.8 | custom
            "ping_custom": "",
            "thresholds_enabled": True,
            "thresholds": {
                "cpu_temp": 90,
                "gpu_temp": 85,
                "cpu_load": 95,
                "disk_free": 10,
                "disk_temp": 60,
            },
            "allow_multi": True,
        },
        "power": {
            "actions": {
                "sleep": True, "hibernate": True, "restart": True,
                "shutdown": True, "lock": True,
            },
            "confirm_on_pc": "restart_shutdown",  # never | restart_shutdown | all
            "warning": True,
            "warning_text": "REMOTION: ПК будет выключен через {seconds} с",
            "warning_seconds": 60,
            "force_close": False,
            "schedule": {
                "enabled": True, "sleep": True, "hibernate": True,
                "restart": True, "shutdown": True,
            },
            "min_delay_min": 1,
            "max_horizon_h": 24,
            "allow_cancel": True,
            "wol": {"enabled": False, "mac": ""},
        },
        "general": {
            "autostart": False,
            "tray": True,
            "show_code_in_tray": True,
            "language": "ru",
            "log_level": "info",
            "log_days": 7,
            "auto_update": True,
            "protocol": 1,
            "min_app_version": "1.0.0",
        },
    }


def default_settings() -> dict:
    home = default_profile("Дом")
    work = default_profile("Работа")
    work["permissions"]["power"]["enabled"] = False
    work["permissions"]["gamepad"] = False
    work["permissions"]["media"]["output_select"] = False
    game = default_profile("Игровой")
    game["permissions"]["gamepad"] = True
    game["gamepad"]["slots"] = 4
    return {
        "version": 1,
        "active_profile": "home",
        "profiles": {"home": home, "work": work, "game": game},
        "auto_switch": [],
        "trusted_devices": [],
        "device_sync": {},
    }


def deep_merge(base: dict, incoming: dict) -> dict:
    """Recursively merge ``incoming`` into ``base`` (in place) and return base."""
    for k, v in incoming.items():
        if isinstance(v, dict) and isinstance(base.get(k), dict):
            deep_merge(base[k], v)
        else:
            base[k] = v
    return base


class ConfigStore:
    def __init__(self, data_dir: Path | str | None = None):
        self.data_dir = Path(data_dir) if data_dir else DEFAULT_DATA_DIR
        self.path = self.data_dir / "settings.json"
        self._lock = threading.RLock()
        self.data: dict = default_settings()
        self.recovered = False
        self.last_error = None
        self._ensure_dir()
        self.load()

    # ------------------------------------------------------------------ io
    def _ensure_dir(self):
        try:
            self.data_dir.mkdir(parents=True, exist_ok=True)
        except OSError:
            self.data_dir = Path(os.environ.get("LOCALAPPDATA", str(Path.home()))) / "REMOTION"
            self.data_dir.mkdir(parents=True, exist_ok=True)
            self.path = self.data_dir / "settings.json"

    def load(self):
        with self._lock:
            if not self.path.exists():
                self.save()
                return
            try:
                raw = json.loads(self.path.read_text(encoding="utf-8"))
                if not isinstance(raw, dict) or "profiles" not in raw:
                    raise ValueError("bad structure")
                data = default_settings()
                deep_merge(data, raw)
                # fill any new default keys inside profiles
                for pid, prof in default_settings()["profiles"].items():
                    if pid not in data["profiles"]:
                        data["profiles"][pid] = prof
                    else:
                        deep_merge(prof, data["profiles"][pid])
                        data["profiles"][pid] = prof
                for pid, prof in data["profiles"].items():
                    prof.setdefault("name", pid)
                self.data = data
            except Exception as exc:  # corrupted config -> defaults
                backup = self.path.with_suffix(".corrupt.json")
                try:
                    self.path.replace(backup)
                except OSError:
                    pass
                self.data = default_settings()
                self.recovered = True
                self.last_error = f"settings.json повреждён ({exc}); восстановлены значения по умолчанию"
                self.save()

    def save(self):
        with self._lock:
            try:
                tmp = self.path.with_suffix(".tmp")
                tmp.write_text(json.dumps(self.data, ensure_ascii=False, indent=2), encoding="utf-8")
                os.replace(tmp, self.path)
            except OSError as exc:
                print(f"[config] cannot save settings: {exc}", file=sys.stderr)

    # ------------------------------------------------------------ profiles
    def profile_id(self) -> str:
        with self._lock:
            pid = self.data.get("active_profile", "home")
            if pid not in self.data["profiles"]:
                pid = next(iter(self.data["profiles"]))
                self.data["active_profile"] = pid
            return pid

    def profile(self) -> dict:
        with self._lock:
            return self.data["profiles"][self.profile_id()]

    def set_active_profile(self, pid: str) -> bool:
        with self._lock:
            if pid not in self.data["profiles"]:
                return False
            self.data["active_profile"] = pid
            self.save()
            return True

    def update_profile(self, incoming: dict):
        with self._lock:
            deep_merge(self.profile(), incoming)
            self.save()

    def reset_profile(self):
        with self._lock:
            pid = self.profile_id()
            self.data["profiles"][pid] = default_profile()
            self.save()

    # ------------------------------------------------------------ devices
    def trusted(self) -> list:
        return self.data.setdefault("trusted_devices", [])

    def find_device(self, device_id: str) -> dict | None:
        for d in self.trusted():
            if d.get("id") == device_id:
                return d
        return None

    def add_device(self, device_id: str, name: str, model: str, platform: str, ip: str, token: str):
        now = int(time.time() * 1000)
        with self._lock:
            dev = self.find_device(device_id)
            if dev is None:
                dev = {
                    "id": device_id, "name": name, "model": model, "platform": platform,
                    "ip": ip, "token": token, "first_seen": now, "last_seen": now,
                    "renamed": False,
                }
                self.trusted().append(dev)
            else:
                dev["token"] = token
                dev["ip"] = ip
                dev["last_seen"] = now
                if not dev.get("renamed"):
                    dev["name"] = name
                    dev["model"] = model
            self.data.setdefault("device_sync", {}).setdefault(device_id, {})
            self.save()
            return dev

    def revoke_device(self, device_id: str):
        with self._lock:
            self.data["trusted_devices"] = [d for d in self.trusted() if d.get("id") != device_id]
            self.data.get("device_sync", {}).pop(device_id, None)
            self.save()

    def device_sync(self, device_id: str) -> dict:
        with self._lock:
            return self.data.setdefault("device_sync", {}).setdefault(device_id, {})

    def update_device_sync(self, device_id: str, patch: dict) -> dict:
        with self._lock:
            store = self.device_sync(device_id)
            deep_merge(store, patch)
            self.save()
            return copy.deepcopy(store)

    def export_settings(self) -> str:
        with self._lock:
            return json.dumps(self.data, ensure_ascii=False, indent=2)

    def import_settings(self, text: str) -> bool:
        try:
            raw = json.loads(text)
            if not isinstance(raw, dict) or "profiles" not in raw:
                return False
            data = default_settings()
            deep_merge(data, raw)
            with self._lock:
                self.data = data
                self.save()
            return True
        except Exception:
            return False