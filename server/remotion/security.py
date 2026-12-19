"""TLS certificate generation and one-time pairing code management."""

from __future__ import annotations

import datetime as _dt
import ipaddress
import secrets
import socket
import threading
import time
from pathlib import Path


def _default_route_ip() -> str | None:
    """IP of the interface Windows uses for the default route, if any."""
    try:
        s = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
        try:
            # connect() on UDP does not send packets; it only selects a route.
            s.connect(("10.255.255.255", 1))
            ip = s.getsockname()[0]
            if ip and not ip.startswith("127.") and not ip.startswith("169.254."):
                return ip
        finally:
            s.close()
    except OSError:
        pass
    return None


def local_ipv4_addresses() -> list[str]:
    ips = {"127.0.0.1"}
    try:
        host = socket.gethostname()
        for info in socket.getaddrinfo(host, None, socket.AF_INET):
            ips.add(info[4][0])
    except OSError:
        pass
    default = _default_route_ip()
    if default:
        ips.add(default)
    return sorted(i for i in ips if not i.startswith("169.254."))


def primary_ip() -> str:
    """Prefer the LAN interface used by the default route over VPN/virtual adapters."""
    default = _default_route_ip()
    if default:
        return default
    for ip in local_ipv4_addresses():
        if ip.startswith("127."):
            continue
        return ip
    return "127.0.0.1"


def ensure_cert(data_dir: Path, force: bool = False) -> tuple[Path, Path]:
    """Create a self-signed TLS certificate (with IP SANs) if it is missing."""
    data_dir.mkdir(parents=True, exist_ok=True)
    cert_path = data_dir / "cert.pem"
    key_path = data_dir / "key.pem"
    if cert_path.exists() and key_path.exists() and not force:
        return cert_path, key_path
    from cryptography import x509
    from cryptography.hazmat.primitives import hashes, serialization
    from cryptography.hazmat.primitives.asymmetric import rsa
    from cryptography.x509.oid import NameOID

    key = rsa.generate_private_key(public_exponent=65537, key_size=2048)
    subject = issuer = x509.Name([
        x509.NameAttribute(NameOID.COMMON_NAME, "REMOTION Server"),
        x509.NameAttribute(NameOID.ORGANIZATION_NAME, "REMOTION"),
    ])
    sans: list[x509.GeneralName] = [x509.DNSName("localhost"), x509.DNSName(socket.gethostname())]
    for ip in local_ipv4_addresses():
        try:
            sans.append(x509.IPAddress(ipaddress.ip_address(ip)))
        except ValueError:
            pass
    now = _dt.datetime.now(_dt.timezone.utc)
    cert = (
        x509.CertificateBuilder()
        .subject_name(subject)
        .issuer_name(issuer)
        .public_key(key.public_key())
        .serial_number(x509.random_serial_number())
        .not_valid_before(now - _dt.timedelta(days=1))
        .not_valid_after(now + _dt.timedelta(days=3650))
        .add_extension(x509.SubjectAlternativeName(sans), critical=False)
        .add_extension(x509.BasicConstraints(ca=False, path_length=None), critical=True)
        .sign(key, hashes.SHA256())
    )
    key_path.write_bytes(key.private_bytes(
        serialization.Encoding.PEM,
        serialization.PrivateFormat.TraditionalOpenSSL,
        serialization.NoEncryption(),
    ))
    cert_path.write_bytes(cert.public_bytes(serialization.Encoding.PEM))
    return cert_path, key_path


class PairingCode:
    """One-time connection code with TTL, automatic refresh and lockout."""

    def __init__(self, length: int = 6, ttl: int = 60, max_attempts: int = 5, lockout_sec: int = 300):
        self._lock = threading.RLock()
        self.length = max(4, min(8, int(length)))
        self.ttl = max(10, int(ttl))
        self.max_attempts = max(1, int(max_attempts))
        self.lockout_sec = max(10, int(lockout_sec))
        self._code = ""
        self._expires = 0.0
        self._attempts: dict[str, int] = {}
        self._locked_until: dict[str, float] = {}
        self._rotate()

    def configure(self, length: int, ttl: int, max_attempts: int, lockout_sec: int):
        with self._lock:
            changed = (self.length != length or self.ttl != ttl)
            self.length = max(4, min(8, int(length)))
            self.ttl = max(10, int(ttl))
            self.max_attempts = max(1, int(max_attempts))
            self.lockout_sec = max(10, int(lockout_sec))
            if changed:
                self._rotate()

    def _rotate(self):
        self._code = "".join(secrets.choice("0123456789") for _ in range(self.length))
        self._expires = time.time() + self.ttl

    @property
    def code(self) -> str:
        with self._lock:
            if time.time() >= self._expires:
                self._rotate()
            return self._code

    @property
    def seconds_left(self) -> int:
        with self._lock:
            if time.time() >= self._expires:
                self._rotate()
            return max(0, int(round(self._expires - time.time())))

    def rotate(self) -> str:
        """Force a new code (used by the "new code" button and tray menu)."""
        with self._lock:
            self._rotate()
            return self._code

    def is_locked(self, ip: str) -> int:
        """Return remaining lockout seconds for ``ip`` (0 when not locked)."""
        with self._lock:
            until = self._locked_until.get(ip, 0)
            if until > time.time():
                return int(until - time.time()) + 1
            self._locked_until.pop(ip, None)
            return 0

    def verify(self, code: str, ip: str) -> tuple[bool, str]:
        code = (code or "").strip().replace(" ", "").replace("-", "")
        with self._lock:
            left = self.is_locked(ip)
            if left:
                return False, f"Слишком много попыток. Повторите через {left} с"
            if time.time() >= self._expires:
                self._rotate()
            if secrets.compare_digest(code, self._code):
                self._attempts.pop(ip, None)
                self._rotate()  # one-time code is consumed
                return True, ""
            attempts = self._attempts.get(ip, 0) + 1
            self._attempts[ip] = attempts
            if attempts >= self.max_attempts:
                self._locked_until[ip] = time.time() + self.lockout_sec
                self._attempts.pop(ip, None)
                return False, f"Слишком много попыток. Повторите через {self.lockout_sec} с"
            return False, "Неверный или просроченный код подключения"


def new_token() -> str:
    return secrets.token_urlsafe(24)