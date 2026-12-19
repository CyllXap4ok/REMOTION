"""System tray icon (pystray) for the REMOTION server."""

from __future__ import annotations

import os
import subprocess
import threading


def tray_image(size: int = 64):
    from PIL import Image, ImageDraw
    s = size
    img = Image.new("RGBA", (s, s), (0, 0, 0, 0))
    d = ImageDraw.Draw(img)
    # rounded blue square with two-tone gradient
    d.rounded_rectangle((2, 2, s - 3, s - 3), radius=int(s * 0.28), fill=(76, 141, 255, 255))
    d.rounded_rectangle((2, int(s * 0.52), s - 3, s - 3), radius=int(s * 0.28), fill=(107, 122, 255, 255))
    # monitor glyph
    x0, y0, x1, y1 = int(s * 0.22), int(s * 0.24), int(s * 0.78), int(s * 0.62)
    d.rounded_rectangle((x0, y0, x1, y1), radius=int(s * 0.07), fill=(255, 255, 255, 255))
    d.rectangle((x0 + 4, y0 + 4, x1 - 4, y1 - 4), fill=(76, 141, 255, 255))
    d.rounded_rectangle((int(s * 0.42), y1, int(s * 0.58), int(s * 0.74)), radius=2, fill=(255, 255, 255, 255))
    d.rounded_rectangle((int(s * 0.32), int(s * 0.74), int(s * 0.68), int(s * 0.80)), radius=int(s * 0.03), fill=(255, 255, 255, 255))
    return img


def save_icon_file(path: str):
    img = tray_image(256)
    img.save(path, format="ICO",
             sizes=[(16, 16), (24, 24), (32, 32), (48, 48), (64, 64), (128, 128), (256, 256)])
    return path


class TrayController:
    def __init__(self, server, on_open=None, on_quit=None, on_profile=None, on_new_code=None):
        self.server = server
        self.on_open = on_open
        self.on_quit = on_quit
        self.on_profile = on_profile
        self.on_new_code = on_new_code
        self._icon = None
        self._thread = None
        self._last_profile_id = None

    # ------------------------------------------------------------- callbacks
    def _open(self, icon=None, item=None):
        if self.on_open:
            self.on_open()

    def _rotate(self, icon=None, item=None):
        try:
            self.server.pairing.rotate()
            if self.on_new_code:
                self.on_new_code()
        except Exception:
            pass

    def _quit(self, icon=None, item=None):
        if self.on_quit:
            self.on_quit()

    def _open_data(self, icon=None, item=None):
        try:
            path = str(self.server.cfg.data_dir)
            os.makedirs(path, exist_ok=True)
            subprocess.Popen(["explorer", path])
        except Exception:
            pass

    def _set_profile(self, pid: str):
        def handler(icon=None, item=None):
            if self.on_profile:
                self.on_profile(pid)
        return handler

    def _profile_checked(self, pid: str):
        def check(item):
            return self.server.profile_id() == pid
        return check

    # ---------------------------------------------------------------- build
    def _build_menu(self):
        import pystray
        profiles = self.server.cfg.data.get("profiles", {})
        profile_items = []
        for pid, prof in profiles.items():
            name = prof.get("name", pid)
            profile_items.append(
                pystray.MenuItem(
                    f"{name} ({pid})",
                    self._set_profile(pid),
                    checked=self._profile_checked(pid),
                    radio=True,
                )
            )
        return pystray.Menu(
            pystray.MenuItem(
                lambda item: f"Код подключения: {self.server.pairing.code}  (ещё {self.server.pairing.seconds_left} с)",
                None,
                enabled=False,
            ),
            pystray.MenuItem("Открыть окно REMOTION", self._open, default=True),
            pystray.MenuItem("Новый код подключения", self._rotate),
            pystray.Menu.SEPARATOR,
            pystray.MenuItem("Профиль настроек", pystray.Menu(*profile_items)),
            pystray.Menu.SEPARATOR,
            pystray.MenuItem("Открыть папку данных", self._open_data),
            pystray.MenuItem("Выход (остановить сервер)", self._quit),
        )

    def start(self):
        import pystray
        try:
            self._icon = pystray.Icon(
                "remotion-server",
                tray_image(64),
                f"REMOTION — сервер ({self.server.pc_name()}, порт {self.server.port})",
                self._build_menu(),
            )
            self._thread = threading.Thread(target=self._icon.run, name="remotion-tray", daemon=True)
            self._thread.start()
            return True
        except Exception as exc:
            try:
                self.server.log_line("warn", f"Не удалось создать значок в трее: {exc}")
            except Exception:
                pass
            return False

    def notify(self, title: str, text: str):
        try:
            if self._icon is not None:
                self._icon.notify(text, title)
        except Exception:
            pass

    def stop(self):
        try:
            if self._icon is not None:
                self._icon.stop()
        except Exception:
            pass