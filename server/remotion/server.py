"""REMOTION server core: TLS WebSocket endpoint, discovery, state loops."""

from __future__ import annotations

import asyncio
import copy
import concurrent.futures
import json
import logging
import platform
import socket
import ssl
import sys
import time
import uuid
from pathlib import Path
from urllib.parse import urlencode

from . import PROTOCOL_VERSION, __version__
from .config import ConfigStore, deep_merge
from .security import PairingCode, ensure_cert, local_ipv4_addresses, new_token, primary_ip
from .features.input_ctrl import InputController
from .features.media_ctrl import MediaController, SMTC_AVAILABLE
from .features.screen_ctrl import ScreenController
from .features.monitoring import MonitoringCollector
from .features.power_ctrl import PowerController, ACTION_NAMES
from .features.gamepad_ctrl import GamepadController

try:
    import websockets
    from websockets.asyncio.server import serve as ws_serve
except Exception as exc:  # pragma: no cover
    websockets = None
    raise SystemExit(f"Не установлен пакет websockets: {exc}. Установите: pip install -r requirements.txt")

log = logging.getLogger("remotion")


class Client:
    def __init__(self, ws, ip: str):
        self.ws = ws
        self.ip = ip
        self.device_id: str | None = None
        self.device_name = ""
        self.authenticated = False
        self.subscribed: set[str] = set()
        self.send_lock = asyncio.Lock()
        self.connected_at = time.time()
        self.last_seen = time.time()
        self.pending_confirm = False

    async def send(self, payload: dict):
        try:
            data = json.dumps(payload, ensure_ascii=False)
        except Exception:
            return
        async with self.send_lock:
            try:
                await self.ws.send(data)
            except Exception:
                pass


class RemotionServer:
    def __init__(self, data_dir: str | None = None, log_callback=None):
        self.cfg = ConfigStore(data_dir)
        self.log_callback = log_callback
        self.logs: list[dict] = []
        self.clients: set[Client] = set()
        self.loop: asyncio.AbstractEventLoop | None = None
        self._stop = asyncio.Event()
        self._tasks: list[asyncio.Task] = []
        self.ip = primary_ip()
        self.started_at = time.time()
        self.monitoring_lock = asyncio.Lock()
        self._monitor_ready = asyncio.Event()
        self.last_monitoring: dict = {"flat": {}}
        self._monitoring_clients: set[str] = set()
        self.threshold_last: dict[str, float] = {}
        self._uws = None
        # screen-brightness-control uses WMI (COM); COM must stay off the asyncio
        # thread, otherwise WinRT album-art reads hang. All screen calls run here.
        self._screen_pool = concurrent.futures.ThreadPoolExecutor(max_workers=1, thread_name_prefix="remotion-screen")

        prof = self.profile()
        self.pairing = PairingCode(
            prof["security"]["code_length"], prof["security"]["code_ttl"],
            prof["security"]["max_attempts"], prof["security"]["lockout_sec"],
        )
        self.input = InputController()
        self.media = MediaController(self.profile)
        self.screen = ScreenController(self.profile)
        self.monitoring = MonitoringCollector(self.profile)
        self.power = PowerController(self.profile, self._broadcast_threadsafe)
        self.gamepad = GamepadController(self.profile)
        if self.cfg.recovered and self.cfg.last_error:
            self.log_line("warn", self.cfg.last_error)
        self.log_line("info", f"Сервер REMOTION {__version__} запускается; данные: {self.cfg.data_dir}")

    # ------------------------------------------------------------ helpers
    def profile(self) -> dict:
        return self.cfg.profile()

    def profile_id(self) -> str:
        return self.cfg.profile_id()

    def log_line(self, level: str, msg: str):
        entry = {"ts": int(time.time() * 1000), "level": level, "msg": msg}
        self.logs.append(entry)
        del self.logs[:-500]
        getattr(log, {"warn": "warning", "error": "error"}.get(level, level), log.info)(msg)
        if self.log_callback:
            try:
                self.log_callback(entry)
            except Exception:
                pass

    @property
    def port(self) -> int:
        return int(self.profile()["network"]["port"])

    @property
    def discovery_port(self) -> int:
        return int(self.profile()["network"]["discovery_port"])

    def pc_name(self) -> str:
        return self.profile()["network"].get("pc_name") or socket.gethostname()

    def qr_payload(self) -> str:
        params = {
            "host": self.ip,
            "port": self.port,
            "code": self.pairing.code,
            "name": self.pc_name(),
            "protocol": PROTOCOL_VERSION,
        }
        return "remotion://pair?" + urlencode(params)

    # --------------------------------------------------------- permissions
    def resolve_permissions(self, device_id: str | None) -> tuple[dict, bool]:
        prof = self.profile()
        perms = copy.deepcopy(prof["permissions"])
        readonly = bool(prof["security"].get("readonly", False))
        dev = self.cfg.find_device(device_id) if device_id else None
        if dev is None:
            readonly = readonly or bool(prof["security"].get("guest_readonly", True))
        if readonly:
            perms["touchpad"] = False
            perms["gamepad"] = False
            perms["power"]["enabled"] = False
            for k in ("playback", "seek", "volume", "output_select", "app_volume"):
                perms["media"][k] = False
            for k in ("brightness", "hdr", "night_light", "color_filters", "color_profile"):
                perms["screen"][k] = False
        return perms, readonly

    def sync_settings(self, device_id: str | None) -> dict:
        prof = self.profile()
        gp = prof["gamepad"]
        mon = prof["monitoring"]
        return {
            "permissions": self.resolve_permissions(device_id)[0],
            "readonly": self.resolve_permissions(device_id)[1],
            "limits": {
                "media": {
                    "volume_min": prof["media"]["volume_min"], "volume_max": prof["media"]["volume_max"],
                    "can_output": bool(prof["media"]["output_select"] and prof["permissions"]["media"]["output_select"]),
                    "can_app_volume": bool(prof["media"]["app_volume"] and prof["permissions"]["media"]["app_volume"]),
                    "priority": prof["media"]["priority"],
                },
                "screen": {
                    "min_brightness": prof["screen"]["min_brightness"],
                    "sync_all": prof["screen"]["sync_all"],
                    "monitors": prof["screen"]["monitors"],
                    "display_names": prof["screen"]["display_names"],
                },
                "monitoring": {
                    "interval": mon["interval"], "history_minutes": mon["history_minutes"],
                    "thresholds_enabled": mon["thresholds_enabled"], "thresholds": mon["thresholds"],
                    "blocks": mon["blocks"], "ping_target": mon["ping_target"],
                },
                "power": {
                    "confirm_on_pc": prof["power"]["confirm_on_pc"], "warning": prof["power"]["warning"],
                    "warning_seconds": prof["power"]["warning_seconds"],
                    "min_delay_min": prof["power"]["min_delay_min"], "max_horizon_h": prof["power"]["max_horizon_h"],
                    "actions": prof["power"]["actions"], "schedule": prof["power"]["schedule"],
                    "allow_cancel": prof["power"]["allow_cancel"], "wol": prof["power"]["wol"],
                },
                "gamepad": {
                    "slots": gp["slots"], "rate_hz": gp["rate_hz"], "types": {"xbox": gp["xbox"], "ps": gp["ps"]},
                    "driver_installed": self.gamepad.driver_installed,
                },
                "touchpad": {"max_tap_ms": 175},
            },
            "server": {
                "name": self.pc_name(), "version": __version__, "protocol": PROTOCOL_VERSION,
                "min_app_version": prof["general"].get("min_app_version", "1.0.0"),
                "os": f"{platform.system()} {platform.release()}", "port": self.port,
            },
            "profile": {
                "id": self.profile_id(), "name": prof.get("name", self.profile_id()),
                "all": [{"id": pid, "name": p.get("name", pid)} for pid, p in self.cfg.data["profiles"].items()],
            },
            "server_settings": self.server_settings_view(),
        }

    def server_settings_view(self) -> dict:
        """Read-only snapshot of server settings shown on the phone."""
        prof = self.profile()
        return {
            "network": {k: prof["network"].get(k) for k in ("pc_name", "port", "bind", "allow_external", "discovery", "max_devices", "keepalive", "timeout")},
            "security": {k: prof["security"].get(k) for k in ("code_length", "code_ttl", "confirm_new_device", "max_attempts", "lockout_sec", "readonly", "block_input_when_locked")},
            "permissions": copy.deepcopy(prof["permissions"]),
            "gamepad": copy.deepcopy(prof["gamepad"]),
            "media": copy.deepcopy(prof["media"]),
            "screen": {k: prof["screen"].get(k) for k in ("brightness_method", "hdr", "night_light", "color_filters", "color_profile", "min_brightness", "sync_all")},
            "monitoring": copy.deepcopy(prof["monitoring"]),
            "power": copy.deepcopy(prof["power"]),
            "general": {k: prof["general"].get(k) for k in ("protocol", "min_app_version", "language")},
        }

    # ------------------------------------------------------------ broadcast
    def _broadcast_threadsafe(self, payload: dict):
        if self.loop and self.loop.is_running():
            asyncio.run_coroutine_threadsafe(self.broadcast(payload, authenticated_only=True), self.loop)

    async def broadcast(self, payload: dict, channel: str | None = None, authenticated_only: bool = True):
        targets = []
        for c in list(self.clients):
            if authenticated_only and not c.authenticated:
                continue
            if channel and channel not in c.subscribed and "all" not in c.subscribed:
                continue
            targets.append(c.send(payload))
        if targets:
            await asyncio.gather(*targets, return_exceptions=True)

    async def send_states(self, client: Client):
        subs = client.subscribed
        if "monitoring" in subs:
            if not self.last_monitoring.get("flat"):
                try:
                    await asyncio.wait_for(self._monitor_ready.wait(), timeout=4.0)
                except asyncio.TimeoutError:
                    pass
            await client.send({"type": "state.monitoring", "data": self.filtered_monitoring(client)})
        if "media" in subs:
            await client.send({"type": "state.media", "data": await self.media.snapshot()})
        if "screen" in subs:
            await client.send({"type": "state.screen", "data": await self._screen_call(self.screen.snapshot)})
        if "power" in subs:
            await client.send({"type": "state.power", "data": self.power.state()})

    def filtered_monitoring(self, client: Client | None = None) -> dict:
        data = dict(self.last_monitoring)
        prof = self.profile()
        blocks = prof["monitoring"]["blocks"]
        if client is not None:
            perms, _ = self.resolve_permissions(client.device_id)
            if not perms.get("monitoring", True):
                return {"ts": data.get("ts"), "disabled": True}
        filtered = {k: v for k, v in data.items() if k not in ("cpu", "ram", "gpu", "disks", "net", "temps", "fans")}
        if blocks.get("cpu", True):
            filtered["cpu"] = data.get("cpu")
        if blocks.get("ram", True):
            filtered["ram"] = data.get("ram")
        if blocks.get("gpu", True):
            filtered["gpu"] = data.get("gpu")
        if blocks.get("disks", True):
            filtered["disks"] = data.get("disks")
            filtered["disk_io"] = data.get("disk_io")
        if blocks.get("network", True):
            filtered["net"] = data.get("net")
        filtered["temps"] = data.get("temps") if blocks.get("temps", True) else []
        filtered["fans"] = data.get("fans") if blocks.get("fans", True) else []
        return filtered

    async def _screen_call(self, fn, *args):
        loop = asyncio.get_running_loop()
        return await loop.run_in_executor(self._screen_pool, lambda: fn(*args))

    # --------------------------------------------------------- auth flow
    async def handle_hello(self, client: Client, msg: dict) -> bool:
        if msg.get("protocol", PROTOCOL_VERSION) != PROTOCOL_VERSION:
            await client.send({"type": "auth_error", "reason": "Версия протокола не поддерживается. Обновите приложение и сервер."})
            return False
        device = msg.get("device") or {}
        device_id = str(device.get("id") or "")
        name = str(device.get("name") or "Телефон")[:64]
        model = str(device.get("model") or "")[:64]
        plat = str(device.get("platform") or "")[:16]
        if not device_id:
            await client.send({"type": "auth_error", "reason": "Некорректные данные устройства"})
            return False
        prof = self.profile()
        max_devices = int(prof["network"].get("max_devices", 4))
        existing = self.cfg.find_device(device_id)
        token = str(msg.get("token") or "")
        authed = False
        if existing is not None and token and token == existing.get("token"):
            authed = True
            self.cfg.add_device(device_id, name, model, plat, client.ip, token)
        else:
            if existing is None and len(self.cfg.trusted()) >= max_devices:
                await client.send({"type": "auth_error", "reason": f"Достигнут лимит подключённых устройств ({max_devices}). Отзовите доступ устройства на ПК."})
                return False
            ok, reason = self.pairing.verify(str(msg.get("code") or ""), client.ip)
            if not ok:
                self.log_line("warn", f"Неудачная попытка подключения с {client.ip}: {reason}")
                await client.send({"type": "auth_error", "reason": reason})
                return False
            if prof["security"].get("confirm_new_device", False) and existing is None:
                ok_confirm = await self._confirm_on_pc(client, name, model)
                if not ok_confirm:
                    await client.send({"type": "auth_error", "reason": "Подключение отклонено на ПК"})
                    return False
            token = new_token()
            self.cfg.add_device(device_id, name, model, plat, client.ip, token)
            authed = True
            self.log_line("info", f"Новое устройство сопряжено: {name} ({client.ip})")
            await self.broadcast({"type": "event", "name": "devices_changed"})
        if not authed:
            return False
        client.device_id = device_id
        client.device_name = name
        client.authenticated = True
        client.subscribed = set()
        self.log_line("info", f"Устройство подключено: {name} ({client.ip})")
        welcome = {
            "type": "welcome", "protocol": PROTOCOL_VERSION, "token": token,
            "device": {"id": device_id, "name": name, "ip": client.ip},
            **self.sync_settings(device_id),
            "synced": copy.deepcopy(self.cfg.device_sync(device_id)),
            "qr": None,
        }
        await client.send(welcome)
        await self.broadcast({"type": "event", "name": "devices_changed"}, channel=None)
        return True

    async def _confirm_on_pc(self, client: Client, name: str, model: str) -> bool:
        """Ask the PC user to allow a new device (blocking MessageBox in a thread)."""
        import ctypes
        text = f"Разрешить подключение устройства «{name}» ({model}) с адресом {client.ip}?"
        loop = asyncio.get_running_loop()
        res = await loop.run_in_executor(None, lambda: ctypes.windll.user32.MessageBoxTimeoutW(
            0, text, "REMOTION — подтверждение подключения", 0x04 | 0x20 | 0x40000 | 0x1000, 0, 30000))
        return res == 6

    # ------------------------------------------------------------ dispatch
    async def handle_message(self, client: Client, msg: dict):
        try:
            mtype = str(msg.get("type") or "")
        except Exception:
            return
        if mtype == "hello":
            await self.handle_hello(client, msg)
            return
        if mtype == "ping":
            await client.send({"type": "pong", "ts": int(time.time() * 1000)})
            return
        if not client.authenticated:
            await client.send({"type": "auth_error", "reason": "Требуется подключение"})
            return
        client.last_seen = time.time()
        perms, readonly = self.resolve_permissions(client.device_id)
        prof = self.profile()
        req_id = msg.get("id")

        async def ack(ok: bool, error: str = "", extra: dict | None = None):
            payload = {"type": "ack", "id": req_id, "ok": ok}
            if error:
                payload["error"] = error
            if extra:
                payload.update(extra)
            if req_id is not None:
                await client.send(payload)
            elif not ok and error:
                await client.send({"type": "notify", "category": "error", "title": "Ошибка", "body": error})

        if mtype == "subscribe":
            channels = msg.get("channels") or []
            client.subscribed = set(str(c) for c in channels) | {"power"}
            await self.send_states(client)
            return
        if mtype == "sync.get":
            await client.send({"type": "settings", **self.sync_settings(client.device_id),
                               "synced": copy.deepcopy(self.cfg.device_sync(client.device_id))})
            return
        if mtype == "sync.set":
            patch = msg.get("data") or {}
            if isinstance(patch, dict):
                synced = self.cfg.update_device_sync(client.device_id, patch)
                await client.send({"type": "synced", "synced": synced})
            return
        if mtype == "monitoring.history":
            data = self.monitoring.history(msg.get("metrics"), int(msg.get("seconds", 3600)))
            await client.send({"type": "monitoring.history", "id": req_id, **data})
            return
        if mtype in ("input.mouse", "input.key"):
            if not perms.get("touchpad"):
                await ack(False, "Управление тачпадом запрещено на ПК")
                return
            if prof["security"].get("block_input_when_locked", True) and self.input.session_locked():
                await ack(False, "Сеанс Windows заблокирован — ввод с телефона запрещён")
                return
            await asyncio.get_running_loop().run_in_executor(None, self.input.handle, msg)
            await ack(True)
            return
        if mtype.startswith("gamepad"):
            if not perms.get("gamepad"):
                await ack(False, "Геймпад запрещён на ПК")
                return
            ok, note = await asyncio.get_running_loop().run_in_executor(
                None, lambda: self.gamepad.handle(msg, client.device_name))
            if ok and note == "driver_missing":
                await client.send({"type": "notify", "category": "gamepad", "title": "Геймпад",
                                   "body": "Драйвер ViGEmBus не установлен на ПК: состояния принимаются, но виртуальный контроллер не создан."})
                await ack(True)
                return
            await ack(ok, note)
            return
        if mtype == "media.cmd":
            cmd = msg.get("cmd", "")
            need = {"play_pause": "playback", "play": "playback", "pause": "playback", "next": "playback",
                    "prev": "playback", "repeat": "playback", "repeat_next": "playback", "shuffle": "playback",
                    "seek": "seek", "seek_by": "seek", "volume": "volume", "mute": "volume",
                    "output": "output_select", "app_volume": "app_volume"}.get(cmd)
            if not perms["media"].get("enabled", False) or (need and not perms["media"].get(need, False)):
                await ack(False, "Действие запрещено в настройках на ПК")
                return
            ok, err = await self.media.handle(msg)
            await ack(ok, err)
            await self.broadcast({"type": "state.media", "data": await self.media.snapshot()}, channel="media")
            return
        if mtype == "screen.cmd":
            cmd = msg.get("cmd", "")
            need = {"brightness": "brightness", "hdr": "hdr", "auto_hdr": "hdr", "sdr_brightness": "hdr",
                    "night_light": "night_light", "night_warmth": "night_light", "night_schedule": "night_light",
                    "color_filter": "color_filters", "color_profile": "color_profile", "color_mode": "color_profile"}.get(cmd)
            if cmd != "refresh" and (not perms["screen"].get("enabled", False) or (need and not perms["screen"].get(need, False))):
                await ack(False, "Действие запрещено в настройках на ПК")
                return
            ok, err = await self._screen_call(self.screen.handle, msg)
            await ack(ok, err)
            if ok:
                await self.broadcast({"type": "state.screen", "data": await self._screen_call(self.screen.snapshot, True)}, channel="screen")
            return
        if mtype == "power.cmd":
            cmd = msg.get("cmd", "")
            pp = perms["power"]
            if not pp.get("enabled", False):
                await ack(False, "Управление питанием запрещено на ПК")
                return
            if cmd in ("sleep", "hibernate", "restart", "shutdown", "lock") and not pp.get(cmd, False):
                await ack(False, "Действие запрещено в настройках на ПК")
                return
            if cmd == "schedule":
                action = msg.get("action", "")
                if not pp.get("schedule", False) or not prof["power"]["schedule"].get(action, False):
                    await ack(False, "Планирование запрещено в настройках на ПК")
                    return
            if cmd == "cancel" and not pp.get("cancel", False):
                await ack(False, "Отмена запрещена в настройках на ПК")
                return
            if cmd == "wol" and not pp.get("wol", False):
                await ack(False, "Пробуждение по сети запрещено на ПК")
                return
            if cmd in ("sleep", "hibernate", "restart", "shutdown") and self.power.schedule:
                self.power.schedule = None
            loop = asyncio.get_running_loop()
            if cmd in ("restart", "shutdown", "sleep", "hibernate"):
                # execute in background: the PC may go offline immediately
                async def run_power():
                    ok, err = await loop.run_in_executor(None, lambda: self.power.handle(msg, client.device_name))
                    await ack(ok, err if not ok else ("ПК завершает работу" if cmd in ("shutdown", "restart") else ""))
                    if ok:
                        self.log_line("info", f"{ACTION_NAMES.get(cmd, cmd)}: команда от {client.device_name}")
                    await self.broadcast({"type": "state.power", "data": self.power.state()}, channel="power")
                asyncio.create_task(run_power())
                return
            ok, err = await loop.run_in_executor(None, lambda: self.power.handle(msg, client.device_name))
            await ack(ok, "" if ok else err)
            state = self.power.state()
            await self.broadcast({"type": "state.power", "data": state}, channel="power")
            return
        await ack(False, f"Неизвестный тип сообщения: {mtype}")

    # ------------------------------------------------------------ ws handler
    async def ws_handler(self, ws):
        try:
            addr = ws.remote_address
            ip = addr[0] if addr else "?"
        except Exception:
            ip = "?"
        client = Client(ws, ip)
        self.clients.add(client)
        try:
            async for raw in ws:
                client.last_seen = time.time()
                if isinstance(raw, bytes):
                    try:
                        raw = raw.decode("utf-8")
                    except Exception:
                        continue
                try:
                    msg = json.loads(raw)
                except Exception:
                    continue
                if not isinstance(msg, dict):
                    continue
                try:
                    await self.handle_message(client, msg)
                except Exception as exc:  # keep connection alive on handler errors
                    self.log_line("error", f"Ошибка обработки {msg.get('type')}: {exc}")
                    req_id = msg.get("id")
                    if req_id is not None:
                        await client.send({"type": "ack", "id": req_id, "ok": False, "error": str(exc)})
        except Exception:
            pass
        finally:
            self.clients.discard(client)
            if client.authenticated:
                self.log_line("info", f"Устройство отключено: {client.device_name} ({client.ip})")
                self.input.release_all()
                self.gamepad.release_all()
                await self.broadcast({"type": "event", "name": "devices_changed"}, channel=None)

    # ------------------------------------------------------------ discovery
    async def start_discovery(self):
        server = self

        class Proto(asyncio.DatagramProtocol):
            def connection_made(self, transport):
                self.transport = transport
                sock = transport.get_extra_info("socket")
                try:
                    sock.setsockopt(socket.SOL_SOCKET, socket.SO_BROADCAST, 1)
                    sock.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
                except OSError:
                    pass

            def datagram_received(self, data, addr):
                if not server.profile()["network"].get("discovery", True):
                    return
                try:
                    text = data.decode("utf-8", errors="ignore").strip()
                    is_probe = "REMOTION_DISCOVER" in text
                    if not is_probe:
                        obj = json.loads(text)
                        is_probe = obj.get("remotion") == "discover"
                except Exception:
                    return
                if not is_probe:
                    return
                reply = {
                    "remotion": "server", "name": server.pc_name(), "host": server.ip,
                    "port": server.port, "protocol": PROTOCOL_VERSION, "version": __version__,
                    "tls": True, "platform": "windows",
                }
                try:
                    self.transport.sendto(json.dumps(reply, ensure_ascii=False).encode("utf-8"), addr)
                except Exception:
                    pass

        loop = asyncio.get_running_loop()
        try:
            self._udp_transport, _ = await loop.create_datagram_endpoint(
                Proto, local_addr=("0.0.0.0", self.discovery_port), allow_broadcast=True)
            self.log_line("info", f"Автопоиск в локальной сети включён (UDP {self.discovery_port})")
        except Exception as exc:
            self.log_line("warn", f"Не удалось запустить автопоиск: {exc}")

    # -------------------------------------------------------------- loops
    async def monitor_loop(self):
        loop = asyncio.get_running_loop()
        while not self._stop.is_set():
            t0 = time.time()
            try:
                data = await loop.run_in_executor(None, self.monitoring.collect)
                self.last_monitoring = data
                self._monitor_ready.set()
                payload = {"type": "state.monitoring", "data": None}
                for c in list(self.clients):
                    if c.authenticated and "monitoring" in c.subscribed:
                        payload["data"] = self.filtered_monitoring(c)
                        await c.send(payload)
                self._check_thresholds(data)
            except Exception as exc:
                self.log_line("error", f"Мониторинг: {exc}")
            interval = float(self.profile()["monitoring"].get("interval", 1.0) or 1.0)
            await asyncio.sleep(max(0.2, interval - (time.time() - t0)))

    def _check_thresholds(self, data: dict):
        if not self.profile()["monitoring"].get("thresholds_enabled", True):
            return
        flat = data.get("flat", {})
        thresholds = self.profile()["monitoring"].get("thresholds", {})
        checks = [
            ("cpu_temp", flat.get("cpu_temp"), thresholds.get("cpu_temp"), "Температура процессора", "°C", "high"),
            ("gpu_temp", flat.get("gpu_temp"), thresholds.get("gpu_temp"), "Температура видеокарты", "°C", "high"),
            ("cpu_load", flat.get("cpu_load"), thresholds.get("cpu_load"), "Загрузка процессора", "%", "high"),
            ("disk_free", flat.get("disk_free_min"), thresholds.get("disk_free"), "Свободное место на диске", "%", "low"),
            ("disk_temp", None, thresholds.get("disk_temp"), "Температура накопителя", "°C", "high"),
        ]
        now = time.time()
        for key, value, limit, title, unit, direction in checks:
            if value is None or limit is None:
                continue
            exceeded = value >= limit if direction == "high" else value <= limit
            if not exceeded:
                continue
            if now - self.threshold_last.get(key, 0) < 300:
                continue
            self.threshold_last[key] = now
            text = (f"{title}: {value}{unit} (порог {limit}{unit})")
            self.log_line("warn", f"Порог превышен — {text}")
            for c in list(self.clients):
                if c.authenticated and "monitoring" in c.subscribed:
                    # per-device threshold override
                    synced = self.cfg.device_sync(c.device_id).get("monitoring", {})
                    th = synced.get("thresholds", {})
                    if synced.get("notifications_enabled") is False:
                        continue
                    if key in th and th[key] is not None:
                        lim = th[key]
                        if not (value >= lim if direction == "high" else value <= lim):
                            continue
                    asyncio.create_task(c.send({"type": "notify", "category": "monitoring",
                                                "title": "Порог мониторинга", "body": text}))

    async def state_loop(self):
        last_media_hash = None
        last_media_revision = None
        last_screen = 0.0
        while not self._stop.is_set():
            try:
                authed = [c for c in self.clients if c.authenticated]
                if authed:
                    media_state = await self.media.snapshot()
                    h = hash(json.dumps({k: v for k, v in media_state.items() if k not in ("updated", "artwork", "position", "revision")}, sort_keys=True, default=str))
                    rev = media_state.get("revision")
                    # Push on actual media changes (track/status/volume and real
                    # timeline updates), not on a blind fixed-rate tick. The app
                    # advances position locally from the last anchor.
                    push_media = h != last_media_hash or rev != last_media_revision
                    for c in authed:
                        if "media" in c.subscribed and push_media:
                            await c.send({"type": "state.media", "data": media_state})
                    last_media_hash = h
                    last_media_revision = rev
                    now = time.time()
                    if now - last_screen >= 1.5:
                        screen_state = await self._screen_call(self.screen.snapshot)
                        last_screen = now
                        await self.broadcast({"type": "state.screen", "data": screen_state}, channel="screen")
                changed = self.power.tick()
                if changed or int(time.time()) % 1 == 0:
                    await self.broadcast({"type": "state.power", "data": self.power.state()}, channel="power")
                self.screen.apply_schedule_now()
            except Exception as exc:
                self.log_line("error", f"state_loop: {exc}")
            await asyncio.sleep(1.0)

    async def code_loop(self):
        last = None
        while not self._stop.is_set():
            code = self.pairing.code
            if code != last:
                last = code
                self.log_line("info", f"Новый одноразовый код подключения: {code}")
            await asyncio.sleep(1.0)

    # -------------------------------------------------- profile/conf hooks
    async def on_profile_changed(self, pid: str | None = None):
        if pid and not self.cfg.set_active_profile(pid):
            return
        prof = self.profile()
        sec = prof["security"]
        self.pairing.configure(sec["code_length"], sec["code_ttl"], sec["max_attempts"], sec["lockout_sec"])
        self.log_line("info", f"Активен профиль настроек: {prof.get('name', self.profile_id())}")
        for c in list(self.clients):
            if c.authenticated:
                await c.send({"type": "settings", **self.sync_settings(c.device_id),
                              "synced": copy.deepcopy(self.cfg.device_sync(c.device_id))})

    async def kick_device(self, device_id: str):
        self.cfg.revoke_device(device_id)
        for c in list(self.clients):
            if c.device_id == device_id:
                await c.send({"type": "auth_error", "reason": "Доступ устройства отозван на ПК"})
                try:
                    await c.ws.close()
                except Exception:
                    pass
        await self.broadcast({"type": "event", "name": "devices_changed"})

    # --------------------------------------------------------------- start
    async def start(self):
        self.loop = asyncio.get_running_loop()
        data_dir = self.cfg.data_dir
        cert, key = ensure_cert(data_dir)
        ctx = ssl.SSLContext(ssl.PROTOCOL_TLS_SERVER)
        ctx.load_cert_chain(str(cert), str(key))
        prof = self.profile()
        bind = prof["network"].get("bind", "all")
        host = "0.0.0.0"
        if bind == "local":
            host = self.ip
        self._uws = await ws_serve(
            self.ws_handler, host, self.port, ssl=ctx,
            ping_interval=int(prof["network"].get("keepalive", 15)),
            ping_timeout=int(prof["network"].get("timeout", 120)),
            max_size=4 * 1024 * 1024,
        )
        self.log_line("info", f"Сервер слушает wss://{self.ip}:{self.port} (TLS)")
        if self.ip == "127.0.0.1":
            self.log_line("warn", "Не найден сетевой интерфейс локальной сети — телефон сможет подключиться только через USB/проброс")
        try:
            from . import firewall
            if not firewall.rules_present(self.port, self.discovery_port):
                self.log_line(
                    "warn",
                    f"В брандмауэре Windows нет разрешающих правил для TCP {self.port} и UDP {self.discovery_port}. "
                    "Откройте окно сервера и нажмите «Открыть порт в брандмауэре» или разрешите доступ при запросе Windows.",
                )
        except Exception:
            pass
        await self.start_discovery()
        self._tasks = [asyncio.create_task(self.monitor_loop()), asyncio.create_task(self.state_loop()),
                       asyncio.create_task(self.code_loop())]
        self.log_line("info", f"Код подключения: {self.pairing.code} (действует {self.pairing.ttl} с, обновляется автоматически)")

    async def stop(self):
        self._stop.set()
        for t in self._tasks:
            t.cancel()
        if self._uws is not None:
            self._uws.close()
            try:
                await self._uws.wait_closed()
            except Exception:
                pass
        try:
            if hasattr(self, "_udp_transport"):
                self._udp_transport.close()
        except Exception:
            pass
        self.input.release_all()
        self.gamepad.release_all()
        try:
            self.monitoring.close()
        except Exception:
            pass

    async def run_forever(self):
        await self.start()
        try:
            await self._stop.wait()
        finally:
            await self.stop()