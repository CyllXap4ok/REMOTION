"""Media control: Windows SMTC sessions (WinRT) + system volume (pycaw)."""

from __future__ import annotations

import asyncio
import base64
import concurrent.futures
import importlib.util
import time

try:
    from winrt.windows.media.control import (
        GlobalSystemMediaTransportControlsSessionManager as _SmtcManager,
    )
    SMTC_AVAILABLE = True
except Exception:  # pragma: no cover
    _SmtcManager = None
    SMTC_AVAILABLE = False

# pycaw uses comtypes (COM).  Touching COM on the asyncio thread makes WinRT
# async stream operations (album art) hang, so all audio calls are executed on
# a dedicated worker thread below.
AUDIO_AVAILABLE = importlib.util.find_spec("pycaw") is not None


def _audio_utilities():
    from pycaw.pycaw import AudioUtilities
    return AudioUtilities


STATUS_NAMES = {0: "closed", 1: "changing", 2: "stopped", 3: "pausing", 4: "playing", 5: "paused"}
REPEAT_MODES = ["none", "track", "list"]  # index == MediaPlaybackAutoRepeatMode value


def _secs(td) -> float:
    try:
        return max(0.0, float(td.total_seconds()))
    except Exception:
        try:
            return max(0.0, float(td) / 10_000_000)
        except Exception:
            return 0.0


class MediaController:
    def __init__(self, settings_provider):
        self._settings = settings_provider
        self._manager = None
        self._art_cache: dict[str, str] = {}
        self._art_key = None
        self._last_state: dict = self._empty_state()
        self._last_poll = 0.0
        self._pos_key = None
        self._pos_raw: float | None = None
        self._pos_base_wall = 0.0
        self._pos_base_media = 0.0
        self._pos_playing = False
        self._revision = 0
        self._error = None
        self._audio_pool = concurrent.futures.ThreadPoolExecutor(max_workers=1, thread_name_prefix="remotion-audio")

    async def _in_audio_thread(self, fn, *args):
        loop = asyncio.get_running_loop()
        return await loop.run_in_executor(self._audio_pool, lambda: fn(*args))

    # ------------------------------------------------------------ helpers
    @staticmethod
    def _empty_state() -> dict:
        return {
            "available": False, "playing": False, "status": "closed",
            "title": "", "artist": "", "album": "", "app": "", "app_id": "",
            "artwork": None, "position": 0.0, "duration": 0.0,
            "can_prev": False, "can_next": False, "can_play": False, "can_seek": False,
            "can_repeat": False, "can_shuffle": False,
            "repeat": "none", "shuffle": False,
            "volume": 0, "muted": False, "device": {"name": "", "id": ""},
            "devices": [], "app_volume": None, "sessions": [],
            "updated": 0.0, "supported": True,
        }

    async def _mgr(self):
        if not SMTC_AVAILABLE:
            return None
        if self._manager is None:
            self._manager = await _SmtcManager.request_async()
        return self._manager

    def _media_cfg(self) -> dict:
        return self._settings().get("media", {})

    def _allowed_apps(self, sessions) -> list:
        cfg = self._media_cfg()
        if cfg.get("sources") != "whitelist":
            return list(sessions)
        allowed = {a.lower() for a in cfg.get("whitelist", [])}
        return [s for s in sessions if (s.source_app_user_model_id or "").lower() in allowed]

    async def _pick_session(self, mgr):
        sessions = self._allowed_apps(mgr.get_sessions())
        if not sessions:
            return None, []
        cfg = self._media_cfg()
        priority = cfg.get("priority", "playing")
        if priority == "order":
            order = [a.lower() for a in cfg.get("whitelist", [])]
            sessions.sort(key=lambda s: order.index((s.source_app_user_model_id or "").lower())
                          if (s.source_app_user_model_id or "").lower() in order else 999)
            return sessions[0], sessions
        cur = mgr.get_current_session()
        if priority == "last" and cur is not None:
            for s in sessions:
                if s.source_app_user_model_id == cur.source_app_user_model_id:
                    return s, sessions
        for s in sessions:
            try:
                if s.get_playback_info().playback_status == 4:  # PLAYING
                    return s, sessions
            except Exception:
                continue
        if cur is not None:
            for s in sessions:
                if s.source_app_user_model_id == cur.source_app_user_model_id:
                    return s, sessions
        return sessions[0], sessions

    @staticmethod
    def _find_session(mgr, app_id: str | None = None):
        sessions = mgr.get_sessions()
        if not sessions:
            return None
        if app_id:
            for s in sessions:
                if s.source_app_user_model_id == app_id:
                    return s
        return mgr.get_current_session() or sessions[0]

    # ------------------------------------------------------------ volume
    def _volume_state(self) -> dict:
        out = {"volume": 0, "muted": False, "device": {"name": "", "id": ""}, "devices": []}
        if not AUDIO_AVAILABLE:
            return out
        try:
            AudioUtilities = _audio_utilities()
            dev = AudioUtilities.GetSpeakers()
            out["volume"] = int(round(dev.EndpointVolume.GetMasterVolumeLevelScalar() * 100))
            out["muted"] = bool(dev.EndpointVolume.GetMute())
            out["device"] = {"name": dev.FriendlyName, "id": dev.id}
            devices = []
            try:
                for d in AudioUtilities.GetAllDevices():
                    if str(getattr(d, "state", "")) == "AudioDeviceState.Active" and d.id.startswith("{0.0.0."):
                        devices.append({"id": d.id, "name": d.FriendlyName, "active": d.id == dev.id})
            except Exception:
                pass
            out["devices"] = devices
        except Exception as exc:  # pragma: no cover
            self._error = f"Аудиоустройство недоступно: {exc}"
        return out

    def _app_volume(self, process_name: str | None) -> dict | None:
        if not AUDIO_AVAILABLE or not process_name:
            return None
        try:
            AudioUtilities = _audio_utilities()
            target = process_name.lower().replace(".exe", "")
            for s in AudioUtilities.GetAllSessions():
                if s.Process and s.Process.name().lower().replace(".exe", "") == target and s.SimpleAudioVolume:
                    return {"name": process_name, "volume": int(round(s.SimpleAudioVolume.GetMasterVolume() * 100))}
        except Exception:
            return None
        return None

    def set_volume(self, value: float):
        if not AUDIO_AVAILABLE:
            return False, "Аудиоустройство недоступно"
        cfg = self._media_cfg()
        lo, hi = int(cfg.get("volume_min", 0)), int(cfg.get("volume_max", 100))
        v = max(lo, min(hi, float(value)))
        try:
            AudioUtilities = _audio_utilities()
            dev = AudioUtilities.GetSpeakers()
            dev.EndpointVolume.SetMasterVolumeLevelScalar(v / 100.0, None)
            return True, ""
        except Exception as exc:
            return False, f"Не удалось изменить громкость: {exc}"

    def set_mute(self, muted: bool | None = None):
        if not AUDIO_AVAILABLE:
            return False, "Аудиоустройство недоступно"
        try:
            AudioUtilities = _audio_utilities()
            dev = AudioUtilities.GetSpeakers()
            cur = bool(dev.EndpointVolume.GetMute())
            dev.EndpointVolume.SetMute((not cur) if muted is None else bool(muted), None)
            return True, ""
        except Exception as exc:
            return False, f"Не удалось изменить громкость: {exc}"

    def set_app_volume(self, process_name: str, value: float):
        if not AUDIO_AVAILABLE:
            return False, "Аудиоустройство недоступно"
        target = (process_name or "").lower().replace(".exe", "")
        try:
            AudioUtilities = _audio_utilities()
            for s in AudioUtilities.GetAllSessions():
                if s.Process and s.Process.name().lower().replace(".exe", "") == target and s.SimpleAudioVolume:
                    s.SimpleAudioVolume.SetMasterVolume(max(0.0, min(1.0, value / 100.0)), None)
                    return True, ""
            return False, "Сеанс приложения не найден"
        except Exception as exc:
            return False, f"Не удалось изменить громкость приложения: {exc}"

    def set_output_device(self, device_id: str):
        # Switching the Windows default endpoint requires the undocumented
        # IPolicyConfig COM interface; not implemented in this build.
        return False, "Выбор устройства вывода не поддерживается на этом ПК"

    # ------------------------------------------------------------- state
    async def snapshot(self, force: bool = False) -> dict:
        now = time.time()
        if not force and now - self._last_poll < 0.35 and self._last_state.get("updated"):
            state = dict(self._last_state)
            return state
        state = self._empty_state()
        state.update(await self._in_audio_thread(self._volume_state))
        cfg = self._media_cfg()
        session = None
        mgr = await self._mgr()
        if mgr is not None:
            try:
                session, sessions = await self._pick_session(mgr)
                state["sessions"] = [s.source_app_user_model_id for s in sessions]
            except Exception as exc:
                self._error = f"SMTC: {exc}"
        if session is not None:
            try:
                app_id = session.source_app_user_model_id or ""
                state["app_id"] = app_id
                state["app"] = app_id.replace(".exe", "").capitalize()
                props = await session.try_get_media_properties_async()
                state["title"] = props.title or ""
                state["artist"] = props.artist or ""
                state["album"] = props.album_title or ""
                info = session.get_playback_info()
                state["status"] = STATUS_NAMES.get(int(info.playback_status), "closed")
                state["playing"] = int(info.playback_status) == 4
                ctl = info.controls
                state["can_play"] = bool(getattr(ctl, "is_play_paused_toggle_enabled", False)
                                         or getattr(ctl, "is_play_enabled", False))
                state["can_next"] = bool(getattr(ctl, "is_next_enabled", False))
                state["can_prev"] = bool(getattr(ctl, "is_previous_enabled", False))
                state["can_repeat"] = bool(getattr(ctl, "is_repeat_enabled", False))
                state["can_shuffle"] = bool(getattr(ctl, "is_shuffle_enabled", False))
                try:
                    rep = info.auto_repeat_mode
                    state["repeat"] = REPEAT_MODES[int(rep)] if rep is not None else "none"
                except Exception:
                    state["repeat"] = "none"
                try:
                    state["shuffle"] = bool(info.is_shuffle_active)
                except Exception:
                    state["shuffle"] = False
                tl = session.get_timeline_properties()
                pos, end = _secs(tl.position), _secs(tl.end_time)
                # Some players (notably Chrome/YouTube via SMTC) keep the raw
                # timeline position unchanged while playing and only refresh it
                # on pause/seek. Anchor the raw value and advance it by wall clock
                # so the progress bar does not freeze between updates.
                pos_now = time.time()
                track_key = f"{app_id}|{state['title']}|{state['artist']}|{state['album']}"
                playing_now = state["playing"] is True
                stale_same = (
                    self._pos_raw is not None
                    and abs(pos - self._pos_raw) < 0.25
                )
                new_anchor = (
                    self._pos_raw is None
                    or track_key != self._pos_key
                    or playing_now != self._pos_playing
                    or pos < self._pos_raw - 1.0
                    or (not stale_same)
                )
                if new_anchor:
                    self._pos_key = track_key
                    self._pos_raw = pos
                    self._pos_base_wall = pos_now
                    self._pos_base_media = pos
                    self._pos_playing = playing_now
                    self._revision += 1
                if playing_now:
                    estimated = self._pos_base_media + max(0.0, pos_now - self._pos_base_wall)
                    if end > 0:
                        estimated = min(estimated, end)
                else:
                    estimated = pos
                state["position"] = max(0.0, estimated)
                state["duration"] = end
                state["can_seek"] = bool(getattr(ctl, "is_playback_position_enabled", False)
                                         and end > 0 and getattr(tl, "max_seek_time", None) is not None)
                # artwork (cached by track identity)
                if cfg.get("send_cover", True) and props.thumbnail is not None:
                    key = f"{app_id}|{state['title']}|{state['artist']}|{state['album']}"
                    if key == self._art_key and self._art_cache.get(key):
                        state["artwork"] = self._art_cache[key]
                    else:
                        try:
                            stream = await props.thumbnail.open_read_async()
                            from winrt.windows.storage.streams import DataReader
                            limit = int(cfg.get("cover_max_size", 512)) * 1024
                            size = min(int(stream.size or 0), limit)
                            if size > 0:
                                reader = DataReader(stream)
                                await reader.load_async(size)
                                data = bytes(reader.read_buffer(reader.unconsumed_buffer_length))
                                mime = "image/png" if data[:4] == b"\x89PNG" else "image/jpeg"
                                uri = f"data:{mime};base64," + base64.b64encode(data).decode("ascii")
                                self._art_cache = {key: uri}
                                self._art_key = key
                                state["artwork"] = uri
                        except Exception:
                            state["artwork"] = None
                if cfg.get("app_volume", True):
                    state["app_volume"] = await self._in_audio_thread(self._app_volume, app_id)
            except Exception as exc:
                self._error = f"Медиасессия недоступна: {exc}"
        state["updated"] = time.time()
        state["revision"] = self._revision
        state["supported"] = bool(SMTC_AVAILABLE or AUDIO_AVAILABLE)
        self._last_state = state
        self._last_poll = now
        return state

    # ---------------------------------------------------------- commands
    async def handle(self, msg: dict) -> tuple[bool, str]:
        cmd = msg.get("cmd")
        if cmd == "volume":
            return await self._in_audio_thread(self.set_volume, float(msg.get("value", 0)))
        if cmd == "mute":
            return await self._in_audio_thread(self.set_mute, msg.get("value"))
        if cmd == "app_volume":
            return await self._in_audio_thread(self.set_app_volume, str(msg.get("app", "")), float(msg.get("value", 0)))
        if cmd == "output":
            return self.set_output_device(str(msg.get("device", "")))
        if cmd == "refresh":
            await self.snapshot(force=True)
            return True, ""
        mgr = await self._mgr()
        if mgr is None:
            return False, "Системные медиасессии Windows недоступны"
        session = self._find_session(mgr, msg.get("app_id"))
        if session is None:
            if cmd in ("play_pause", "next", "prev", "play", "pause") and self._media_cfg().get("media_keys", True):
                self._media_key(cmd)
                return True, ""
            return False, "Нет активного воспроизведения"
        try:
            if cmd == "play_pause":
                ok = await session.try_toggle_play_pause_async()
            elif cmd == "play":
                ok = await session.try_play_async()
            elif cmd == "pause":
                ok = await session.try_pause_async()
            elif cmd == "next":
                ok = await session.try_skip_next_async()
            elif cmd == "prev":
                ok = await session.try_skip_previous_async()
            elif cmd == "seek":
                ticks = int(max(0.0, float(msg.get("value", 0))) * 10_000_000)
                ok = await session.try_change_playback_position_async(ticks)
            elif cmd == "seek_by":
                tl = session.get_timeline_properties()
                target = _secs(tl.position) + float(msg.get("value", 0))
                target = max(0.0, target)
                ok = await session.try_change_playback_position_async(int(target * 10_000_000))
            elif cmd == "repeat":
                mode = msg.get("value")
                if isinstance(mode, str):
                    mode = REPEAT_MODES.index(mode) if mode in REPEAT_MODES else 0
                ok = await session.try_change_auto_repeat_mode_async(int(mode))
            elif cmd == "repeat_next":
                cur = session.get_playback_info().auto_repeat_mode
                nxt = ((int(cur) if cur is not None else 0) + 1) % 3
                ok = await session.try_change_auto_repeat_mode_async(nxt)
            elif cmd == "shuffle":
                val = msg.get("value")
                if val is None:
                    val = not bool(session.get_playback_info().is_shuffle_active)
                ok = await session.try_change_shuffle_active_async(bool(val))
            else:
                return False, f"Неизвестная медиа-команда: {cmd}"
            await asyncio.sleep(0.08)
            await self.snapshot(force=True)
            if ok is False:
                return False, "Плеер не поддерживает это действие"
            return True, ""
        except Exception as exc:
            return False, f"Ошибка управления медиа: {exc}"

    @staticmethod
    def _media_key(cmd: str):
        import ctypes
        vk = {"play_pause": 0xB3, "next": 0xB0, "prev": 0xB1}.get(cmd)
        if not vk:
            return
        user32 = ctypes.windll.user32
        user32.keybd_event(vk, 0, 0, 0)
        user32.keybd_event(vk, 0, 2, 0)