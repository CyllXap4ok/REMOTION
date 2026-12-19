"""PC telemetry collection with in-memory history."""

from __future__ import annotations

import collections
import math
import os
import platform
import re
import socket
import subprocess
import threading
import time

import psutil

# NOTE: ``wmi`` (win32com) is imported lazily inside the worker thread.  Importing
# it on the main/asyncio thread initialises COM there and breaks WinRT album-art
# reads later (they hang).  See features/media_ctrl.py for the same pattern.


def _run(cmd, timeout=3.0) -> str:
    try:
        flags = 0x08000000  # CREATE_NO_WINDOW
        out = subprocess.run(cmd, capture_output=True, timeout=timeout, creationflags=flags)
        return out.stdout.decode("cp866", errors="replace") if out.stdout else ""
    except Exception:
        try:
            out = subprocess.run(cmd, capture_output=True, timeout=timeout)
            return out.stdout.decode("utf-8", errors="replace")
        except Exception:
            return ""


class MonitoringCollector:
    def __init__(self, settings_provider, interval_getter=None):
        self._settings = settings_provider
        self._interval_getter = interval_getter or (lambda: float(self._settings().get("monitoring", {}).get("interval", 1.0)))
        self._lock = threading.RLock()
        self._history: dict[str, collections.deque] = {}
        self._last_disk = None
        self._last_net = None
        self._last_ts = None
        self._last_gpu = None
        self._last_gpu_ts = 0.0
        self._nv = self._find_nvidia_smi()
        self._gpu_info_cache = None
        self._ping_cache = {"ts": 0.0, "ms": None, "target": ""}
        self._cpu_name = self._read_cpu_name()
        self._uptime_base = None
        psutil.cpu_percent(interval=None, percpu=True)  # prime
        # NOTE: WMI (COM) must never be touched on the main/asyncio thread:
        # it breaks WinRT async calls (album art) in the same process.  All WMI
        # usage happens lazily inside collect(), which runs in a worker thread.

    # ------------------------------------------------------------ static
    @staticmethod
    def _find_nvidia_smi() -> str | None:
        for p in [r"C:\Windows\System32\nvidia-smi.exe"]:
            if os.path.exists(p):
                return p
        return None

    @staticmethod
    def _read_cpu_name() -> str:
        try:
            import winreg
            with winreg.OpenKey(winreg.HKEY_LOCAL_MACHINE, r"HARDWARE\DESCRIPTION\System\CentralProcessor\0") as k:
                return str(winreg.QueryValueEx(k, "ProcessorNameString")[0]).strip()
        except Exception:
            return platform.processor() or "CPU"

    def _wmi(self):
        try:
            import wmi as _wmi
            return _wmi.WMI()
        except Exception:
            return None

    def _collect_wmi_temps(self) -> list[dict]:
        temps = []
        try:
            c = self._wmi()
            if c:
                for t in c.MSAcpi_ThermalZoneTemperature():
                    val = (t.CurrentTemperature / 10.0) - 273.15
                    temps.append({"name": t.InstanceName or "Термозона", "value": round(val, 1)})
        except Exception:
            pass
        return temps

    # ------------------------------------------------------------- gpu
    def _nvidia_smi(self) -> list[dict]:
        if not self._nv:
            return []
        query = "name,utilization.gpu,memory.used,memory.total,temperature.gpu,clocks.current.graphics,clocks.current.memory,fan.speed,power.draw,utilization.memory"
        out = _run([self._nv, f"--query-gpu={query}", "--format=csv,noheader,nounits"], timeout=2.5)
        gpus = []
        for line in out.strip().splitlines():
            parts = [p.strip() for p in line.split(",")]
            if len(parts) < 10:
                continue

            def num(x, default=None):
                try:
                    v = float(x)
                    return v if not math.isnan(v) else default
                except Exception:
                    return default

            gpus.append({
                "name": parts[0], "load": num(parts[1]), "mem_used": num(parts[2]),
                "mem_total": num(parts[3]), "temp": num(parts[4]), "core_freq": num(parts[5]),
                "mem_freq": num(parts[6]), "fan": num(parts[7]), "power": num(parts[8]),
                "mem_load": num(parts[9]), "na": False,
            })
        return gpus

    def _gpu_wmi(self) -> list[dict]:
        gpus = []
        try:
            c = self._wmi()
            if c:
                for g in c.Win32_VideoController():
                    gpus.append({
                        "name": g.Name,
                        "load": None, "mem_used": None,
                        "mem_total": round((g.AdapterRAM or 0) / 1024 ** 3, 1) if g.AdapterRAM else None,
                        "temp": None, "core_freq": None, "mem_freq": None,
                        "fan": None, "power": None, "mem_load": None, "na": False,
                    })
        except Exception:
            pass
        return gpus

    def _gpu(self) -> list[dict]:
        now = time.time()
        if self._last_gpu is not None and now - self._last_gpu_ts < 1.5:
            return self._last_gpu
        gpus = self._nvidia_smi()
        if not gpus:
            if self._gpu_info_cache is None:
                self._gpu_info_cache = self._gpu_wmi()
            gpus = self._gpu_info_cache or []
        self._last_gpu, self._last_gpu_ts = gpus, now
        return gpus

    # ----------------------------------------------------------- network
    def _net_adapter(self) -> dict:
        info = {"name": "", "type": "", "ip": ""}
        try:
            s = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
            try:
                s.connect(("10.255.255.255", 1))
                ip = s.getsockname()[0]
            finally:
                s.close()
            info["ip"] = ip
            addrs = psutil.net_if_addrs()
            for name, lst in addrs.items():
                for a in lst:
                    if a.family == socket.AF_INET and a.address == ip:
                        info["name"] = name
            low = (info["name"] or "").lower()
            wifi_keys = ("wi-fi", "wifi", "wlan", "беспровод", "wireless")
            info["type"] = "Wi-Fi" if any(k in low for k in wifi_keys) else "Ethernet"
        except Exception:
            pass
        return info

    def _ping_target(self) -> str:
        cfg = self._settings().get("monitoring", {})
        t = cfg.get("ping_target", "gateway")
        if t == "gateway":
            try:
                out = _run(["route", "print", "0.0.0.0"], timeout=2)
                for line in out.splitlines():
                    cols = line.split()
                    if len(cols) >= 3 and cols[0] == "0.0.0.0":
                        return cols[2]
            except Exception:
                pass
            return "8.8.8.8"
        if t in ("8.8.8.8", "1.1.1.1"):
            return t
        return cfg.get("ping_custom") or "8.8.8.8"

    def _ping(self) -> tuple[float | None, str]:
        now = time.time()
        if now - self._ping_cache["ts"] < 5.0:
            return self._ping_cache["ms"], self._ping_cache["target"]
        target = self._ping_target()
        ms = None
        try:
            out = _run(["ping", "-n", "1", "-w", "1000", target], timeout=2.5)
            m = re.search(r"(?:[=<]\s*)(\d+)\s*(?:мс|ms)", out)
            if m:
                ms = float(m.group(1))
        except Exception:
            pass
        self._ping_cache = {"ts": now, "ms": ms, "target": target}
        return ms, target

    # ----------------------------------------------------------- collect
    def collect(self) -> dict:
        with self._lock:
            now = time.time()
            dt = (now - self._last_ts) if self._last_ts else 0.0
            self._last_ts = now
            cfg = self._settings().get("monitoring", {})
            blocks = cfg.get("blocks", {})
            out: dict = {"ts": int(now * 1000), "host": socket.gethostname(),
                         "os": f"{platform.system()} {platform.release()} ({platform.version()})",
                         "uptime": int(time.time() - psutil.boot_time()), "blocks": blocks,
                         "flat": {}}
            flat: dict[str, float] = {}

            # CPU
            pcpu = psutil.cpu_percent(interval=None, percpu=True)
            overall = round(sum(pcpu) / len(pcpu), 1) if pcpu else 0.0
            try:
                freq = psutil.cpu_freq()
                cur_freq = round(freq.current) if freq else None
                max_freq = round(freq.max) if freq else None
            except Exception:
                cur_freq, max_freq = None, None
            temps = self._collect_wmi_temps()
            cpu_temp = temps[0]["value"] if temps else None
            out["cpu"] = {
                "load": overall, "cores": [round(x, 1) for x in pcpu],
                "freq": cur_freq, "freq_max": max_freq, "temp": cpu_temp,
                "model": self._cpu_name, "count": len(pcpu), "temp_na": cpu_temp is None,
            }
            flat["cpu_load"] = overall
            if cpu_temp is not None:
                flat["cpu_temp"] = cpu_temp
            if cur_freq:
                flat["cpu_freq"] = float(cur_freq)

            # RAM
            vm = psutil.virtual_memory()
            out["ram"] = {
                "used": round(vm.used / 1024 ** 3, 2), "total": round(vm.total / 1024 ** 3, 2),
                "percent": round(vm.percent, 1), "available": round(vm.available / 1024 ** 3, 2),
            }
            flat["ram_pct"] = round(vm.percent, 1)
            flat["ram_used"] = out["ram"]["used"]

            # GPU
            gpus = self._gpu() if blocks.get("gpu", True) else []
            out["gpu"] = gpus
            if gpus:
                g = gpus[0]
                if g.get("load") is not None:
                    flat["gpu_load"] = g["load"]
                if g.get("temp") is not None:
                    flat["gpu_temp"] = g["temp"]
                if g.get("mem_used") is not None:
                    flat["gpu_mem"] = g["mem_used"]
                if g.get("power") is not None:
                    flat["gpu_power"] = g["power"]

            # Disks
            disks = []
            try:
                io = psutil.disk_io_counters()
                r_speed = w_speed = None
                if io and self._last_disk and dt > 0:
                    r_speed = max(0.0, (io.read_bytes - self._last_disk.read_bytes) / dt / 1024 ** 2)
                    w_speed = max(0.0, (io.write_bytes - self._last_disk.write_bytes) / dt / 1024 ** 2)
                self._last_disk = io
                out["disk_io"] = {"read": round(r_speed, 2) if r_speed is not None else None,
                                  "write": round(w_speed, 2) if w_speed is not None else None,
                                  "active": round(io.read_count and 0 or 0) if io else None}
                if r_speed is not None:
                    flat["disk_read"] = round(r_speed, 2)
                    flat["disk_write"] = round(w_speed, 2)
                for p in psutil.disk_partitions(all=False):
                    if "cdrom" in p.opts or p.fstype == "":
                        continue
                    try:
                        u = psutil.disk_usage(p.mountpoint)
                        disks.append({
                            "mount": p.mountpoint.rstrip("\\") or p.mountpoint, "label": p.fstype,
                            "total": round(u.total / 1024 ** 3, 1), "used": round(u.used / 1024 ** 3, 1),
                            "free": round(u.free / 1024 ** 3, 1), "percent": round(u.percent, 1),
                            "temp": None,
                        })
                    except Exception:
                        continue
            except Exception:
                out["disk_io"] = {"read": None, "write": None, "active": None}
            out["disks"] = disks
            if disks:
                flat["disk_max_pct"] = max(d["percent"] for d in disks)
                flat["disk_free_min"] = min(round(100 - d["percent"], 1) for d in disks)

            # Network
            try:
                nio = psutil.net_io_counters()
                up = down = 0.0
                if nio and self._last_net and dt > 0:
                    up = max(0.0, (nio.bytes_sent - self._last_net.bytes_sent) / dt / 1024)
                    down = max(0.0, (nio.bytes_recv - self._last_net.bytes_recv) / dt / 1024)
                self._last_net = nio
                adapter = self._net_adapter()
                ping_ms, ping_target = self._ping()
                out["net"] = {
                    "up": round(up, 1), "down": round(down, 1), "adapter": adapter["name"],
                    "type": adapter["type"], "ip": adapter["ip"], "ping": ping_ms, "ping_target": ping_target,
                }
                flat["net_up"] = round(up, 1)
                flat["net_down"] = round(down, 1)
                if ping_ms is not None:
                    flat["ping"] = ping_ms
            except Exception:
                out["net"] = {"up": 0, "down": 0, "adapter": "", "type": "", "ip": "", "ping": None, "ping_target": ""}

            # Temperatures / fans
            temp_list = [{"name": "Процессор (пакет)", "value": cpu_temp, "unit": "°C", "status": self._temp_status(cpu_temp, 80, 95)}]
            for g in gpus:
                temp_list.append({"name": f"Видеокарта {g['name']}", "value": g.get("temp"), "unit": "°C",
                                  "status": self._temp_status(g.get("temp"), 80, 90)})
            for t in temps[1:]:
                temp_list.append({"name": t["name"], "value": t["value"], "unit": "°C",
                                  "status": self._temp_status(t["value"], 80, 95)})
            temp_list.append({"name": "Материнская плата", "value": None, "unit": "°C", "status": "na"})
            for d in disks:
                temp_list.append({"name": f"Накопитель {d['mount']}", "value": None, "unit": "°C", "status": "na"})
            out["temps"] = temp_list if blocks.get("temps", True) else []
            fans = [{"name": "Вентилятор ЦП", "rpm": None}, {"name": "Вентилятор корпуса", "rpm": None}]
            if gpus and gpus[0].get("fan") is not None:
                fans[0]["rpm"] = f"{int(gpus[0]['fan'])} %"
            out["fans"] = fans if blocks.get("fans", True) else []

            # history
            hist = cfg.get("history_minutes", 60)
            window = max(60, int(hist)) * 60
            for k, v in flat.items():
                dq = self._history.setdefault(k, collections.deque(maxlen=7200))
                dq.append((now, v))
            for k, dq in self._history.items():
                while dq and dq[0][0] < now - window:
                    dq.popleft()
            out["flat"] = flat
            return out

    @staticmethod
    def _temp_status(v, warn, hot):
        if v is None:
            return "na"
        if v >= hot:
            return "hot"
        if v >= warn:
            return "warm"
        return "ok"

    # ------------------------------------------------------------ history
    def history(self, metrics: list[str] | None = None, seconds: int = 3600, max_points: int = 400) -> dict:
        with self._lock:
            now = time.time()
            start = now - max(10, min(3600, int(seconds)))
            out = {}
            keys = metrics or list(self._history.keys())
            for k in keys:
                dq = self._history.get(k)
                if not dq:
                    out[k] = []
                    continue
                pts = [(t, v) for (t, v) in dq if t >= start]
                if len(pts) > max_points:
                    step = len(pts) / max_points
                    pts = [pts[int(i * step)] for i in range(max_points)]
                out[k] = [[round(t, 1), v] for t, v in pts]
            return {"metrics": out, "seconds": seconds, "ts": int(now * 1000)}