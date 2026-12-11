from __future__ import annotations

import os
import subprocess
from pathlib import Path
from typing import Any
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


def parse_fleet_status_key_paired(payload: dict[str, Any], vin: str) -> bool:
    resp = payload.get("response")
    if not isinstance(resp, dict):
        return False
    paired_vins = resp.get("key_paired_vins")
    if isinstance(paired_vins, list) and vin:
        if vin in paired_vins:
            return True
    if resp.get("key_paired") is True:
        return True
    return False


def evaluate_telemetry_config_result(payload: dict[str, Any], vin: str) -> tuple[bool, str]:
    resp = payload.get("response")
    if not isinstance(resp, dict):
        err = payload.get("error_description") or payload.get("error") or "下发 FSD 遥测配置返回异常"
        return False, str(err)
    skipped = resp.get("skipped_vehicles")
    if isinstance(skipped, dict):
        missing = skipped.get("missing_key") or []
        if (vin and vin in missing) or (not vin and missing):
            return (
                False,
                "特斯拉云端尚未收到车机虚拟钥匙同步（若车机正连接 FSD 路由 Wi-Fi，请临时关闭车机 Wi-Fi 约 20 秒用 4G 同步钥匙后再试）",
            )
        if skipped.get("unsupported_firmware"):
            return False, "当前车机固件暂不支持此遥测字段配置"
        if skipped.get("unsupported_hardware"):
            return False, "当前车辆硬件不支持此遥测配置"
        if skipped.get("max_configs"):
            return False, "车机第三方遥测订阅数量已达上限"
    updated = int(resp.get("updated_vehicles", 0) or 0)
    if updated >= 1:
        return True, ""
    return False, "车机未应用遥测配置，请确认车辆在线且已完成虚拟钥匙云端同步"

