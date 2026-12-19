"""REMOTION server entry point.

Usage:
    remotion_server.exe                 # окно + значок в трее (упакованный exe)
    remotion_server.exe --minimized     # сразу в трей, без окна (автозапуск)
    remotion_server.exe --tray          # окно + значок в трее
    remotion_server.exe --gui           # только окно: закрытие останавливает сервер
    remotion_server.py --console        # консоль: QR-код и код подключения в терминале
    remotion_server.py --data-dir DIR   # свой каталог данных (settings.json, сертификаты)
"""

from __future__ import annotations

import argparse
import asyncio
import logging
import os
import sys
import threading
import time

FROZEN = getattr(sys, "frozen", False)


def _prepare_streams():
    """In a windowed (no-console) exe sys.stdout/sys.stderr are None."""
    try:
        if sys.stdout is None or sys.stderr is None:
            devnull = open(os.devnull, "w", encoding="utf-8")
            if sys.stdout is None:
                sys.stdout = devnull
            if sys.stderr is None:
                sys.stderr = devnull
    except Exception:
        pass
    try:
        if sys.stdout and hasattr(sys.stdout, "reconfigure"):
            sys.stdout.reconfigure(encoding="utf-8", errors="replace")
        if sys.stderr and hasattr(sys.stderr, "reconfigure"):
            sys.stderr.reconfigure(encoding="utf-8", errors="replace")
    except Exception:
        pass


_prepare_streams()

if sys.platform != "win32":
    print("REMOTION server supports Windows only")
    sys.exit(1)

if not FROZEN:
    sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))

from remotion import __version__                      # noqa: E402
from remotion.server import RemotionServer            # noqa: E402


def print_ascii_qr(payload: str):
    try:
        import qrcode
        qr = qrcode.QRCode(border=1)
        qr.add_data(payload)
        qr.make(fit=True)
        m = qr.get_matrix()
        for row in m:
            print("  " + "".join("██" if c else "  " for c in row))
    except Exception as exc:
        print(f"  (QR недоступен: {exc})")


def console_mode(server: RemotionServer):
    print("=" * 66)
    print(f"  REMOTION server {__version__}")
    print("=" * 66)
    print(f"  ПК:            {server.pc_name()}")
    print(f"  Адрес сервера: wss://{server.ip}:{server.port}")
    print(f"  Профиль:       {server.profile().get('name')} ({server.profile_id()})")
    print(f"  Данные:        {server.cfg.data_dir}")
    print("-" * 66)
    last_code = None
    while True:
        code = server.pairing.code
        if code != last_code:
            last_code = code
            print("\n  Одноразовый код подключения (обновляется автоматически):")
            print(f"      >>>  {code}  <<<    действует {server.pairing.seconds_left} с")
            print(f"  QR: {server.qr_payload()}")
            print_ascii_qr(server.qr_payload())
            print("-" * 66)
        time.sleep(1)


def run_windowed(server, server_loop, stop_event, mode: str, show_window: bool = True):
    """Window / tray mode. Runs Tk mainloop in the main thread."""
    from remotion.gui import ServerWindow
    from remotion.tray import TrayController

    state = {"stopping": False}
    loop = server_loop

    def switch_profile(pid: str):
        try:
            if server.loop is not None:
                asyncio.run_coroutine_threadsafe(server.on_profile_changed(pid), server.loop)
        except Exception:
            pass

    def quit_app(*_args):
        if state["stopping"]:
            return
        state["stopping"] = True
        try:
            if server.loop is not None:
                server.loop.call_soon_threadsafe(server._stop.set)
        except Exception:
            pass
        try:
            window.request_exit()
        except Exception:
            pass

    tray_enabled = (mode == "tray")
    window = ServerWindow(server, on_profile=switch_profile, on_exit=quit_app, tray_enabled=tray_enabled)
    tray = None
    if tray_enabled:
        tray = TrayController(
            server,
            on_open=window.request_show,
            on_quit=quit_app,
            on_profile=switch_profile,
        )
        window.tray = tray
        started = tray.start()
        if started:
            server.log_line("info", "Значок в трее создан")
        else:
            server.log_line("warn", "Значок в трее недоступен — окно работает в обычном режиме")
    if not show_window:
        window.hide()
    try:
        window.run()          # blocks until the window is really closed (exit)
    except Exception as exc:
        try:
            server.log_line("error", f"Окно завершилось с ошибкой: {exc}")
        except Exception:
            pass
    # mainloop finished → stop server & tray
    state["stopping"] = True
    try:
        if server.loop is not None:
            server.loop.call_soon_threadsafe(server._stop.set)
    except Exception:
        pass
    if tray is not None:
        tray.stop()
    stop_event.wait(5)


def main():
    parser = argparse.ArgumentParser(description="REMOTION server for Windows")
    parser.add_argument("--data-dir", default=None, help="Каталог данных (settings.json, сертификаты)")
    parser.add_argument("--tray", action="store_true", help="Окно + значок в трее (закрытие окна сворачивает в трей)")
    parser.add_argument("--minimized", action="store_true", help="Сразу свернуть в трей (для автозапуска)")
    parser.add_argument("--gui", action="store_true", help="Только окно: закрытие останавливает сервер")
    parser.add_argument("--console", action="store_true", help="Только консоль (без окна)")
    parser.add_argument("--version", action="store_true")
    args = parser.parse_args()
    if args.version:
        print(__version__)
        return

    logging.basicConfig(level=logging.INFO, format="%(asctime)s %(levelname)s %(message)s", datefmt="%H:%M:%S")

    server = RemotionServer(args.data_dir)
    log_dir = server.cfg.data_dir / "logs"
    try:
        log_dir.mkdir(parents=True, exist_ok=True)
        fh = logging.FileHandler(log_dir / "remotion.log", encoding="utf-8")
        fh.setFormatter(logging.Formatter("%(asctime)s %(levelname)s %(message)s"))
        logging.getLogger("remotion").addHandler(fh)
        logging.getLogger("remotion").setLevel(logging.INFO)
    except Exception:
        pass

    loop = asyncio.new_event_loop()
    asyncio.set_event_loop(loop)
    stop_event = threading.Event()

    def run_loop():
        asyncio.set_event_loop(loop)
        try:
            loop.run_until_complete(server.run_forever())
        except Exception as exc:
            print(f"Сервер остановлен с ошибкой: {exc}", file=sys.stderr)
            try:
                server.log_line("error", f"Сервер остановлен с ошибкой: {exc}")
            except Exception:
                pass
        finally:
            stop_event.set()

    thread = threading.Thread(target=run_loop, name="remotion-asyncio", daemon=True)
    thread.start()
    for _ in range(120):
        if server.loop is not None and server._uws is not None:
            break
        if stop_event.is_set():
            print("Не удалось запустить сервер (порт занят?). Подробности в журнале.", file=sys.stderr)
            sys.exit(2)
        time.sleep(0.05)

    if args.console:
        mode = "console"
    elif args.gui:
        mode = "gui"
    elif args.tray or args.minimized:
        mode = "tray"
    else:
        mode = "tray" if FROZEN else "console"

    if mode == "console":
        try:
            console_mode(server)
        except KeyboardInterrupt:
            pass
        if server.loop is not None:
            server.loop.call_soon_threadsafe(server._stop.set)
        stop_event.wait(4)
        print("Сервер REMOTION остановлен.")
        return

    if mode == "gui":
        def on_stop():
            if server.loop is not None:
                server.loop.call_soon_threadsafe(server._stop.set)
            stop_event.wait(3)

        def on_profile(pid):
            if server.loop is not None:
                asyncio.run_coroutine_threadsafe(server.on_profile_changed(pid), server.loop)

        try:
            from remotion.gui import run_gui
            run_gui(server, on_stop=on_stop, on_profile=on_profile)
        except Exception as exc:
            print(f"GUI недоступен ({exc}), переключаюсь в консольный режим")
            try:
                console_mode(server)
            except KeyboardInterrupt:
                pass
        try:
            if server.loop is not None:
                server.loop.call_soon_threadsafe(server._stop.set)
        except Exception:
            pass
        stop_event.wait(4)
        return

    # tray mode
    try:
        run_windowed(server, loop, stop_event, "tray", show_window=not args.minimized)
    except Exception as exc:
        print(f"Не удалось запустить окно/трей ({exc}), переключаюсь в консольный режим", file=sys.stderr)
        try:
            server.log_line("error", f"Не удалось запустить окно/трей: {exc}")
        except Exception:
            pass
        try:
            console_mode(server)
        except KeyboardInterrupt:
            pass
        try:
            if server.loop is not None:
                server.loop.call_soon_threadsafe(server._stop.set)
        except Exception:
            pass
        stop_event.wait(4)


if __name__ == "__main__":
    main()