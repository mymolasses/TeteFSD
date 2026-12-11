from __future__ import annotations

import os
import subprocess
from pathlib import Path
from urllib.parse import urlencode

CHINA_AUTH_BASE = "https://auth.tesla.cn/oauth2/v3"
CHINA_FLEET_AUDIENCE = "https://fleet-api.prd.cn.vn.cloud.tesla.cn"
DEFAULT_SCOPES = (
    "openid offline_access user_data vehicle_device_data vehicle_location "
    "vehicle_cmds vehicle_charging_cmds energy_device_data energy_cmds"
)


def ensure_ec_prime256v1_keypair(private_key_path: str, public_key_path: str) -> tuple[str, str]:
    priv = Path(private_key_path)
    pub = Path(public_key_path)
    priv.parent.mkdir(parents=True, exist_ok=True)
    pub.parent.mkdir(parents=True, exist_ok=True)

    if not priv.exists() or priv.stat().st_size == 0:
        subprocess.run(
            ["openssl", "ecparam", "-name", "prime256v1", "-genkey", "-noout", "-out", str(priv)],
            check=True,
            capture_output=True,
        )
        os.chmod(priv, 0o600)

    if not pub.exists() or pub.stat().st_size == 0:
        subprocess.run(
            ["openssl", "ec", "-in", str(priv), "-pubout", "-out", str(pub)],
            check=True,
            capture_output=True,
        )

    return priv.read_text(encoding="utf-8"), pub.read_text(encoding="utf-8")


def build_china_oauth_authorize_url(
    client_id: str,
    redirect_uri: str,
    state: str,
    scopes: str = DEFAULT_SCOPES,
) -> str:
    params = {
        "response_type": "code",
        "client_id": client_id,
        "redirect_uri": redirect_uri,
        "scope": scopes,
        "state": state,
        "locale": "zh-CN",
        "prompt": "login",
    }
    return f"{CHINA_AUTH_BASE}/authorize?{urlencode(params)}"


def build_virtual_key_url(domain: str) -> str:
    clean = domain.strip().removeprefix("https://").removeprefix("http://").strip("/")
    return f"https://www.tesla.cn/_ak/{clean}"
