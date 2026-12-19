"""PC telemetry collection with in-memory history."""

from __future__ import annotations

import collections
import json
import math
import os
import platform
import re
import socket
import subprocess
import sys
import threading
import time
from pathlib import Path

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
        self._sensor_proc = None
        self._sensor_thread = None
        self._sensor_latest = None
        self._sensor_latest_ts = 0.0
        self._sensor_started_at = 0.0
        self._sensor_lock = threading.Lock()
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

    # -------------------------------------------------- LibreHardwareMonitor
    @staticmethod
    def _sensor_helper_path() -> Path:
        if getattr(sys, "frozen", False):
            base = Path(getattr(sys, "_MEIPASS", Path(sys.executable).parent)) / "remotion" / "sensors"
        else:
            base = Path(__file__).resolve().parent.parent / "sensors"
        return base / "SensorHelper.exe"

    def _ensure_sensor_helper(self):
        with self._sensor_lock:
            proc = self._sensor_proc
            if proc is not None and proc.poll() is None:
                return
            now = time.time()
            if proc is not None and now - self._sensor_started_at < 15.0:
                return
            exe = self._sensor_helper_path()
            if not exe.exists():
                return
            try:
                flags = 0x08000000 if sys.platform == "win32" else 0  # CREATE_NO_WINDOW
                proc = subprocess.Popen(
                    [str(exe)],
                    stdin=subprocess.PIPE,
                    stdout=subprocess.PIPE,
                    stderr=subprocess.DEVNULL,
                    text=True,
                    encoding="utf-8",
                    errors="replace",
                    bufsize=1,
                    creationflags=flags,
                )
            except Exception:
                return
            self._sensor_proc = proc
            self._sensor_started_at = now

        def reader(p=proc):
            try:
                for line in p.stdout:
                    line = line.strip()
                    if not line:
                        continue
                    try:
                        data = json.loads(line)
                    except Exception:
                        continue
                    with self._sensor_lock:
                        self._sensor_latest = data
                        self._sensor_latest_ts = time.time()
            except Exception:
                pass

        self._sensor_thread = threading.Thread(
            target=reader, name="remotion-sensors", daemon=True
        )
        self._sensor_thread.start()

    def _sensor_hardware(self) -> list[dict]:
        self._ensure_sensor_helper()
        with self._sensor_lock:
            data = self._sensor_latest
            ts = self._sensor_latest_ts
        if not isinstance(data, dict) or time.time() - ts > 5.0:
            return []
        hws = data.get("hardware")
        if not isinstance(hws, list):
            return []
        return [h for h in hws if isinstance(h, dict)]

    def close(self):
        with self._sensor_lock:
            proc = self._sensor_proc
            self._sensor_proc = None
        if proc is not None:
            try:
                if proc.stdin:
                    proc.stdin.close()
            except Exception:
                pass
            try:
                proc.terminate()
            except Exception:
                pass

    @staticmethod
    def _sensor_value(sensors: list[dict], stype: str, *names: str, contains: str | None = None):
        lowered = [n.lower() for n in names]
        for s in sensors:
            if s.get("type") != stype:
                continue
            v = s.get("value")
            if not isinstance(v, (int, float)):
                continue
            name = str(s.get("name") or "").lower()
            if name in lowered:
                return float(v)
        if contains is not None:
            for s in sensors:
                if s.get("type") != stype:
                    continue
                v = s.get("value")
                if isinstance(v, (int, float)) and contains in str(s.get("name") or "").lower():
                    return float(v)
        return None

    def _lhm_gpus(self, hws: list[dict]) -> list[dict]:
        gpus = []
        for hw in hws:
            htype = str(hw.get("type") or "")
            if not htype.startswith("Gpu"):
                continue
            sensors = [s for s in (hw.get("sensors") or []) if isinstance(s, dict)]
            if not sensors:
                continue
            load = self._sensor_value(sensors, "Load", "GPU Core")
            if load is None:
                d3d = [
                    float(s["value"]) for s in sensors
                    if s.get("type") == "Load" and "d3d" in str(s.get("name") or "").lower()
                    and isinstance(s.get("value"), (int, float))
                ]
                load = max(d3d) if d3d else None
            mem_used = self._sensor_value(sensors, "SmallData", "GPU Memory Used", "D3D Dedicated Memory Used")
            mem_total = self._sensor_value(sensors, "SmallData", "GPU Memory Total", "D3D Dedicated Memory Total")
            mem_load = self._sensor_value(sensors, "Load", "GPU Memory")
            if mem_used is None and mem_total is not None and mem_load is not None:
                mem_used = round(mem_total * mem_load / 100.0, 1)
            temp = self._sensor_value(sensors, "Temperature", "GPU Core")
            if temp is None:
                temps = [
                    float(s["value"]) for s in sensors
                    if s.get("type") == "Temperature" and isinstance(s.get("value"), (int, float))
                ]
                temp = temps[0] if temps else None
            core_freq = self._sensor_value(sensors, "Clock", "GPU Core")
            mem_freq = self._sensor_value(sensors, "Clock", "GPU Memory")
            fan = self._sensor_value(sensors, "Control", "GPU Fan")
            if fan is None:
                raw_fan = self._sensor_value(sensors, "Fan", "GPU Fan", contains="fan")
                if raw_fan is not None and 0 <= raw_fan <= 100:
                    fan = raw_fan
            power = self._sensor_value(sensors, "Power", "GPU Package", "GPU Power", contains="package")
            if power is None:
                power = self._sensor_value(sensors, "Power", "GPU Core", contains="gpu")
            gpus.append({
                "name": str(hw.get("name") or "GPU"),
                "load": round(load, 1) if load is not None else None,
                "mem_used": round(mem_used, 1) if mem_used is not None else None,
                "mem_total": round(mem_total, 1) if mem_total is not None else None,
                "temp": round(temp, 1) if temp is not None else None,
                "core_freq": round(core_freq) if core_freq is not None else None,
                "mem_freq": round(mem_freq) if mem_freq is not None else None,
                "fan": round(fan) if fan is not None else None,
                "power": round(power, 1) if power is not None else None,
                "mem_load": round(mem_load, 1) if mem_load is not None else None,
                "na": False,
            })
        return gpus

    def _lhm_cpu_temp(self, hws: list[dict]) -> float | None:
        values = []
        preferred = None
        for hw in hws:
            if str(hw.get("type") or "") != "Cpu":
                continue
            for s in hw.get("sensors") or []:
                if not isinstance(s, dict) or s.get("type") != "Temperature":
                    continue
                v = s.get("value")
                if not (isinstance(v, (int, float)) and 0 < v < 150):
                    continue
                values.append(float(v))
                name = str(s.get("name") or "").lower()
                if "tctl" in name or "tdie" in name or "package" in name:
                    preferred = float(v)
                    break
        if preferred is not None:
            return preferred
        return max(values) if values else None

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
                        "mem_total": round(abs(g.AdapterRAM or 0) / 1024 ** 3, 1) if g.AdapterRAM else None,
                        "temp": None, "core_freq": None, "mem_freq": None,
                        "fan": None, "power": None, "mem_load": None, "na": True,
                    })
        except Exception:
            pass
        return gpus

    def _gpu(self, hws: list[dict] | None = None) -> list[dict]:
        # LibreHardwareMonitor covers AMD/Intel/NVIDIA sensors without vendor tools.
        gpus = self._lhm_gpus(hws or [])
        if gpus:
            return gpus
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
            hws = self._sensor_hardware()

            # CPU
            pcpu = psutil.cpu_percent(interval=None, percpu=True)
            overall = round(sum(pcpu) / len(pcpu), 1) if pcpu else 0.0
            try:
                freq = psutil.cpu_freq()
                cur_freq = round(freq.current) if freq else None
                max_freq = round(freq.max) if freq else None
            except Exception:
                cur_freq, max_freq = None, None
            lhm_cpu_temp = self._lhm_cpu_temp(hws)
            temps = self._collect_wmi_temps() if lhm_cpu_temp is None else []
            cpu_temp = lhm_cpu_temp if lhm_cpu_temp is not None else (temps[0]["value"] if temps else None)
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
            gpus = self._gpu(hws) if blocks.get("gpu", True) else []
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
            temp_list: list[dict] = []

            def add_temp(name: str, value, warn: float = 80, hot: float = 95):
                v = round(float(value), 1) if isinstance(value, (int, float)) else None
                temp_list.append({"name": name, "value": v, "unit": "°C",
                                  "status": self._temp_status(v, warn, hot)})

            add_temp("Процессор (пакет)", cpu_temp, 80, 95)
            gpu_temps_added = False
            for hw in hws:
                if not str(hw.get("type") or "").startswith("Gpu"):
                    continue
                for s in hw.get("sensors") or []:
                    if not isinstance(s, dict) or s.get("type") != "Temperature":
                        continue
                    v = s.get("value")
                    if not isinstance(v, (int, float)) or v <= 0:
                        continue
                    label = f"Видеокарта {hw.get('name', '')}"
                    sensor_name = str(s.get("name") or "")
                    if sensor_name.lower() != "gpu core":
                        label = f"{label} · {sensor_name}"
                    add_temp(label, v, 80, 90)
                    gpu_temps_added = True
            if not gpu_temps_added:
                for g in gpus:
                    add_temp(f"Видеокарта {g['name']}", g.get("temp"), 80, 90)
            other_hw_temp = False
            for hw in hws:
                htype = str(hw.get("type") or "")
                if htype == "Cpu" or htype.startswith("Gpu"):
                    continue
                for s in hw.get("sensors") or []:
                    if not isinstance(s, dict) or s.get("type") != "Temperature":
                        continue
                    v = s.get("value")
                    if not isinstance(v, (int, float)) or v <= 0:
                        continue
                    sensor_name = str(s.get("name") or hw.get("name") or "Датчик")
                    low_name = sensor_name.lower()
                    if "warning" in low_name or "critical" in low_name:
                        continue
                    add_temp(f"{hw.get('name', '')} · {sensor_name}".strip(" ·"), v, 80, 95)
                    other_hw_temp = True
            for t in temps[1:]:
                add_temp(str(t.get("name") or "Термозона"), t.get("value"), 80, 95)
            if not other_hw_temp:
                add_temp("Материнская плата", None)
            storage_temp_added = any(
                str(hw.get("type") or "") == "Storage" and any(
                    isinstance(s, dict) and s.get("type") == "Temperature"
                    and isinstance(s.get("value"), (int, float)) and s.get("value") > 0
                    for s in (hw.get("sensors") or [])
                )
                for hw in hws
            )
            if not storage_temp_added:
                for d in disks:
                    add_temp(f"Накопитель {d['mount']}", None)
            out["temps"] = temp_list if blocks.get("temps", True) else []

            fans: list[dict] = []
            for hw in hws:
                for s in hw.get("sensors") or []:
                    if not isinstance(s, dict) or s.get("type") != "Fan":
                        continue
                    v = s.get("value")
                    if not isinstance(v, (int, float)):
                        continue
                    sensor_name = str(s.get("name") or "Вентилятор")
                    if sensor_name.lower().startswith("fan"):
                        sensor_name = sensor_name.replace("Fan", "Вентилятор", 1)
                    elif sensor_name.lower().startswith("gpu fan"):
                        sensor_name = sensor_name.replace("GPU Fan", "Вентилятор GPU", 1)
                    hw_name = str(hw.get("name") or "")
                    label = f"{sensor_name} ({hw_name})" if hw_name and hw_name.lower() not in sensor_name.lower() else sensor_name
                    fans.append({"name": label, "rpm": f"{int(round(v))} об/мин"})
            if not fans:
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