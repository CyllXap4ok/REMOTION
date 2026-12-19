"""End-to-end protocol smoke test: starts the server and talks to it over TLS WebSocket."""

from __future__ import annotations

import asyncio
import json
import os
import ssl
import sys
import tempfile
import time

sys.path.insert(0, os.path.dirname(os.path.dirname(os.path.abspath(__file__))))

import websockets
from remotion.server import RemotionServer


def make_ssl_ctx():
    ctx = ssl.create_default_context()
    ctx.check_hostname = False
    ctx.verify_mode = ssl.CERT_NONE
    return ctx


async def recv_until(ws, predicate, timeout=5.0):
    end = time.time() + timeout
    while time.time() < end:
        raw = await asyncio.wait_for(ws.recv(), timeout=max(0.1, end - time.time()))
        msg = json.loads(raw)
        if predicate(msg):
            return msg
    raise TimeoutError("message not received")


async def request(ws, payload, timeout=6.0):
    payload = dict(payload)
    payload["id"] = str(time.time_ns())
    await ws.send(json.dumps(payload))
    return await recv_until(ws, lambda m: m.get("type") == "ack" and m.get("id") == payload["id"], timeout)


async def main():
    data_dir = tempfile.mkdtemp(prefix="remotion_test_")
    server = RemotionServer(data_dir)
    server.cfg.update_profile({"network": {"port": 47901, "discovery_port": 47900}})
    task = asyncio.create_task(server.run_forever())
    for _ in range(100):
        if server._uws is not None:
            break
        await asyncio.sleep(0.05)
    assert server._uws is not None, "server did not start"
    url = "wss://127.0.0.1:47901"
    results = []

    def check(name, cond, detail=""):
        results.append((name, bool(cond), detail))
        print(("PASS " if cond else "FAIL ") + name + (f" -- {detail}" if detail and not cond else ""))

    device = {"id": "test-device-1", "name": "Test Phone", "model": "Test", "platform": "android"}
    async with websockets.connect(url, ssl=make_ssl_ctx(), max_size=8 * 1024 * 1024) as ws:
        await ws.send(json.dumps({"type": "hello", "protocol": 1, "device": device, "code": "000000"}))
        m = await recv_until(ws, lambda x: x.get("type") == "auth_error")
        check("wrong code rejected", "Неверный" in m.get("reason", "") or "попыток" in m.get("reason", ""), m.get("reason"))

        code = server.pairing.code
        await ws.send(json.dumps({"type": "hello", "protocol": 1, "device": device, "code": code}))
        welcome = await recv_until(ws, lambda x: x.get("type") == "welcome")
        token = welcome.get("token")
        check("pairing with one-time code", bool(token))
        check("welcome has permissions/limits", "permissions" in welcome and "limits" in welcome and "server_settings" in welcome)
        check("touchpad permitted in home profile", welcome["permissions"]["touchpad"] is True)
        check("code rotated after use", server.pairing.code != code)

        await ws.send(json.dumps({"type": "subscribe", "channels": ["monitoring", "media", "screen", "power"]}))
        st_mon = await recv_until(ws, lambda x: x.get("type") == "state.monitoring", 8)
        st_media = await recv_until(ws, lambda x: x.get("type") == "state.media", 8)
        st_screen = await recv_until(ws, lambda x: x.get("type") == "state.screen", 8)
        st_power = await recv_until(ws, lambda x: x.get("type") == "state.power", 8)
        d = st_mon["data"]
        check("monitoring state has cpu/ram/disks/net", all(k in d for k in ("cpu", "ram", "disks", "net", "temps")))
        check("monitoring flat metrics present", isinstance(d.get("flat"), dict) and "cpu_load" in d["flat"], str(d.get("flat"))[:120])
        check("media state structure", "playing" in st_media["data"] and "volume" in st_media["data"],
              str({k: st_media["data"].get(k) for k in ("title", "volume", "device")})[:150])
        scr = st_screen["data"]
        check("screen monitors detected", len(scr["monitors"]) >= 1, str(scr["monitors"])[:200])
        check("power state structure", "status" in st_power["data"] and "actions" in st_power["data"])

        r = await request(ws, {"type": "input.mouse", "action": "move", "dx": 1, "dy": 0})
        check("mouse move accepted", r["ok"], r.get("error", ""))
        r = await request(ws, {"type": "input.key", "action": "release"})
        check("input release accepted", r["ok"], r.get("error", ""))

        vol_before = st_media["data"].get("volume", 50)
        target = 33 if vol_before != 33 else 34
        r = await request(ws, {"type": "media.cmd", "cmd": "volume", "value": target})
        check("media volume set", r["ok"], r.get("error", ""))
        st = await recv_until(ws, lambda x: x.get("type") == "state.media" and x["data"].get("volume") == target, 5)
        check("media volume reflected", st["data"]["volume"] == target)
        await request(ws, {"type": "media.cmd", "cmd": "volume", "value": vol_before})
        r = await request(ws, {"type": "media.cmd", "cmd": "refresh"})
        check("media refresh", r["ok"])

        mon = scr["monitors"][0]
        if mon.get("supports_brightness"):
            orig = mon["brightness"]
            r = await request(ws, {"type": "screen.cmd", "cmd": "brightness", "monitor": mon["id"], "value": 25, "final": True})
            check("brightness set", r["ok"], r.get("error", ""))
            await recv_until(ws, lambda x: x.get("type") == "state.screen" and any(
                mm["id"] == mon["id"] and mm.get("brightness") == 25 for mm in x["data"]["monitors"]), 6)
            check("brightness reflected", True)
            r = await request(ws, {"type": "screen.cmd", "cmd": "brightness", "monitor": mon["id"], "value": orig, "final": True})
            check("brightness restored", r["ok"])
        else:
            check("brightness: no DDC monitor on this PC (skipped)", True)
        r = await request(ws, {"type": "screen.cmd", "cmd": "night_light", "value": True})
        gamma_unsupported = (not r["ok"]) and ("не разрешает" in r.get("error", ""))
        check("night light on (or graceful unsupported)", r["ok"] or gamma_unsupported, r.get("error", ""))
        if r["ok"]:
            r = await request(ws, {"type": "screen.cmd", "cmd": "night_warmth", "value": 3000})
            check("night warmth", r["ok"], r.get("error", ""))
            r = await request(ws, {"type": "screen.cmd", "cmd": "night_light", "value": False})
            check("night light off", r["ok"], r.get("error", ""))
        else:
            print("INFO night light not supported by Windows on this PC:", r.get("error", ""))

        await asyncio.sleep(1.2)
        await ws.send(json.dumps({"type": "monitoring.history", "id": "h1", "metrics": ["cpu_load", "ram_pct"], "seconds": 60}))
        hist = await recv_until(ws, lambda x: x.get("type") == "monitoring.history" and x.get("id") == "h1", 6)
        check("history has points", len(hist["metrics"].get("cpu_load", [])) >= 1, str(hist["metrics"])[:120])

        r = await request(ws, {"type": "gamepad", "action": "switch", "slot": 1, "profile": "xbox"})
        check("gamepad switch accepted", r["ok"], r.get("error", ""))
        r = await request(ws, {"type": "gamepad", "action": "state", "slot": 1, "profile": "xbox",
                               "s": {"b": ["a"], "a": {"lx": 10, "ly": -20, "rx": 0, "ry": 0, "lt": 0, "rt": 0}}})
        check("gamepad state accepted", r["ok"], r.get("error", ""))
        r = await request(ws, {"type": "gamepad", "action": "release", "slot": 1})
        check("gamepad release", r["ok"])

        at = int((time.time() + 3600) * 1000)
        r = await request(ws, {"type": "power.cmd", "cmd": "schedule", "action": "shutdown", "at": at})
        check("schedule shutdown accepted", r["ok"], r.get("error", ""))
        st = await recv_until(ws, lambda x: x.get("type") == "state.power" and x["data"].get("schedule"), 5)
        sched = st["data"]["schedule"]
        check("schedule visible in state", bool(sched) and sched["action"] == "shutdown" and sched["remaining"] > 3000, str(sched))
        r = await request(ws, {"type": "power.cmd", "cmd": "cancel"})
        check("cancel schedule", r["ok"], r.get("error", ""))
        st = await recv_until(ws, lambda x: x.get("type") == "state.power" and not x["data"].get("schedule"), 5)
        check("schedule cleared", st["data"]["schedule"] is None)
        r = await request(ws, {"type": "power.cmd", "cmd": "schedule", "action": "sleep", "in_min": 0.1})
        check("schedule below min delay rejected", not r["ok"], r.get("error", ""))

        await ws.send(json.dumps({"type": "sync.set", "data": {"monitoring": {"tile_params": ["cpu_load", "ram_pct"]}}}))
        synced = await recv_until(ws, lambda x: x.get("type") == "synced", 4)
        check("device sync stored", synced["synced"]["monitoring"]["tile_params"] == ["cpu_load", "ram_pct"])

        prof_id = server.profile_id()
        await server.on_profile_changed("work")
        msg = await recv_until(ws, lambda x: x.get("type") == "settings" and x["profile"]["id"] == "work", 5)
        check("profile switched to work", msg["permissions"]["gamepad"] is False or msg["permissions"]["power"]["enabled"] is False)
        r = await request(ws, {"type": "power.cmd", "cmd": "lock"})
        check("power denied in work profile", (not r["ok"]) and "запрещено" in r.get("error", "").lower(), r.get("error", ""))
        await server.on_profile_changed(prof_id)
        await recv_until(ws, lambda x: x.get("type") == "settings" and x["profile"]["id"] == prof_id, 5)

    async with websockets.connect(url, ssl=make_ssl_ctx()) as ws2:
        await ws2.send(json.dumps({"type": "hello", "protocol": 1, "device": device, "token": token}))
        w2 = await recv_until(ws2, lambda x: x.get("type") == "welcome")
        check("reconnect by trusted token", w2["type"] == "welcome")
    async with websockets.connect(url, ssl=make_ssl_ctx()) as ws3:
        await ws3.send(json.dumps({"type": "hello", "protocol": 1, "device": device, "token": "bad"}))
        await recv_until(ws3, lambda x: x.get("type") == "auth_error")
        check("bad token rejected", True)

    await server.stop()
    task.cancel()
    failed = [r for r in results if not r[1]]
    print(f"\n{len(results) - len(failed)}/{len(results)} checks passed")
    if failed:
        print("FAILED:", [f[0] for f in failed])
        sys.exit(1)


if __name__ == "__main__":
    asyncio.run(main())