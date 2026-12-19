"""Mouse / keyboard injection for the Touchpad screen (Windows SendInput)."""

from __future__ import annotations

import ctypes
import sys
import threading
import time

if sys.platform != "win32":  # pragma: no cover - server is Windows-only
    raise RuntimeError("REMOTION server requires Windows")

user32 = ctypes.WinDLL("user32", use_last_error=True)

ULONG_PTR = ctypes.c_ulonglong if ctypes.sizeof(ctypes.c_void_p) == 8 else ctypes.c_ulong

INPUT_MOUSE = 0
INPUT_KEYBOARD = 1

MOUSEEVENTF_MOVE = 0x0001
MOUSEEVENTF_LEFTDOWN = 0x0002
MOUSEEVENTF_LEFTUP = 0x0004
MOUSEEVENTF_RIGHTDOWN = 0x0008
MOUSEEVENTF_RIGHTUP = 0x0010
MOUSEEVENTF_MIDDLEDOWN = 0x0020
MOUSEEVENTF_MIDDLEUP = 0x0040
MOUSEEVENTF_WHEEL = 0x0800
MOUSEEVENTF_HWHEEL = 0x01000
MOUSEEVENTF_XDOWN = 0x0080
MOUSEEVENTF_XUP = 0x0100
MOUSEEVENTF_MOVE_NOCOALESCE = 0x2000

KEYEVENTF_KEYUP = 0x0002
KEYEVENTF_UNICODE = 0x0004
KEYEVENTF_SCANCODE = 0x0008


class MOUSEINPUT(ctypes.Structure):
    _fields_ = [
        ("dx", ctypes.c_long), ("dy", ctypes.c_long), ("mouseData", ctypes.c_ulong),
        ("dwFlags", ctypes.c_ulong), ("time", ctypes.c_ulong), ("dwExtraInfo", ULONG_PTR),
    ]


class KEYBDINPUT(ctypes.Structure):
    _fields_ = [
        ("wVk", ctypes.c_ushort), ("wScan", ctypes.c_ushort), ("dwFlags", ctypes.c_ulong),
        ("time", ctypes.c_ulong), ("dwExtraInfo", ULONG_PTR),
    ]


class HARDWAREINPUT(ctypes.Structure):
    _fields_ = [("uMsg", ctypes.c_ulong), ("wParamL", ctypes.c_ushort), ("wParamH", ctypes.c_ushort)]


class _INPUTUNION(ctypes.Union):
    _fields_ = [("mi", MOUSEINPUT), ("ki", KEYBDINPUT), ("hi", HARDWAREINPUT)]


class INPUT(ctypes.Structure):
    _anonymous_ = ("u",)
    _fields_ = [("type", ctypes.c_ulong), ("u", _INPUTUNION)]


VK = {
    "backspace": 0x08, "tab": 0x09, "enter": 0x0D, "return": 0x0D, "shift": 0x10,
    "ctrl": 0x11, "control": 0x11, "alt": 0x12, "pause": 0x13, "capslock": 0x14,
    "esc": 0x1B, "escape": 0x1B, "space": 0x20, "pageup": 0x21, "pgup": 0x21,
    "pagedown": 0x22, "pgdn": 0x22, "end": 0x23, "home": 0x24, "left": 0x25,
    "up": 0x26, "right": 0x27, "down": 0x28, "insert": 0x2D, "ins": 0x2D,
    "delete": 0x2E, "del": 0x2E, "win": 0x5B, "lwin": 0x5B, "rwin": 0x5C,
    "apps": 0x5D, "numlock": 0x90, "scrolllock": 0x91, "printscreen": 0x2C,
    ";": 0xBA, "=": 0xBB, ",": 0xBC, "-": 0xBD, ".": 0xBE, "/": 0xBF, "`": 0xC0,
    "[": 0xDB, "\\": 0xDC, "]": 0xDD, "'": 0xDE,
}
for _i in range(1, 25):
    VK[f"f{_i}"] = 0x6F + _i

EXTENDED = {0x21, 0x22, 0x23, 0x24, 0x25, 0x26, 0x27, 0x28, 0x2D, 0x2E, 0x5B, 0x5C, 0x5D, 0x2C, 0x90}


class InputController:
    def __init__(self):
        self._lock = threading.Lock()
        self._down_buttons: set[str] = set()
        self._down_keys: set[int] = set()
        self._last_move = 0.0

    # ----------------------------------------------------------- helpers
    @staticmethod
    def session_locked() -> bool:
        """True when the Windows workstation is locked / no input desktop."""
        try:
            hdesk = user32.OpenInputDesktop(0, False, 0x0100)  # DESKTOP_SWITCHDESKTOP
            if not hdesk:
                return True
            user32.CloseDesktop(hdesk)
            return False
        except Exception:
            return False

    def release_all(self):
        with self._lock:
            for b in list(self._down_buttons):
                self._mouse_button(b, up=True)
            self._down_buttons.clear()
            for vk in list(self._down_keys):
                self._send_key(vk, up=True)
            self._down_keys.clear()

    def _send(self, inp: INPUT):
        user32.SendInput(1, ctypes.byref(inp), ctypes.sizeof(INPUT))

    def _mouse(self, flags: int, dx: int = 0, dy: int = 0, data: int = 0):
        inp = INPUT(type=INPUT_MOUSE)
        inp.mi = MOUSEINPUT(dx=dx, dy=dy, mouseData=data & 0xFFFFFFFF, dwFlags=flags, time=0, dwExtraInfo=0)
        self._send(inp)

    def _mouse_button(self, button: str, up: bool):
        if button == "left":
            self._mouse(MOUSEEVENTF_LEFTUP if up else MOUSEEVENTF_LEFTDOWN)
        elif button == "right":
            self._mouse(MOUSEEVENTF_RIGHTUP if up else MOUSEEVENTF_RIGHTDOWN)
        elif button == "middle":
            self._mouse(MOUSEEVENTF_MIDDLEUP if up else MOUSEEVENTF_MIDDLEDOWN)

    # ------------------------------------------------------------- mouse
    def move(self, dx: float, dy: float):
        if not dx and not dy:
            return
        # accumulate fractional parts so slow movement is not lost
        self._acc_x = getattr(self, "_acc_x", 0.0) + dx
        self._acc_y = getattr(self, "_acc_y", 0.0) + dy
        ix, iy = int(self._acc_x), int(self._acc_y)
        if ix == 0 and iy == 0:
            return
        self._acc_x -= ix
        self._acc_y -= iy
        with self._lock:
            self._mouse(MOUSEEVENTF_MOVE, ix, iy)

    def mouse_down(self, button: str = "left"):
        with self._lock:
            if button not in self._down_buttons:
                self._mouse_button(button, up=False)
                self._down_buttons.add(button)

    def mouse_up(self, button: str = "left"):
        with self._lock:
            if button in self._down_buttons:
                self._mouse_button(button, up=True)
                self._down_buttons.discard(button)

    def click(self, button: str = "left", count: int = 1):
        with self._lock:
            for _ in range(max(1, min(3, int(count)))):
                self._mouse_button(button, up=False)
                self._mouse_button(button, up=True)
                if count > 1:
                    time.sleep(0.04)

    def scroll(self, dy: float = 0, dx: float = 0):
        with self._lock:
            if dy:
                self._mouse(MOUSEEVENTF_WHEEL, data=int(round(dy * 120)))
            if dx:
                self._mouse(MOUSEEVENTF_HWHEEL, data=int(round(dx * 120)))

    # ---------------------------------------------------------- keyboard
    def _send_key(self, vk: int, up: bool = False, extended: bool | None = None):
        inp = INPUT(type=INPUT_KEYBOARD)
        flags = KEYEVENTF_KEYUP if up else 0
        if extended is None:
            extended = vk in EXTENDED
        if extended:
            flags |= 0x0001  # KEYEVENTF_EXTENDEDKEY
        inp.ki = KEYBDINPUT(wVk=vk, wScan=user32.MapVirtualKeyW(vk, 0), dwFlags=flags, time=0, dwExtraInfo=0)
        self._send(inp)

    def key_down(self, vk: int, extended: bool | None = None):
        with self._lock:
            if vk not in self._down_keys:
                self._send_key(vk, up=False, extended=extended)
                self._down_keys.add(vk)

    def key_up(self, vk: int, extended: bool | None = None):
        with self._lock:
            if vk in self._down_keys:
                self._send_key(vk, up=True, extended=extended)
                self._down_keys.discard(vk)

    def _vk_for(self, name: str) -> int | None:
        n = (name or "").lower().strip()
        if n in VK:
            return VK[n]
        if len(n) == 1:
            res = user32.VkKeyScanW(ord(n))
            if res != -1:
                return res & 0xFF
        if n.startswith("vk"):
            try:
                return int(n[2:])
            except ValueError:
                return None
        return None

    def key_tap(self, name: str, mods: list[str] | None = None):
        vk = self._vk_for(name)
        if vk is None:
            return
        mod_vks = [m for m in (self._vk_for(x) for x in (mods or [])) if m]
        with self._lock:
            for m in mod_vks:
                self._send_key(m, up=False)
            self._send_key(vk, up=False)
            self._send_key(vk, up=True)
            for m in reversed(mod_vks):
                self._send_key(m, up=True)

    def combo(self, keys: list[str]):
        """Press a key combination, e.g. ["alt", "tab"]."""
        if not keys:
            return
        self.key_tap(keys[-1], keys[:-1])

    def type_text(self, text: str):
        if not text:
            return
        data = text.encode("utf-16-le")
        with self._lock:
            for i in range(0, len(data), 2):
                unit = int.from_bytes(data[i:i + 2], "little")
                down = INPUT(type=INPUT_KEYBOARD)
                down.ki = KEYBDINPUT(wVk=0, wScan=unit, dwFlags=KEYEVENTF_UNICODE, time=0, dwExtraInfo=0)
                self._send(down)
                up = INPUT(type=INPUT_KEYBOARD)
                up.ki = KEYBDINPUT(wVk=0, wScan=unit, dwFlags=KEYEVENTF_UNICODE | KEYEVENTF_KEYUP, time=0, dwExtraInfo=0)
                self._send(up)

    def backspace(self, count: int = 1):
        for _ in range(max(1, min(50, int(count)))):
            self.key_tap("backspace")

    def handle(self, msg: dict):
        """Dispatch an ``input.mouse`` / ``input.key`` message."""
        action = msg.get("action")
        if action == "move":
            self.move(float(msg.get("dx", 0)), float(msg.get("dy", 0)))
        elif action == "click":
            self.click(msg.get("button", "left"), int(msg.get("count", 1)))
        elif action == "down":
            self.mouse_down(msg.get("button", "left"))
        elif action == "up":
            self.mouse_up(msg.get("button", "left"))
        elif action == "scroll":
            self.scroll(float(msg.get("dy", 0)), float(msg.get("dx", 0)))
        elif action == "zoom":
            # Ctrl + wheel gives zoom in browsers / viewers / Explorer
            delta = float(msg.get("delta", 0))
            if delta:
                self.key_down(0x11)
                self.scroll(delta)
                self.key_up(0x11)
        elif action == "text":
            self.type_text(str(msg.get("text", "")))
        elif action == "key":
            name = str(msg.get("key", ""))
            if name == "alt_tab":
                self.key_tap("tab", ["alt"])
            elif name == "alt_shift_tab":
                self.key_tap("tab", ["alt", "shift"])
            elif name == "win_tab":
                self.key_tap("tab", ["win"])
            elif name == "copy":
                self.key_tap("c", ["ctrl"])
            elif name == "paste":
                self.key_tap("v", ["ctrl"])
            elif name == "cut":
                self.key_tap("x", ["ctrl"])
            elif name == "undo":
                self.key_tap("z", ["ctrl"])
            elif name == "select_all":
                self.key_tap("a", ["ctrl"])
            elif name == "backspace":
                self.backspace(int(msg.get("count", 1)))
            else:
                self.key_tap(name, msg.get("mods"))
        elif action == "combo":
            self.combo([str(k) for k in msg.get("keys", [])])
        elif action == "release":
            self.release_all()