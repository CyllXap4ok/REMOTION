"""Windows Firewall helpers for REMOTION inbound ports.

The server needs inbound TCP (WebSocket) and UDP (LAN discovery) access.
Windows blocks both by default on a Public network, so the GUI can check the
rules and create them via a normal UAC prompt without requiring the whole
application to run as administrator.
"""

from __future__ import annotations

import base64
import subprocess
import sys

_CREATE_FLAGS = getattr(subprocess, "CREATE_NO_WINDOW", 0)


def _rule_name(proto: str) -> str:
    return f"REMOTION Server ({proto})"


def _hidden_kwargs() -> dict:
    if sys.platform == "win32":
        return {"creationflags": _CREATE_FLAGS}
    return {}


def _run(cmd: list[str], timeout: float = 10) -> subprocess.CompletedProcess | None:
    try:
        return subprocess.run(
            cmd,
            capture_output=True,
            text=True,
            errors="replace",
            timeout=timeout,
            **_hidden_kwargs(),
        )
    except Exception:
        return None


def _rule_exists(name: str) -> bool:
    if sys.platform != "win32":
        return False
    res = _run(["netsh", "advfirewall", "firewall", "show", "rule", f"name={name}"], timeout=6)
    return bool(res and res.returncode == 0)


def rules_present(port: int = 47801, discovery_port: int = 47800) -> bool:
    """True when both inbound port rules exist (contents are not re-validated)."""
    return _rule_exists(_rule_name("TCP")) and _rule_exists(_rule_name("UDP"))


def _script(port: int, discovery_port: int) -> str:
    return f"""
$ErrorActionPreference = 'Stop'
# Windows stores explicit Block rules when the user previously declined the
# firewall prompt; Block rules take precedence over Allow rules, so remove them.
Get-NetFirewallRule -Direction Inbound -Action Block -ErrorAction SilentlyContinue |
  Where-Object {{ $_.DisplayName -match '(?i)remotion[- ]server' }} |
  Remove-NetFirewallRule -ErrorAction SilentlyContinue
$rules = @(
  @{{ Name = '{_rule_name("TCP")}'; Proto = 'TCP'; Port = {int(port)} }},
  @{{ Name = '{_rule_name("UDP")}'; Proto = 'UDP'; Port = {int(discovery_port)} }}
)
foreach ($r in $rules) {{
  Get-NetFirewallRule -DisplayName $r.Name -ErrorAction SilentlyContinue | Remove-NetFirewallRule -ErrorAction SilentlyContinue
  New-NetFirewallRule -DisplayName $r.Name -Direction Inbound -Action Allow -Protocol $r.Proto -LocalPort $r.Port -Profile Any | Out-Null
}}
"""


def _ps_encoded(script: str) -> str:
    return base64.b64encode(script.encode("utf-16le")).decode("ascii")


def _run_ps(script: str, timeout: float = 15) -> subprocess.CompletedProcess | None:
    return _run(
        [
            "powershell.exe", "-NoProfile", "-NonInteractive", "-ExecutionPolicy", "Bypass",
            "-EncodedCommand", _ps_encoded(script),
        ],
        timeout=timeout,
    )


def open_ports(port: int = 47801, discovery_port: int = 47800) -> bool:
    """Allow inbound REMOTION ports. Tries directly, then asks for elevation via UAC."""
    if sys.platform != "win32":
        return False
    script = _script(port, discovery_port)
    # Works without a prompt if the process is already elevated.
    res = _run_ps(script)
    if res is not None and res.returncode == 0 and rules_present(port, discovery_port):
        return True
    # Ask Windows for administrator rights for the firewall change only.
    outer = (
        "Start-Process powershell.exe -Verb RunAs -Wait -WindowStyle Hidden "
        f"-ArgumentList '-NoProfile','-NonInteractive','-ExecutionPolicy','Bypass',"
        f"'-EncodedCommand','{_ps_encoded(script)}'"
    )
    _run(["powershell.exe", "-NoProfile", "-NonInteractive", "-Command", outer], timeout=90)
    return rules_present(port, discovery_port)
