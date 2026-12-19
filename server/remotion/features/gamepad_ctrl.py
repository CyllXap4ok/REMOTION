"""Virtual gamepad state receiver. Uses ViGEmBus through ``vgamepad`` when installed."""

from __future__ import annotations

import threading
import time

try:
    import vgamepad as vg
    VGAMEPAD_AVAILABLE = True
except Exception:  # pragma: no cover
    vg = None
    VGAMEPAD_AVAILABLE = False


BUTTON_MAP_XBOX = {
    "a": "XUSB_GAMEPAD_A", "b": "XUSB_GAMEPAD_B", "x": "XUSB_GAMEPAD_X", "y": "XUSB_GAMEPAD_Y",
    "lb": "XUSB_GAMEPAD_LEFT_SHOULDER", "rb": "XUSB_GAMEPAD_RIGHT_SHOULDER",
    "back": "XUSB_GAMEPAD_BACK", "start": "XUSB_GAMEPAD_START", "guide": "XUSB_GAMEPAD_GUIDE",
    "l3": "XUSB_GAMEPAD_LEFT_THUMB", "r3": "XUSB_GAMEPAD_RIGHT_THUMB",
    "dpad_up": "XUSB_GAMEPAD_DPAD_UP", "dpad_down": "XUSB_GAMEPAD_DPAD_DOWN",
    "dpad_left": "XUSB_GAMEPAD_DPAD_LEFT", "dpad_right": "XUSB_GAMEPAD_DPAD_RIGHT",
}
BUTTON_MAP_DS4 = {
    "a": "DS4_BUTTON_CROSS", "b": "DS4_BUTTON_CIRCLE", "x": "DS4_BUTTON_SQUARE", "y": "DS4_BUTTON_TRIANGLE",
    "lb": "DS4_BUTTON_SHOULDER_LEFT", "rb": "DS4_BUTTON_SHOULDER_RIGHT",
    "back": "DS4_BUTTON_SHARE", "start": "DS4_BUTTON_OPTIONS", "guide": "DS4_BUTTON_SPECIAL",
    "l3": "DS4_BUTTON_THUMB_LEFT", "r3": "DS4_BUTTON_THUMB_RIGHT",
    "dpad_up": "DS4_BUTTON_DPAD_NORTH", "dpad_down": "DS4_BUTTON_DPAD_SOUTH",
    "dpad_left": "DS4_BUTTON_DPAD_WEST", "dpad_right": "DS4_BUTTON_DPAD_EAST",
}


class GamepadController:
    def __init__(self, settings_provider):
        self._settings = settings_provider
        self._lock = threading.RLock()
        self.pads: dict[int, dict] = {}  # slot -> {"profile", "pad", "state"}
        self.last_activity = 0.0
        self.driver_installed = VGAMEPAD_AVAILABLE

    def status(self) -> dict:
        gp = self._settings().get("gamepad", {})
        return {
            "driver_installed": self.driver_installed,
            "driver": "ViGEmBus",
            "types": {"xbox": bool(gp.get("xbox", True)), "ps": bool(gp.get("ps", True))},
            "slots": int(gp.get("slots", 1)),
            "rate_hz": int(gp.get("rate_hz", 125)),
        }

    def _create(self, slot: int, profile: str):
        if not VGAMEPAD_AVAILABLE:
            return None
        try:
            if profile == "ps":
                pad = vg.VDS4Gamepad()
            else:
                pad = vg.VX360Gamepad()
            pad.reset()
            return pad
        except Exception:
            return None

    def switch(self, slot: int, profile: str, device: str = "") -> tuple[bool, str]:
        gp = self._settings().get("gamepad", {})
        slots = int(gp.get("slots", 1))
        if slot < 1 or slot > slots:
            return False, f"Игровой слот {slot} не разрешён на сервере"
        if profile == "ps" and not gp.get("ps", True):
            return False, "Геймпад DualShock 4 запрещён в настройках на ПК"
        if profile == "xbox" and not gp.get("xbox", True):
            return False, "Геймпад Xbox 360 запрещён в настройках на ПК"
        with self._lock:
            old = self.pads.get(slot)
            if old and old.get("pad"):
                try:
                    old["pad"].reset()
                    del old["pad"]
                except Exception:
                    pass
            pad = self._create(slot, profile)
            self.pads[slot] = {"profile": profile, "pad": pad, "state": {}, "ts": time.time()}
            if not self.driver_installed:
                return True, "driver_missing"
            return True, ""

    def handle(self, msg: dict, device: str = "") -> tuple[bool, str]:
        action = msg.get("action", "state")
        slot = int(msg.get("slot", 1))
        profile = msg.get("profile", "xbox")
        if action == "switch":
            return self.switch(slot, profile, device)
        if action == "release":
            with self._lock:
                p = self.pads.get(slot)
                if p and p.get("pad"):
                    try:
                        p["pad"].reset()
                        p["pad"].update()
                    except Exception:
                        pass
                if p:
                    p["state"] = {}
            return True, ""
        if action == "state":
            with self._lock:
                padinfo = self.pads.get(slot)
                if padinfo is None or padinfo["profile"] != profile:
                    ok, note = self.switch(slot, profile, device)
                    padinfo = self.pads.get(slot)
                if padinfo is None:
                    return False, "Не удалось создать виртуальный геймпад"
                state = msg.get("s") or {}
                padinfo["state"] = state
                padinfo["ts"] = time.time()
                pad = padinfo.get("pad")
                if pad is not None:
                    try:
                        self._apply(pad, profile, state)
                    except Exception:
                        pass
                self.last_activity = time.time()
            return True, ""
        return False, f"Неизвестная команда геймпада: {action}"

    def _apply(self, pad, profile: str, s: dict):
        pressed = set(s.get("b") or [])
        if isinstance(s.get("b"), str):
            pressed = set(s["b"].split(","))
        mapping = BUTTON_MAP_DS4 if profile == "ps" else BUTTON_MAP_XBOX
        for name, enum_name in mapping.items():
            btn = getattr(vg.DS4Button if profile == "ps" else vg.XUSB_BUTTON, enum_name, None)
            if btn is None:
                continue
            if name in pressed or (name.startswith("dpad_") and name[5:] in pressed):
                pad.press_button(btn)
            else:
                pad.release_button(btn)
        axes = s.get("a") or {}
        lx = max(-1.0, min(1.0, float(axes.get("lx", 0)) / 100.0))
        ly = max(-1.0, min(1.0, float(axes.get("ly", 0)) / 100.0))
        rx = max(-1.0, min(1.0, float(axes.get("rx", 0)) / 100.0))
        ry = max(-1.0, min(1.0, float(axes.get("ry", 0)) / 100.0))
        lt = max(0.0, min(1.0, float(axes.get("lt", 0)) / 100.0))
        rt = max(0.0, min(1.0, float(axes.get("rt", 0)) / 100.0))
        pad.left_joystick_float(lx, ly)
        pad.right_joystick_float(rx, ry)
        pad.left_trigger_float(lt)
        pad.right_trigger_float(rt)
        pad.update()

    def release_all(self):
        with self._lock:
            for slot, info in self.pads.items():
                pad = info.get("pad")
                if pad is not None:
                    try:
                        pad.reset()
                        pad.update()
                    except Exception:
                        pass
                info["state"] = {}