"""Power management: sleep / hibernate / restart / shutdown / lock, scheduling, WoL."""

from __future__ import annotations

import ctypes
import socket
import subprocess
import threading
import time
import uuid


ACTION_NAMES = {
    "sleep": "Сон", "hibernate": "Гибернация", "restart": "Перезагрузка",
    "shutdown": "Выключение", "lock": "Блокировка",
}
ACTION_VERBS = {
    "sleep": "переведён в спящий режим", "hibernate": "переведён в режим гибернации",
    "restart": "перезагружен", "shutdown": "выключен", "lock": "заблокирован",
}


class PowerController:
    def __init__(self, settings_provider, broadcast=None):
        self._settings = settings_provider
        self._broadcast = broadcast  # async callback(event dict) or None
        self._lock = threading.RLock()
        self.schedule: dict | None = None
        self._warned = False
        self.status = "connected"
        self.pending_cancel = False
        self.log: list[dict] = []

    # ------------------------------------------------------------ helpers
    @staticmethod
    def _cfg():
        return {}

    def _power_cfg(self) -> dict:
        return self._settings().get("power", {})

    def _run(self, args: list[str], timeout=8):
        try:
            return subprocess.run(args, capture_output=True, timeout=timeout, creationflags=0x08000000)
        except Exception as exc:
            raise RuntimeError(str(exc))

    def _message_box_timeout(self, text: str, title: str, flags: int, timeout_sec: int) -> int:
        try:
            return ctypes.windll.user32.MessageBoxTimeoutW(0, text, title, flags, 0, int(timeout_sec * 1000))
        except Exception:
            return 0

    def _pc_warning(self, text: str, timeout_sec: int):
        threading.Thread(
            target=self._message_box_timeout,
            args=(text, "REMOTION", 0x00000040 | 0x00040000 | 0x00001000, timeout_sec),
            daemon=True,
        ).start()

    def _pc_confirm(self, action: str) -> bool:
        text = f"REMOTION: удалённое устройство запрашивает действие «{ACTION_NAMES.get(action, action)}».\nВыполнить?"
        res = self._message_box_timeout(text, "REMOTION — подтверждение", 0x00000004 | 0x00000020 | 0x00040000 | 0x00001000, 25)
        return res == 6  # IDYES

    def _confirm_mode(self) -> str:
        return self._power_cfg().get("confirm_on_pc", "restart_shutdown")

    def _needs_pc_confirm(self, action: str) -> bool:
        mode = self._confirm_mode()
        if mode == "never":
            return False
        if mode == "all":
            return True
        return action in ("restart", "shutdown")

    def _log(self, action: str, result: str, device: str = "", scheduled: bool = False):
        self.log.insert(0, {"ts": int(time.time() * 1000), "action": action, "result": result,
                            "device": device, "scheduled": scheduled})
        del self.log[200:]

    # -------------------------------------------------------------- state
    def state(self) -> dict:
        with self._lock:
            sched = None
            if self.schedule:
                remaining = max(0, int(round((self.schedule["at"] - time.time() * 1000) / 1000)))
                sched = {**self.schedule, "remaining": remaining, "label": ACTION_NAMES.get(self.schedule["action"], "")}
            pc = self._power_cfg()
            return {
                "status": self.status,
                "uptime": int(time.time() - self._boot_time()),
                "schedule": sched,
                "confirm_on_pc": self._confirm_mode(),
                "warning": pc.get("warning", True),
                "warning_seconds": pc.get("warning_seconds", 60),
                "min_delay_min": pc.get("min_delay_min", 1),
                "max_horizon_h": pc.get("max_horizon_h", 24),
                "actions": pc.get("actions", {}),
                "schedule_allowed": pc.get("schedule", {}),
                "allow_cancel": pc.get("allow_cancel", True),
                "wol": pc.get("wol", {"enabled": False, "mac": ""}),
                "log": self.log[:20],
                "ts": int(time.time() * 1000),
            }

    @staticmethod
    def _boot_time() -> float:
        try:
            import psutil
            return psutil.boot_time()
        except Exception:
            return time.time()

    def _emit(self, event: dict):
        if self._broadcast:
            try:
                self._broadcast(event)
            except Exception:
                pass

    # ------------------------------------------------------------ actions
    def execute(self, action: str, device: str = "", scheduled: bool = False) -> tuple[bool, str]:
        cfg = self._power_cfg()
        if action not in ("sleep", "hibernate", "restart", "shutdown", "lock"):
            return False, "Неизвестное действие питания"
        if not cfg.get("actions", {}).get(action, False):
            return False, "Действие запрещено в настройках на ПК"
        if self._needs_pc_confirm(action) and not self._pc_confirm(action):
            self._log(action, "отклонено на ПК", device, scheduled)
            return False, "Действие отклонено на ПК"
        try:
            if action == "lock":
                ok = bool(ctypes.windll.user32.LockWorkStation())
                self._log(action, "выполнено" if ok else "ошибка", device, scheduled)
                return (True, "") if ok else (False, "Не удалось заблокировать сеанс")
            if action == "sleep":
                self.status = "sleeping"
                ctypes.windll.powrprof.SetSuspendState(0, 1, 0)
                self._log(action, "выполнено", device, scheduled)
                return True, ""
            if action == "hibernate":
                self.status = "sleeping"
                res = self._run(["shutdown", "/h"])
                if res.returncode != 0:
                    self.status = "connected"
                    return False, "Гибернация не включена в Windows"
                self._log(action, "выполнено", device, scheduled)
                return True, ""
            if action in ("restart", "shutdown"):
                flag = "/r" if action == "restart" else "/s"
                delay = 0
                if not scheduled and cfg.get("warning", True) and not self.pending_cancel:
                    delay = int(cfg.get("warning_seconds", 60))
                force = "/f" if cfg.get("force_close", False) else ""
                args = ["shutdown", flag, "/t", str(delay)]
                if force:
                    args.append(force)
                if delay > 0:
                    text = cfg.get("warning_text", "{seconds}").replace("{seconds}", str(delay))
                    if len(text) < 500:
                        args += ["/c", text]
                    self._pc_warning(text, delay)
                    self.pending_cancel = True
                else:
                    self.status = "shutting_down"
                res = self._run([a for a in args if a])
                if res.returncode != 0:
                    err = (res.stderr or b"").decode("cp866", errors="replace").strip()
                    self.status = "connected"
                    return False, f"Windows отклонила команду: {err[:120]}"
                self._log(action, "команда отправлена", device, scheduled)
                self._emit({"type": "notify", "category": "power", "title": "REMOTION",
                            "body": f"ПК: {ACTION_NAMES[action].lower()} через {delay} с" if delay else "Команда отправлена"})
                return True, ""
        except Exception as exc:
            self._log(action, f"ошибка: {exc}", device, scheduled)
            return False, str(exc)
        return False, "Неизвестное действие"

    # ----------------------------------------------------------- schedule
    def schedule_action(self, action: str, at_ms: int, device: str = "", created_by: str = "") -> tuple[bool, str, dict | None]:
        cfg = self._power_cfg()
        if not cfg.get("actions", {}).get(action, False):
            return False, "Действие запрещено в настройках на ПК", None
        if not cfg.get("schedule", {}).get("enabled", False) or not cfg.get("schedule", {}).get(action, False):
            return False, "Планирование этого действия запрещено в настройках на ПК", None
        now_ms = int(time.time() * 1000)
        delay_sec = (at_ms - now_ms) / 1000
        if delay_sec < cfg.get("min_delay_min", 1) * 60 - 1:
            return False, f"Минимальная задержка — {cfg.get('min_delay_min', 1)} мин", None
        if delay_sec > cfg.get("max_horizon_h", 24) * 3600 + 1:
            return False, f"Максимальный горизонт планирования — {cfg.get('max_horizon_h', 24)} ч", None
        with self._lock:
            self.schedule = {
                "id": uuid.uuid4().hex[:8], "action": action, "at": int(at_ms),
                "created": now_ms, "device": device,
            }
            self._warned = False
            self._log(action, "запланировано", device, True)
            return True, "", self.state()["schedule"]

    def cancel(self, device: str = "") -> tuple[bool, str]:
        cfg = self._power_cfg()
        if not cfg.get("allow_cancel", True):
            return False, "Отмена запрещена в настройках на ПК"
        with self._lock:
            had = self.schedule is not None or self.pending_cancel
            if not had:
                return False, "Нет активного запланированного действия"
            sched = self.schedule
            self.schedule = None
            self._warned = False
            if self.pending_cancel:
                try:
                    self._run(["shutdown", "/a"])
                except Exception:
                    pass
                self.pending_cancel = False
                if self.status == "shutting_down":
                    self.status = "connected"
            label = ACTION_NAMES.get(sched["action"], "действие") if sched else "Выключение"
            self._log(sched["action"] if sched else "cancel", "отменено", device, bool(sched))
            return True, f"Запланированное {label.lower()} отменено"

    def tick(self) -> bool:
        """Called by server loop each second. Returns True when state changed."""
        with self._lock:
            if not self.schedule:
                return False
            now_ms = int(time.time() * 1000)
            remaining = (self.schedule["at"] - now_ms) / 1000
            cfg = self._power_cfg()
            if not self._warned and cfg.get("warning", True) and remaining <= cfg.get("warning_seconds", 60):
                self._warned = True
                action = self.schedule["action"]
                text = cfg.get("warning_text", "REMOTION: {action} через {seconds} с")
                text = text.replace("{seconds}", str(max(1, int(remaining)))).replace("{action}", ACTION_NAMES.get(action, action))
                self._pc_warning(text, max(1, int(remaining)))
                self._emit({"type": "notify", "category": "power", "title": "REMOTION",
                            "body": f"Через {max(1, int(remaining))} с: {ACTION_NAMES.get(action, action).lower()}"})
            if remaining <= 0:
                action = self.schedule["action"]
                device = self.schedule.get("device", "")
                self.schedule = None
                ok, err = self.execute(action, device, scheduled=True)
                if not ok:
                    self._emit({"type": "notify", "category": "power", "title": "REMOTION",
                                "body": f"Не удалось выполнить: {err}"})
                return True
            return True

    # ---------------------------------------------------------------- WoL
    def wake_on_lan(self) -> tuple[bool, str]:
        cfg = self._power_cfg().get("wol", {})
        if not cfg.get("enabled") or not cfg.get("mac"):
            return False, "Пробуждение по сети не настроено на ПК"
        mac = cfg["mac"].replace(":", "").replace("-", "").strip()
        if len(mac) != 12:
            return False, "Некорректный MAC-адрес в настройках сервера"
        try:
            data = bytes.fromhex(mac)
            packet = b"\xff" * 6 + data * 16
            s = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
            s.setsockopt(socket.SOL_SOCKET, socket.SO_BROADCAST, 1)
            s.sendto(packet, ("255.255.255.255", 9))
            s.sendto(packet, ("255.255.255.255", 7))
            s.close()
            return True, ""
        except Exception as exc:
            return False, f"Не удалось отправить пакет пробуждения: {exc}"

    def handle(self, msg: dict, device: str = "") -> tuple[bool, str]:
        cmd = msg.get("cmd")
        if cmd in ("sleep", "hibernate", "restart", "shutdown", "lock"):
            return self.execute(cmd, device)
        if cmd == "schedule":
            action = msg.get("action")
            at = msg.get("at")
            if action not in ACTION_NAMES:
                return False, "Неизвестное действие"
            if at is None:
                minutes = float(msg.get("in_min", 0))
                at = int(time.time() * 1000 + minutes * 60_000)
            return self.schedule_action(action, int(at), device)[:2]
        if cmd == "cancel":
            return self.cancel(device)
        if cmd == "wol":
            return self.wake_on_lan()
        return False, f"Неизвестная команда питания: {cmd}"