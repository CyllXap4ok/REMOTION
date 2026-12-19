"""Windows desktop window for the REMOTION server (Tkinter).

The window can work in two modes:
  * standalone (``--gui``): closing the window stops the server;
  * tray mode (default for the packaged .exe): closing the window hides it to
    the notification area, the server keeps running; the tray icon menu can
    reopen the window or exit the application.
"""

from __future__ import annotations

import threading
import time

from . import firewall


def qr_pil(payload: str, size: int = 260):
    import qrcode
    qr = qrcode.QRCode(border=1, box_size=8)
    qr.add_data(payload)
    qr.make(fit=True)
    img = qr.make_image(fill_color="black", back_color="white")
    return img.resize((size, size)) if hasattr(img, "resize") else img


class ServerWindow:
    def __init__(self, server, on_profile=None, on_exit=None, tray_enabled: bool = False):
        import tkinter as tk
        from tkinter import ttk
        try:
            from PIL import Image, ImageTk  # noqa: F401
        except Exception:  # pragma: no cover
            pass

        self.server = server
        self.on_profile = on_profile
        self.on_exit = on_exit
        self.tray_enabled = tray_enabled
        self.tray = None
        self._closing = False
        self._log_count = -1
        self._fw_checked = False
        self._fw_worker = False
        self._tk = tk

        root = tk.Tk()
        self.root = root
        root.title("REMOTION — сервер")
        root.geometry("780x540")
        root.minsize(720, 500)
        bg = "#12161d"
        fg = "#e8eef7"
        accent = "#3d8bfd"
        root.configure(bg=bg)
        style = ttk.Style(root)
        try:
            style.theme_use("clam")
        except Exception:
            pass
        style.configure("TFrame", background=bg)
        style.configure("TLabel", background=bg, foreground=fg, font=("Segoe UI", 10))
        style.configure("Title.TLabel", font=("Segoe UI Semibold", 18))
        style.configure("Code.TLabel", font=("Consolas", 34, "bold"), foreground=accent)
        style.configure("TButton", font=("Segoe UI", 10), padding=6)
        style.configure("TCombobox", padding=4)

        top = ttk.Frame(root, padding=14)
        top.pack(fill="x")
        ttk.Label(top, text="REMOTION", style="Title.TLabel").pack(side="left")
        self.state_lbl = ttk.Label(top, text="● Сервер работает", foreground="#4ade80")
        self.state_lbl.pack(side="right")
        if tray_enabled:
            ttk.Label(top, text="   (закрытие окна сворачивает программу в трей)", foreground="#7d8da3",
                      font=("Segoe UI", 9)).pack(side="right")

        body = ttk.Frame(root, padding=(14, 0, 14, 8))
        body.pack(fill="both", expand=True)

        left = ttk.Frame(body)
        left.pack(side="left", fill="y")
        self.qr_label = ttk.Label(left, background="white")
        self.qr_label.pack(pady=(0, 8))
        self.code_lbl = ttk.Label(left, text="------", style="Code.TLabel")
        self.code_lbl.pack()
        self.ttl_lbl = ttk.Label(left, text="", foreground="#9fb0c7")
        self.ttl_lbl.pack(pady=(0, 6))
        ttk.Button(left, text="Обновить код", command=lambda: self.server.pairing.rotate()).pack(fill="x")
        self.fw_lbl = ttk.Label(left, text="Брандмауэр: проверка…", foreground="#9fb0c7", wraplength=230)
        self.fw_lbl.pack(anchor="w", pady=(10, 2))
        self.fw_btn = ttk.Button(left, text="Открыть порт в брандмауэре", command=self._request_firewall)
        self.fw_btn.pack(fill="x")

        right = ttk.Frame(body, padding=(16, 0, 0, 0))
        right.pack(side="left", fill="both", expand=True)
        self.addr_lbl = ttk.Label(right, text="", font=("Segoe UI Semibold", 12))
        self.addr_lbl.pack(anchor="w")
        ttk.Label(right, text="Отсканируйте QR-код в приложении или введите адрес и код вручную.",
                  foreground="#9fb0c7", wraplength=400, justify="left").pack(anchor="w", pady=(2, 10))

        prof_row = ttk.Frame(right)
        prof_row.pack(fill="x", pady=(0, 8))
        ttk.Label(prof_row, text="Профиль настроек:").pack(side="left")
        self.prof_var = tk.StringVar()
        self.prof_box = ttk.Combobox(prof_row, textvariable=self.prof_var, state="readonly", width=24)
        self.prof_box.pack(side="left", padx=8)
        self.apply_btn = ttk.Button(prof_row, text="Применить", command=self._apply_profile)
        self.apply_btn.pack(side="left")

        ttk.Label(right, text="Доверенные устройства").pack(anchor="w", pady=(6, 2))
        self.dev_list = tk.Listbox(right, height=6, bg="#1a2029", fg=fg, selectbackground=accent, relief="flat", highlightthickness=0)
        self.dev_list.pack(fill="both", expand=False)
        dev_btns = ttk.Frame(right)
        dev_btns.pack(fill="x", pady=(4, 8))
        ttk.Button(dev_btns, text="Отозвать доступ", command=self._kick).pack(side="left")

        ttk.Label(right, text="Журнал").pack(anchor="w", pady=(4, 2))
        self.log_box = tk.Text(right, height=9, bg="#0d1117", fg="#b8c7dc", relief="flat", font=("Consolas", 9), wrap="word")
        self.log_box.pack(fill="both", expand=True)

        root.protocol("WM_DELETE_WINDOW", self._on_close)

    # ---------------------------------------------------------- window ctrl
    def _on_close(self):
        if self.tray_enabled and self.tray is not None:
            self.hide()
            try:
                self.tray.notify("REMOTION продолжает работать",
                                 "Сервер свёрнут в трей. Нажмите на значок в трее, чтобы открыть окно или выйти.")
            except Exception:
                pass
        else:
            self.close(exit_app=True)

    def hide(self):
        try:
            self.root.withdraw()
        except Exception:
            pass

    def show(self):
        try:
            self.root.deiconify()
            self.root.lift()
            self.root.attributes("-topmost", True)
            self.root.after(300, lambda: self.root.attributes("-topmost", False))
            self.root.focus_force()
            self.refresh()
        except Exception:
            pass

    def request_show(self, *args):
        """Thread-safe (called from the tray thread)."""
        try:
            self.root.after(0, self.show)
        except Exception:
            pass

    def request_exit(self, *args):
        """Thread-safe (called from the tray thread)."""
        try:
            self.root.after(0, lambda: self.close(exit_app=True))
        except Exception:
            pass

    def close(self, exit_app: bool = True):
        if self._closing:
            return
        self._closing = True
        try:
            self.root.quit()
            self.root.destroy()
        except Exception:
            pass
        if exit_app and self.on_exit:
            try:
                self.on_exit()
            except Exception:
                pass

    def run(self):
        self.root.after(300, self.refresh)
        self.root.mainloop()

    # ------------------------------------------------------------ actions
    def _apply_profile(self):
        try:
            sel = self.prof_box.current()
            ids = list(self.server.cfg.data["profiles"].keys())
            if 0 <= sel < len(ids) and self.on_profile:
                self.on_profile(ids[sel])
        except Exception:
            pass

    def _set_fw_label(self, text: str, color: str = "#9fb0c7"):
        try:
            self.fw_lbl.configure(text=text, foreground=color)
        except Exception:
            pass

    def _check_firewall_async(self):
        if self._fw_checked or self._fw_worker:
            return
        self._fw_checked = True
        self._fw_worker = True

        def work():
            ok = firewall.rules_present(self.server.port, self.server.discovery_port)

            def done():
                self._fw_worker = False
                self._set_fw_label(
                    "Брандмауэр: порт открыт" if ok else "Брандмауэр: порт может быть закрыт",
                    "#4ade80" if ok else "#fbbf24",
                )

            try:
                self.root.after(0, done)
            except Exception:
                pass

        threading.Thread(target=work, name="remotion-fw-check", daemon=True).start()

    def _request_firewall(self):
        if self._fw_worker:
            return
        self._fw_worker = True
        self._set_fw_label("Брандмауэр: запрос прав…", "#9fb0c7")

        def work():
            ok = firewall.open_ports(self.server.port, self.server.discovery_port)
            try:
                self.server.log_line(
                    "info" if ok else "warn",
                    "Правило брандмауэра REMOTION создано" if ok
                    else "Не удалось создать правило брандмауэра (отменено UAC или нет прав)",
                )
            except Exception:
                pass

            def done():
                self._fw_worker = False
                self._set_fw_label(
                    "Брандмауэр: порт открыт" if ok else "Брандмауэр: порт закрыт",
                    "#4ade80" if ok else "#f87171",
                )

            try:
                self.root.after(0, done)
            except Exception:
                pass

        threading.Thread(target=work, name="remotion-fw-open", daemon=True).start()

    def _kick(self):
        try:
            trusted = self.server.cfg.trusted()
            sel = self.dev_list.curselection()
            if not sel or sel[0] >= len(trusted):
                return
            dev_id = trusted[sel[0]]["id"]
            if self.server.loop is not None:
                import asyncio
                asyncio.run_coroutine_threadsafe(self.server.kick_device(dev_id), self.server.loop)
        except Exception:
            pass

    # ------------------------------------------------------------ refresh
    def refresh(self):
        if self._closing:
            return
        try:
            self._refresh_once()
        except Exception as exc:  # keep UI alive
            try:
                self.state_lbl.configure(text=f"Ошибка UI: {exc}", foreground="#f87171")
            except Exception:
                pass
        try:
            self.root.after(500, self.refresh)
        except Exception:
            pass

    def _refresh_once(self):
        from PIL import ImageTk
        self._check_firewall_async()
        payload = self.server.qr_payload()
        try:
            img = qr_pil(payload, 250).convert("RGB")
            photo = ImageTk.PhotoImage(img)
            self.qr_label.configure(image=photo)
            self.qr_label.image = photo
        except Exception:
            pass
        code = self.server.pairing.code
        self.code_lbl.configure(text=code)
        self.ttl_lbl.configure(text=f"Код действует ещё {self.server.pairing.seconds_left} с")
        self.addr_lbl.configure(text=f"{self.server.pc_name()}  •  {self.server.ip}:{self.server.port}")
        try:
            self.root.title(f"REMOTION — сервер • код {code}")
        except Exception:
            pass
        ids = list(self.server.cfg.data["profiles"].keys())
        names = [f"{self.server.cfg.data['profiles'][i].get('name', i)} ({i})" for i in ids]
        if list(self.prof_box["values"]) != names:
            self.prof_box["values"] = names
        cur = self.server.profile_id()
        self.prof_var.set(names[ids.index(cur)] if cur in ids else names[0])
        trusted = self.server.cfg.trusted()
        self.dev_list.delete(0, "end")
        online = {c.device_id for c in self.server.clients if c.authenticated}
        for d in trusted:
            mark = "● онлайн" if d.get("id") in online else "○ офлайн"
            self.dev_list.insert("end", f"{d.get('name')} — {d.get('platform', '')} {d.get('model', '')} — {d.get('ip', '')} — {mark}")
        if self._log_count != len(self.server.logs):
            self._log_count = len(self.server.logs)
            self.log_box.delete("1.0", "end")
            for e in self.server.logs[-200:]:
                ts = time.strftime("%H:%M:%S", time.localtime(e["ts"] / 1000))
                self.log_box.insert("end", f"[{ts}] {e['msg']}\n")
            self.log_box.see("end")


def run_gui(server, on_stop=None, on_profile=None):
    """Standalone window mode (closing the window stops the server)."""
    win = ServerWindow(server, on_profile=on_profile, on_exit=on_stop, tray_enabled=False)
    win.run()