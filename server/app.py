from __future__ import annotations

import asyncio
import hashlib
import json
import logging
import os
import secrets
import ssl
import subprocess
import time
from datetime import datetime, timedelta, timezone
from pathlib import Path
from typing import Any
from urllib.parse import quote

import aiohttp
from aiohttp import web
import asyncpg
import paho.mqtt.client as mqtt

from fleet_provision import (
    CHINA_AUTH_BASE,
    CHINA_FLEET_AUDIENCE,
    build_china_oauth_authorize_url,
    build_virtual_key_url,
    ensure_ec_prime256v1_keypair,
    evaluate_telemetry_config_result,
    parse_fleet_status_key_paired,
)
from fsd_calc import (
    MILE_TO_KM,
    FsdTripTracker,
    build_fleet_telemetry_config,
    compute_drive_fsd_stats,
    format_drive_notification,
    parse_mqtt_metric_value,
    resolve_effective_fsd_version,
    resolve_fsd_summary,
)

logging.basicConfig(level=logging.INFO, format="%(asctime)s [%(levelname)s] %(message)s")
log = logging.getLogger("fsd-companion")

DOMAIN = os.environ.get("PUBLIC_DOMAIN", "telemetry.example.com")
PUBLIC_BASE = os.environ.get("PUBLIC_BASE_URL", f"https://{DOMAIN}/tesla-fsd")
TELEMETRY_PORT = int(os.environ.get("TELEMETRY_PORT", "18443"))
DEFAULT_VIN = os.environ.get("DEFAULT_VIN", "")

DB_HOST = os.environ.get("DATABASE_HOST", "database")
DB_PORT = int(os.environ.get("DATABASE_PORT", "5432"))
DB_USER = os.environ.get("DATABASE_USER", "teslamate")
DB_PASS = os.environ.get("DATABASE_PASS", "")
DB_NAME = os.environ.get("DATABASE_NAME", "teslamate")

MQTT_HOST = os.environ.get("MQTT_HOST", "mosquitto")
MQTT_PORT = int(os.environ.get("MQTT_PORT", "1883"))
GRAFANA_INTERNAL_URL = os.environ.get("GRAFANA_INTERNAL_URL", "http://grafana:3000")
TESLA_PROXY_URL = os.environ.get("TESLA_PROXY_URL", "https://tesla-http-proxy:4443")
SERVER_CA_PATH = os.environ.get("SERVER_CA_PATH", "/certs/fullchain.pem")
KEYS_DIR = os.environ.get("KEYS_DIR", "/data/keys")

SCHEMA_SQL = """
CREATE TABLE IF NOT EXISTS public.drive_fsd_stats (
    drive_id INTEGER PRIMARY KEY REFERENCES public.drives(id) ON DELETE CASCADE,
    vin TEXT NOT NULL,
    total_km DOUBLE PRECISION NOT NULL,
    fsd_km DOUBLE PRECISION NOT NULL,
    fsd_percentage DOUBLE PRECISION NOT NULL,
    fsd_version TEXT,
    start_miles_since_reset DOUBLE PRECISION,
    end_miles_since_reset DOUBLE PRECISION,
    start_fsd_miles_since_reset DOUBLE PRECISION,
    end_fsd_miles_since_reset DOUBLE PRECISION,
    raw_fsd_km DOUBLE PRECISION,
    raw_fsd_percentage DOUBLE PRECISION,
    sampled_total_km DOUBLE PRECISION,
    sample_count INTEGER NOT NULL DEFAULT 0,
    created_at TIMESTAMP WITHOUT TIME ZONE NOT NULL DEFAULT (NOW() AT TIME ZONE 'UTC')
);

ALTER TABLE public.drive_fsd_stats ADD COLUMN IF NOT EXISTS raw_fsd_km DOUBLE PRECISION;
ALTER TABLE public.drive_fsd_stats ADD COLUMN IF NOT EXISTS raw_fsd_percentage DOUBLE PRECISION;
ALTER TABLE public.drive_fsd_stats ADD COLUMN IF NOT EXISTS sampled_total_km DOUBLE PRECISION;

CREATE TABLE IF NOT EXISTS public.fsd_telemetry_samples (
    id BIGSERIAL PRIMARY KEY,
    vin TEXT NOT NULL,
    ts TIMESTAMP WITHOUT TIME ZONE NOT NULL,
    miles_since_reset DOUBLE PRECISION,
    fsd_miles_since_reset DOUBLE PRECISION,
    fsd_version TEXT
);

CREATE INDEX IF NOT EXISTS idx_fsd_telemetry_samples_vin_ts
    ON public.fsd_telemetry_samples (vin, ts DESC);

CREATE TABLE IF NOT EXISTS public.fsd_notifications (
    id BIGSERIAL PRIMARY KEY,
    drive_id INTEGER,
    title TEXT NOT NULL,
    body TEXT NOT NULL,
    total_km DOUBLE PRECISION NOT NULL,
    fsd_km DOUBLE PRECISION NOT NULL,
    fsd_percentage DOUBLE PRECISION NOT NULL,
    fsd_version TEXT,
    created_at TIMESTAMP WITHOUT TIME ZONE NOT NULL DEFAULT (NOW() AT TIME ZONE 'UTC')
);

CREATE TABLE IF NOT EXISTS public.fsd_app_config (
    key TEXT PRIMARY KEY,
    value TEXT NOT NULL,
    updated_at TIMESTAMP WITHOUT TIME ZONE NOT NULL DEFAULT (NOW() AT TIME ZONE 'UTC')
);
"""


def ensure_proxy_internal_tls(keys_dir: str) -> None:
    crt = Path(keys_dir) / "proxy-tls.crt"
    key = Path(keys_dir) / "proxy-tls.key"
    if crt.exists() and key.exists():
        return
    crt.parent.mkdir(parents=True, exist_ok=True)
    subprocess.run(
        [
            "openssl",
            "req",
            "-x509",
            "-newkey",
            "ec",
            "-pkeyopt",
            "ec_paramgen_curve:prime256v1",
            "-nodes",
            "-keyout",
            str(key),
            "-out",
            str(crt),
            "-days",
            "3650",
            "-subj",
            "/CN=tesla-http-proxy",
        ],
        check=True,
        capture_output=True,
    )


class CompanionService:
    def __init__(self) -> None:
        self.pool: asyncpg.Pool | None = None
        self.http: aiohttp.ClientSession | None = None
        self.tracker = FsdTripTracker()
        self.mqtt_connected = False
        self.sse_queues: set[asyncio.Queue[dict[str, Any]]] = set()
        self.valid_token_cache: dict[str, float] = {}
        self.last_checked_drive_id: int = 0
        self.drive_check_event = asyncio.Event()
        self.last_telemetry_flush_ts: float = 0.0
        self.release_notes_cache: dict[str, tuple[float, dict[str, Any]]] = {}
        self.priv_pem, self.pub_pem = ensure_ec_prime256v1_keypair(
            os.path.join(KEYS_DIR, "private-key.pem"),
            os.path.join(KEYS_DIR, "com.tesla.3p.public-key.pem"),
        )
        ensure_proxy_internal_tls(KEYS_DIR)

    async def start(self) -> None:
        self.http = aiohttp.ClientSession(timeout=aiohttp.ClientTimeout(total=20))
        self.pool = await asyncpg.create_pool(
            host=DB_HOST,
            port=DB_PORT,
            user=DB_USER,
            password=DB_PASS,
            database=DB_NAME,
            min_size=1,
            max_size=5,
        )
        async with self.pool.acquire() as conn:
            await conn.execute(SCHEMA_SQL)
            max_id = await conn.fetchval("SELECT COALESCE(MAX(id), 0) FROM public.drives WHERE end_date IS NOT NULL;")
            self.last_checked_drive_id = int(max_id or 0)
            # Clean any historical asymmetric 0-value MCU sleep glitches & warm tracker from last 24h
            await conn.execute(
                """
                DELETE FROM public.fsd_telemetry_samples
                WHERE (miles_since_reset = 0 AND fsd_miles_since_reset > 20)
                   OR (fsd_miles_since_reset = 0 AND miles_since_reset > 20);
                """
            )
            rows = await conn.fetch(
                """
                SELECT vin, ts, miles_since_reset, fsd_miles_since_reset, fsd_version
                FROM public.fsd_telemetry_samples
                WHERE ts >= (NOW() AT TIME ZONE 'UTC') - INTERVAL '24 hours'
                ORDER BY ts ASC;
                """
            )
            for r in rows:
                ts_epoch = r["ts"].replace(tzinfo=timezone.utc).timestamp()
                if r["miles_since_reset"] is not None:
                    self.tracker.ingest_metric(r["vin"], "MilesSinceReset", r["miles_since_reset"], ts=ts_epoch)
                if r["fsd_version"]:
                    self.tracker.ingest_metric(r["vin"], "SelfDrivingSoftwareVersion", r["fsd_version"], ts=ts_epoch)
                if r["fsd_miles_since_reset"] is not None:
                    self.tracker.ingest_metric(
                        r["vin"], "SelfDrivingMilesSinceReset", r["fsd_miles_since_reset"], ts=ts_epoch
                    )
        log.info("DB initialized; baseline max closed drive_id=%d", self.last_checked_drive_id)

    async def stop(self) -> None:
        if self.http:
            await self.http.close()
        if self.pool:
            await self.pool.close()

    async def get_cfg(self, key: str, default: str = "") -> str:
        assert self.pool is not None
        val = await self.pool.fetchval("SELECT value FROM public.fsd_app_config WHERE key = $1;", key)
        return val if val is not None else default

    async def set_cfg(self, key: str, value: str) -> None:
        assert self.pool is not None
        await self.pool.execute(
            """
            INSERT INTO public.fsd_app_config (key, value, updated_at)
            VALUES ($1, $2, NOW() AT TIME ZONE 'UTC')
            ON CONFLICT (key) DO UPDATE SET value = EXCLUDED.value, updated_at = EXCLUDED.updated_at;
            """,
            key,
            value,
        )

    async def verify_bearer(self, request: web.Request) -> bool:
        auth = request.headers.get("Authorization", "")
        if not auth.startswith("Bearer "):
            token_q = request.query.get("token", "")
            auth = f"Bearer {token_q}" if token_q else ""
        if not auth.startswith("Bearer "):
            return False
        token = auth.removeprefix("Bearer ").strip()
        if not token:
            return False
        th = hashlib.sha256(token.encode()).hexdigest()
        now = time.time()
        if self.valid_token_cache.get(th, 0) > now:
            return True
        assert self.http is not None
        try:
            async with self.http.get(
                f"{GRAFANA_INTERNAL_URL}/api/org",
                headers={"Authorization": f"Bearer {token}"},
            ) as resp:
                if resp.status == 200:
                    self.valid_token_cache[th] = now + 600.0
                    return True
        except Exception as exc:
            log.warning("Grafana token verification failed: %s", exc)
        return False

    async def persist_telemetry_snap(self, vin: str, snap: dict[str, Any]) -> None:
        if not self.pool:
            return
        dt_utc = datetime.fromtimestamp(snap["ts"], tz=timezone.utc).replace(tzinfo=None)
        try:
            await self.pool.execute(
                """
                INSERT INTO public.fsd_telemetry_samples (vin, ts, miles_since_reset, fsd_miles_since_reset, fsd_version)
                VALUES ($1, $2, $3, $4, $5);
                """,
                vin,
                dt_utc,
                snap.get("miles"),
                snap.get("fsd_miles"),
                snap.get("fsd_version"),
            )
        except Exception as exc:
            log.warning("Failed persisting telemetry sample: %s", exc)

    async def send_bark_if_configured(self, title: str, body: str) -> None:
        bark_url = (await self.get_cfg("bark_url", "")).strip()
        if not bark_url or not self.http:
            return
        base = bark_url.rstrip("/")
        url = f"{base}/{quote(title)}/{quote(body)}?group=TeteFSD&sound=minuet&url={quote('tetefsd://drives')}"
        try:
            async with self.http.get(url) as resp:
                log.info("Sent Bark notification -> HTTP %d", resp.status)
        except Exception as exc:
            log.warning("Bark push failed: %s", exc)

    async def flush_vehicle_telemetry_counters(self, vin: str, min_ts_utc: datetime) -> None:
        """Re-push fleet_telemetry_config once on drive close so the car immediately emits its sub-mile
        MilesSinceReset & SelfDrivingMilesSinceReset hardware accumulators instead of buffering until +1 mile."""
        if not self.http or not self.pool or not vin:
            return
        if (await self.get_cfg("telemetry_configured", "false")) != "true":
            return
        now = time.time()
        if now - self.last_telemetry_flush_ts < 60.0:
            return
        self.last_telemetry_flush_ts = now
        try:
            access_token = await self.get_valid_user_access_token()
            ca_pem = Path(SERVER_CA_PATH).read_text(encoding="utf-8")
            payload = build_fleet_telemetry_config(
                vin=vin,
                hostname=DOMAIN,
                port=TELEMETRY_PORT,
                ca_pem=ca_pem,
            )
            insecure_ssl = ssl.create_default_context()
            insecure_ssl.check_hostname = False
            insecure_ssl.verify_mode = ssl.CERT_NONE
            async with self.http.post(
                f"{TESLA_PROXY_URL}/api/1/vehicles/fleet_telemetry_config",
                headers={"Authorization": f"Bearer {access_token}", "Content-Type": "application/json"},
                json=payload,
                ssl=insecure_ssl,
                timeout=aiohttp.ClientTimeout(total=6),
            ) as resp:
                if resp.status not in (200, 201):
                    return
            # Wait up to 5.5s for the reconnected vehicle telemetry snapshot to arrive in PostgreSQL
            deadline = time.time() + 5.5
            while time.time() < deadline:
                latest_ts = await self.pool.fetchval(
                    "SELECT MAX(ts) FROM public.fsd_telemetry_samples WHERE vin = $1 AND fsd_miles_since_reset > 0;",
                    vin,
                )
                if latest_ts is not None and latest_ts >= min_ts_utc:
                    log.info("Post-park sub-mile telemetry counter flushed at %s", latest_ts)
                    return
                await asyncio.sleep(0.45)
        except Exception as exc:
            log.warning("Post-park telemetry counter flush skipped: %s", exc)

    async def emit_notification(self, payload: dict[str, Any]) -> dict[str, Any]:
        assert self.pool is not None
        row = await self.pool.fetchrow(
            """
            INSERT INTO public.fsd_notifications (drive_id, title, body, total_km, fsd_km, fsd_percentage, fsd_version)
            VALUES ($1, $2, $3, $4, $5, $6, $7)
            RETURNING id, created_at;
            """,
            payload.get("drive_id"),
            payload["title"],
            payload["body"],
            payload["total_km"],
            payload["fsd_km"],
            payload["fsd_percentage"],
            payload.get("fsd_version"),
        )
        enriched = {
            **payload,
            "id": int(row["id"]),
            "created_at": row["created_at"].replace(tzinfo=timezone.utc).isoformat(),
        }
        for q in list(self.sse_queues):
            try:
                q.put_nowait(enriched)
            except asyncio.QueueFull:
                pass
        asyncio.create_task(self.send_bark_if_configured(enriched["title"], enriched["body"]))
        return enriched

    async def finalize_drive(self, drive_row: asyncpg.Record) -> None:
        assert self.pool is not None
        drive_id = int(drive_row["id"])
        vin = drive_row["vin"] or DEFAULT_VIN
        total_km = float(drive_row["distance"] or 0.0)
        if total_km < 0.05:
            return

        start_dt: datetime = drive_row["start_date"]
        end_dt: datetime = drive_row["end_date"]

        latest_post_end = await self.pool.fetchval(
            "SELECT MAX(ts) FROM public.fsd_telemetry_samples WHERE vin = $1 AND ts >= $2 AND fsd_miles_since_reset > 0;",
            vin,
            end_dt - timedelta(seconds=8),
        )
        if latest_post_end is None:
            await self.flush_vehicle_telemetry_counters(vin, min_ts_utc=end_dt - timedelta(seconds=5))

        # Fetch latest non-zero baseline sample <= start_date (plus latest sample if genuinely reset to 0)
        baseline = await self.pool.fetchrow(
            """
            SELECT miles_since_reset, fsd_miles_since_reset, fsd_version
            FROM public.fsd_telemetry_samples
            WHERE vin = $1 AND ts <= $2 AND fsd_miles_since_reset IS NOT NULL
              AND NOT (COALESCE(miles_since_reset, 0) = 0 AND fsd_miles_since_reset = 0)
            ORDER BY ts DESC LIMIT 1;
            """,
            vin,
            start_dt,
        )
        latest_any_baseline = await self.pool.fetchrow(
            """
            SELECT miles_since_reset, fsd_miles_since_reset, fsd_version
            FROM public.fsd_telemetry_samples
            WHERE vin = $1 AND ts <= $2 AND fsd_miles_since_reset IS NOT NULL
            ORDER BY ts DESC LIMIT 1;
            """,
            vin,
            start_dt,
        )
        window_rows = await self.pool.fetch(
            """
            SELECT miles_since_reset, fsd_miles_since_reset, fsd_version
            FROM public.fsd_telemetry_samples
            WHERE vin = $1 AND ts > $2 AND ts <= $3 AND fsd_miles_since_reset IS NOT NULL
            ORDER BY ts ASC;
            """,
            vin,
            start_dt,
            end_dt + timedelta(minutes=3),
        )

        # Fallback firmware version from TeslaMate updates table if telemetry didn't report version on this drive
        tm_car_version = await self.pool.fetchval(
            "SELECT SPLIT_PART(version, ' ', 1) FROM public.updates WHERE start_date <= $1 ORDER BY start_date DESC LIMIT 1;",
            end_dt,
        )
        rn_payload = await self.fetch_release_notes_cached(vin)
        inferred_fsd_ver = resolve_effective_fsd_version(
            car_version=self.tracker.latest_state(vin).get("car_version") or tm_car_version,
            release_notes_payload=rn_payload,
        )

        chosen_baseline = latest_any_baseline
        if (
            latest_any_baseline is not None
            and (latest_any_baseline["fsd_miles_since_reset"] or 0) == 0
            and baseline is not None
        ):
            # If in-window samples rebound > 20 miles, the (0, 0) row was a sleep glitch, so use non-zero baseline
            if any((r["fsd_miles_since_reset"] or 0) > 20.0 or (r["miles_since_reset"] or 0) > 20.0 for r in window_rows):
                chosen_baseline = baseline

        samples: list[dict[str, Any]] = []
        if chosen_baseline:
            samples.append(
                {
                    "miles": chosen_baseline["miles_since_reset"],
                    "fsd_miles": chosen_baseline["fsd_miles_since_reset"],
                    "fsd_version": chosen_baseline["fsd_version"] or inferred_fsd_ver,
                    "car_version": tm_car_version,
                }
            )
        for r in window_rows:
            samples.append(
                {
                    "miles": r["miles_since_reset"],
                    "fsd_miles": r["fsd_miles_since_reset"],
                    "fsd_version": r["fsd_version"] or inferred_fsd_ver,
                    "car_version": tm_car_version,
                }
            )

        stats = compute_drive_fsd_stats(total_km=total_km, samples=samples)
        if stats is None:
            log.info("Drive %d closed (%.2f km), no 1-mile Fleet Telemetry delta yet.", drive_id, total_km)
            return

        await self.pool.execute(
            """
            INSERT INTO public.drive_fsd_stats (
                drive_id, vin, total_km, fsd_km, fsd_percentage, fsd_version,
                start_miles_since_reset, end_miles_since_reset,
                start_fsd_miles_since_reset, end_fsd_miles_since_reset,
                raw_fsd_km, raw_fsd_percentage, sampled_total_km, sample_count
            ) VALUES ($1, $2, $3, $4, $5, $6, $7, $8, $9, $10, $11, $12, $13, $14)
            ON CONFLICT (drive_id) DO UPDATE SET
                total_km = EXCLUDED.total_km,
                fsd_km = EXCLUDED.fsd_km,
                fsd_percentage = EXCLUDED.fsd_percentage,
                fsd_version = EXCLUDED.fsd_version,
                start_miles_since_reset = EXCLUDED.start_miles_since_reset,
                end_miles_since_reset = EXCLUDED.end_miles_since_reset,
                start_fsd_miles_since_reset = EXCLUDED.start_fsd_miles_since_reset,
                end_fsd_miles_since_reset = EXCLUDED.end_fsd_miles_since_reset,
                raw_fsd_km = EXCLUDED.raw_fsd_km,
                raw_fsd_percentage = EXCLUDED.raw_fsd_percentage,
                sampled_total_km = EXCLUDED.sampled_total_km,
                sample_count = EXCLUDED.sample_count;
            """,
            drive_id,
            vin,
            stats["total_km"],
            stats["fsd_km"],
            stats["fsd_percentage"],
            stats["fsd_version"],
            stats["start_miles_since_reset"],
            stats["end_miles_since_reset"],
            stats["start_fsd_miles_since_reset"],
            stats["end_fsd_miles_since_reset"],
            stats["raw_fsd_km"],
            stats["raw_fsd_percentage"],
            stats["sampled_total_km"],
            stats["sample_count"],
        )

        notif = format_drive_notification(
            drive_id=drive_id,
            total_km=stats["total_km"],
            fsd_km=stats["fsd_km"],
            fsd_percentage=stats["fsd_percentage"],
            duration_min=drive_row["duration_min"],
            end_address=drive_row["end_address"],
            fsd_version=stats["fsd_version"],
        )
        await self.emit_notification(notif)
        log.info(
            "Finalized Drive %d FSD stats: %.2f / %.2f km (%.1f%%)",
            drive_id,
            stats["fsd_km"],
            stats["total_km"],
            stats["fsd_percentage"],
        )

    async def poll_closed_drives_loop(self) -> None:
        while True:
            try:
                if self.pool:
                    rows = await self.pool.fetch(
                        """
                        SELECT d.id, d.start_date, d.end_date, d.distance, d.duration_min,
                               c.vin, COALESCE(g.name, a.name, a.road) AS end_address
                        FROM public.drives d
                        JOIN public.cars c ON c.id = d.car_id
                        LEFT JOIN public.geofences g ON g.id = d.end_geofence_id
                        LEFT JOIN public.addresses a ON a.id = d.end_address_id
                        WHERE d.end_date IS NOT NULL AND d.id > $1
                        ORDER BY d.id ASC;
                        """,
                        self.last_checked_drive_id,
                    )
                    for r in rows:
                        # Short 1.5s settle before finalizing & auto-flushing sub-mile counters
                        await asyncio.sleep(1.5)
                        await self.finalize_drive(r)
                        self.last_checked_drive_id = max(self.last_checked_drive_id, int(r["id"]))
            except Exception as exc:
                log.warning("Drive watcher loop error: %s", exc)
            try:
                await asyncio.wait_for(self.drive_check_event.wait(), timeout=3.0)
            except asyncio.TimeoutError:
                pass
            self.drive_check_event.clear()

    def start_mqtt_loop(self, loop: asyncio.AbstractEventLoop) -> mqtt.Client:
        client = mqtt.Client(mqtt.CallbackAPIVersion.VERSION2, client_id="tetefsd-companion")

        def on_connect(cl: mqtt.Client, _userdata: Any, _flags: Any, rc: Any, _props: Any = None) -> None:
            self.mqtt_connected = rc == 0
            log.info("Connected to MQTT (%s:%d) rc=%s", MQTT_HOST, MQTT_PORT, rc)
            cl.subscribe("telemetry/+/v/+", qos=1)
            cl.subscribe("teslamate/cars/+/state", qos=1)

        def on_disconnect(_cl: mqtt.Client, _userdata: Any, _flags: Any, rc: Any, _props: Any = None) -> None:
            self.mqtt_connected = False
            log.warning("MQTT disconnected rc=%s", rc)

        def on_message(_cl: mqtt.Client, _userdata: Any, msg: mqtt.MQTTMessage) -> None:
            parts = msg.topic.split("/")
            if len(parts) == 4 and parts[0] == "telemetry" and parts[2] == "v":
                vin, field_name = parts[1], parts[3]
                val = parse_mqtt_metric_value(msg.payload)
                snap = self.tracker.ingest_metric(vin, field_name, val)
                if snap is not None:
                    asyncio.run_coroutine_threadsafe(self.persist_telemetry_snap(vin, snap), loop)
                if field_name == "Gear" and val == "ShiftStateP":
                    loop.call_soon_threadsafe(self.drive_check_event.set)
            elif len(parts) == 4 and parts[0] == "teslamate" and parts[3] == "state":
                state_str = msg.payload.decode("utf-8", errors="replace").strip()
                if state_str in ("online", "asleep", "suspended"):
                    loop.call_soon_threadsafe(self.drive_check_event.set)

        client.on_connect = on_connect
        client.on_disconnect = on_disconnect
        client.on_message = on_message
        client.connect_async(MQTT_HOST, MQTT_PORT, keepalive=30)
        client.loop_start()
        return client

    async def fetch_release_notes_cached(self, vin: str) -> dict[str, Any] | None:
        if not self.http or not vin:
            return None
        now = time.time()
        cached = self.release_notes_cache.get(vin)
        if cached and cached[0] > now:
            return cached[1]
        try:
            access_token = await self.get_valid_user_access_token()
            async with self.http.get(
                f"{CHINA_FLEET_AUDIENCE}/api/1/vehicles/{vin}/release_notes",
                headers={"Authorization": f"Bearer {access_token}"},
                timeout=aiohttp.ClientTimeout(total=6),
            ) as resp:
                if resp.status == 200:
                    data = await resp.json(content_type=None)
                    if isinstance(data, dict):
                        self.release_notes_cache[vin] = (now + 21600.0, data)
                        return data
        except Exception as exc:
            log.debug("Release notes lookup skipped: %s", exc)
        return None

    async def get_valid_user_access_token(self) -> str:
        assert self.http is not None
        access = await self.get_cfg("user_access_token", "")
        exp_str = await self.get_cfg("user_token_expires_at", "0")
        refresh = await self.get_cfg("user_refresh_token", "")
        client_id = await self.get_cfg("client_id", "")
        client_secret = await self.get_cfg("client_secret", "")

        if access and float(exp_str or "0") > time.time() + 120:
            return access
        if not refresh or not client_id:
            raise ValueError("尚未完成特斯拉账号 OAuth 授权")

        payload = {
            "grant_type": "refresh_token",
            "client_id": client_id,
            "refresh_token": refresh,
        }
        if client_secret:
            payload["client_secret"] = client_secret
        async with self.http.post(f"{CHINA_AUTH_BASE}/token", data=payload) as resp:
            data = await resp.json(content_type=None)
            if resp.status != 200 or "access_token" not in data:
                raise ValueError(f"刷新 Token 失败: {data}")
            await self.set_cfg("user_access_token", data["access_token"])
            if data.get("refresh_token"):
                await self.set_cfg("user_refresh_token", data["refresh_token"])
            await self.set_cfg("user_token_expires_at", str(time.time() + int(data.get("expires_in", 28800))))
            return data["access_token"]


def create_web_app(svc: CompanionService) -> web.Application:
    app = web.Application()

    @web.middleware
    async def auth_middleware(request: web.Request, handler: Any) -> web.StreamResponse:
        public_paths = {
            "/.well-known/appspecific/com.tesla.3p.public-key.pem",
            "/public-key.pem",
            "/api/health",
            "/oauth/callback",
            "/",
        }
        if request.path in public_paths:
            return await handler(request)
        if not await svc.verify_bearer(request):
            return web.json_response({"error": "Unauthorized: invalid Grafana bearer token"}, status=401)
        return await handler(request)

    app.middlewares.append(auth_middleware)

    async def handle_public_key(_req: web.Request) -> web.Response:
        return web.Response(text=svc.pub_pem, content_type="application/x-pem-file")

    async def handle_health(_req: web.Request) -> web.Response:
        return web.json_response(
            {
                "ok": True,
                "version": "1.0.0",
                "domain": DOMAIN,
                "telemetry_port": TELEMETRY_PORT,
                "mqtt_connected": svc.mqtt_connected,
                "db_connected": svc.pool is not None,
                "public_key_url": f"https://{DOMAIN}/.well-known/appspecific/com.tesla.3p.public-key.pem",
            }
        )

    async def handle_landing(_req: web.Request) -> web.Response:
        html = f"""<!doctype html>
<html lang="zh-CN"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1">
<title>TeteFSD 遥测网关 · {DOMAIN}</title>
<style>body{{font-family:-apple-system,BlinkMacSystemFont,sans-serif;max-width:680px;margin:32px auto;padding:0 18px;background:#0b0e14;color:#e6edf3;line-height:1.6}}
.card{{background:#151a24;border:1px solid #262e3d;border-radius:14px;padding:18px 20px;margin-bottom:16px}}
code{{background:#1f2736;padding:2px 6px;border-radius:6px;font-size:13px;word-break:break-all}}
a{{color:#58a6ff}}</style></head>
<body>
<h2>TeteFSD · 特斯拉国服 Fleet Telemetry 网关</h2>
<div class="card">
  <p><b>状态：</b>在线运行中（MQTT: {"已连接" if svc.mqtt_connected else "连接中"}）</p>
  <p><b>特斯拉开发者公钥地址：</b><br><a href="https://{DOMAIN}/.well-known/appspecific/com.tesla.3p.public-key.pem"><code>https://{DOMAIN}/.well-known/appspecific/com.tesla.3p.public-key.pem</code></a></p>
  <p><b>OAuth 回调地址（填在 developer.tesla.cn）：</b><br><code>{PUBLIC_BASE}/oauth/callback</code></p>
  <p><b>虚拟钥匙配对链接：</b><br><a href="{build_virtual_key_url(DOMAIN)}"><code>{build_virtual_key_url(DOMAIN)}</code></a></p>
  <p><b>车端遥测直连地址：</b><code>wss://{DOMAIN}:{TELEMETRY_PORT}</code></p>
</div>
<p style="color:#8b949e;font-size:14px">请在 TeteFSD iOS 原生 App 的「设置 → Fleet API 与 FSD 遥测」中填入 Client ID 与 Client Secret 完成一键绑定。</p>
</body></html>"""
        return web.Response(text=html, content_type="text/html")

    async def _resolve_era_anchors(_svc: CompanionService) -> dict[str, Any]:
        assert svc.pool is not None
        act_date_str = (await svc.get_cfg("fsd_activated_date", "")).strip()
        explicit_odo_str = (await svc.get_cfg("fsd_activated_odometer_km", "")).strip()
        act_dt_utc: datetime | None = None
        if act_date_str:
            try:
                # User specifies calendar date in UTC+8 (China Standard Time)
                act_dt_utc = datetime.strptime(act_date_str, "%Y-%m-%d") - timedelta(hours=8)
            except ValueError:
                act_dt_utc = None

        activated_odo: float | None = None
        if explicit_odo_str:
            try:
                val = float(explicit_odo_str)
                if val > 0:
                    activated_odo = val
            except ValueError:
                activated_odo = None

        if activated_odo is None and act_dt_utc is not None:
            auto_odo = await svc.pool.fetchval(
                """
                SELECT COALESCE(
                    (SELECT end_km FROM public.drives WHERE end_date <= $1 AND end_km IS NOT NULL ORDER BY end_date DESC LIMIT 1),
                    (SELECT start_km FROM public.drives WHERE start_date >= $1 AND start_km IS NOT NULL ORDER BY start_date ASC LIMIT 1),
                    (SELECT odometer FROM public.positions WHERE date <= $1 AND odometer IS NOT NULL ORDER BY date DESC LIMIT 1)
                );
                """,
                act_dt_utc,
            )
            if auto_odo is not None:
                activated_odo = round(float(auto_odo), 2)

        vin = (await svc.get_cfg("vin", DEFAULT_VIN)).strip()
        first_sample = await svc.pool.fetchrow(
            """
            SELECT ts, miles_since_reset, fsd_miles_since_reset
            FROM public.fsd_telemetry_samples
            WHERE ($1 = '' OR vin = $1) AND fsd_miles_since_reset IS NOT NULL
            ORDER BY ts ASC LIMIT 1;
            """,
            vin,
        )
        latest_pos_odo = await svc.pool.fetchval(
            "SELECT odometer FROM public.positions WHERE odometer IS NOT NULL ORDER BY date DESC LIMIT 1;"
        )
        live = svc.tracker.latest_state(vin)
        odo_candidates = [
            float(x)
            for x in (live.get("odometer_km"), latest_pos_odo)
            if x is not None and float(x) > 0
        ]
        current_odo = round(max(odo_candidates), 2) if odo_candidates else None

        telemetry_enabled_iso = (
            first_sample["ts"].replace(tzinfo=timezone.utc).isoformat()
            if first_sample is not None and first_sample["ts"] is not None
            else None
        )
        baseline_untracked_fsd_km = (
            round(float(first_sample["fsd_miles_since_reset"]) * MILE_TO_KM, 2)
            if first_sample is not None and first_sample["fsd_miles_since_reset"] is not None
            else None
        )
        activated_iso = (
            act_dt_utc.replace(tzinfo=timezone.utc).isoformat()
            if act_dt_utc is not None
            else None
        )
        return {
            "vin": vin,
            "fsd_activated_date": act_date_str or None,
            "fsd_activated_at": activated_iso,
            "fsd_activated_odometer_km": activated_odo,
            "current_odometer_km": current_odo,
            "telemetry_enabled_at": telemetry_enabled_iso,
            "baseline_untracked_fsd_km": baseline_untracked_fsd_km,
        }

    async def handle_fsd_summary(_req: web.Request) -> web.Response:
        assert svc.pool is not None
        anchors = await _resolve_era_anchors(svc)
        agg = await svc.pool.fetchrow(
            """
            SELECT COUNT(*) AS drive_count,
                   COALESCE(SUM(total_km), 0) AS sum_total_km,
                   COALESCE(SUM(fsd_km), 0) AS sum_fsd_km,
                   MAX(fsd_version) FILTER (WHERE fsd_version IS NOT NULL) AS latest_fsd_version
            FROM public.drive_fsd_stats;
            """
        )
        vin = anchors["vin"]
        latest_sample = await svc.pool.fetchrow(
            """
            SELECT miles_since_reset, fsd_miles_since_reset, fsd_version
            FROM public.fsd_telemetry_samples
            WHERE ($1 = '' OR vin = $1) AND fsd_miles_since_reset IS NOT NULL
            ORDER BY ts DESC LIMIT 1;
            """,
            vin,
        )
        live = svc.tracker.latest_state(vin)
        counter_miles = live.get("miles")
        if counter_miles is None and latest_sample is not None:
            counter_miles = latest_sample["miles_since_reset"]
        counter_fsd_miles = live.get("fsd_miles")
        if counter_fsd_miles is None and latest_sample is not None:
            counter_fsd_miles = latest_sample["fsd_miles_since_reset"]
        tm_latest_ver = await svc.pool.fetchval(
            "SELECT SPLIT_PART(version, ' ', 1) FROM public.updates ORDER BY start_date DESC LIMIT 1;"
        )
        raw_ver = (
            live.get("fsd_version")
            or (latest_sample["fsd_version"] if latest_sample else None)
            or agg["latest_fsd_version"]
        )
        car_ver = live.get("car_version") or tm_latest_ver
        rn_payload = await svc.fetch_release_notes_cached(vin) if (not raw_ver or str(raw_ver).startswith("202")) else None
        latest_ver = resolve_effective_fsd_version(
            fsd_version=raw_ver,
            car_version=car_ver,
            release_notes_payload=rn_payload,
        )

        resolved = resolve_fsd_summary(
            sum_total_km=float(agg["sum_total_km"] or 0.0),
            sum_fsd_km=float(agg["sum_fsd_km"] or 0.0),
            counter_miles=float(counter_miles) if counter_miles is not None else None,
            counter_fsd_miles=float(counter_fsd_miles) if counter_fsd_miles is not None else None,
            activated_odometer_km=anchors["fsd_activated_odometer_km"],
            current_odometer_km=anchors["current_odometer_km"],
            baseline_untracked_fsd_km=anchors["baseline_untracked_fsd_km"],
        )
        return web.json_response(
            {
                "vin": vin,
                "tracked_drives": int(agg["drive_count"] or 0),
                "total_km": resolved["total_km"],
                "fsd_km": resolved["fsd_km"],
                "fsd_percentage": resolved["fsd_percentage"],
                "fsd_version": latest_ver,
                "live_counters": live,
                "telemetry_configured": (await svc.get_cfg("telemetry_configured", "false")) == "true",
                "calibration_mode": resolved["calibration_mode"],
                "fsd_activated_date": anchors["fsd_activated_date"],
                "fsd_activated_at": anchors["fsd_activated_at"],
                "fsd_activated_odometer_km": anchors["fsd_activated_odometer_km"],
                "current_odometer_km": anchors["current_odometer_km"],
                "telemetry_enabled_at": anchors["telemetry_enabled_at"],
                "tracked_total_km": resolved["tracked_total_km"],
                "tracked_fsd_km": resolved["tracked_fsd_km"],
                "untracked_total_km": resolved["untracked_total_km"],
                "untracked_fsd_km": resolved["untracked_fsd_km"],
                "pre_fsd_excluded_km": resolved["pre_fsd_excluded_km"],
            }
        )

    async def handle_fsd_drives(req: web.Request) -> web.Response:
        assert svc.pool is not None
        limit = min(500, max(1, int(req.query.get("limit", "100"))))
        rows = await svc.pool.fetch(
            """
            SELECT f.drive_id, f.vin, f.total_km, f.fsd_km, f.fsd_percentage, f.fsd_version, f.sample_count,
                   f.raw_fsd_km, f.raw_fsd_percentage, f.sampled_total_km,
                   d.start_date, d.end_date, d.duration_min
            FROM public.drive_fsd_stats f
            JOIN public.drives d ON d.id = f.drive_id
            ORDER BY d.start_date DESC
            LIMIT $1;
            """,
            limit,
        )
        items = [
            {
                "drive_id": int(r["drive_id"]),
                "vin": r["vin"],
                "total_km": float(r["total_km"]),
                "fsd_km": float(r["fsd_km"]),
                "fsd_percentage": float(r["fsd_percentage"]),
                "raw_fsd_km": float(r["raw_fsd_km"]) if r["raw_fsd_km"] is not None else float(r["fsd_km"]),
                "raw_fsd_percentage": float(r["raw_fsd_percentage"]) if r["raw_fsd_percentage"] is not None else float(r["fsd_percentage"]),
                "sampled_total_km": float(r["sampled_total_km"]) if r["sampled_total_km"] is not None else None,
                "fsd_version": r["fsd_version"],
                "sample_count": int(r["sample_count"]),
                "start_date": r["start_date"].replace(tzinfo=timezone.utc).isoformat() if r["start_date"] else None,
                "end_date": r["end_date"].replace(tzinfo=timezone.utc).isoformat() if r["end_date"] else None,
                "duration_min": r["duration_min"],
            }
            for r in rows
        ]
        return web.json_response({"drives": items})

    async def handle_notifications(req: web.Request) -> web.Response:
        assert svc.pool is not None
        after_id = int(req.query.get("after_id", "0"))
        rows = await svc.pool.fetch(
            """
            SELECT id, drive_id, title, body, total_km, fsd_km, fsd_percentage, fsd_version, created_at
            FROM public.fsd_notifications
            WHERE id > $1
            ORDER BY id DESC
            LIMIT 30;
            """,
            after_id,
        )
        items = [
            {
                "id": int(r["id"]),
                "drive_id": r["drive_id"],
                "title": r["title"],
                "body": r["body"],
                "total_km": float(r["total_km"]),
                "fsd_km": float(r["fsd_km"]),
                "fsd_percentage": float(r["fsd_percentage"]),
                "fsd_version": r["fsd_version"],
                "created_at": r["created_at"].replace(tzinfo=timezone.utc).isoformat(),
            }
            for r in rows
        ]
        return web.json_response({"notifications": items})

    async def handle_test_notification(_req: web.Request) -> web.Response:
        notif = format_drive_notification(
            drive_id=0,
            total_km=25.6,
            fsd_km=22.4,
            fsd_percentage=87.5,
            duration_min=34,
            end_address="测试终点",
            fsd_version="14.2",
        )
        saved = await svc.emit_notification(notif)
        return web.json_response({"ok": True, "notification": saved})

    async def handle_sse_events(req: web.Request) -> web.StreamResponse:
        resp = web.StreamResponse(
            status=200,
            reason="OK",
            headers={
                "Content-Type": "text/event-stream",
                "Cache-Control": "no-cache",
                "Connection": "keep-alive",
                "X-Accel-Buffering": "no",
            },
        )
        await resp.prepare(req)
        q: asyncio.Queue[dict[str, Any]] = asyncio.Queue(maxsize=32)
        svc.sse_queues.add(q)
        try:
            await resp.write(b": connected\n\n")
            while True:
                try:
                    item = await asyncio.wait_for(q.get(), timeout=25.0)
                    data = json.dumps(item, ensure_ascii=False)
                    await resp.write(f"event: drive_fsd\ndata: {data}\n\n".encode("utf-8"))
                except asyncio.TimeoutError:
                    await resp.write(b": ping\n\n")
        except (ConnectionResetError, asyncio.CancelledError):
            pass
        finally:
            svc.sse_queues.discard(q)
        return resp

    async def handle_fleet_status(_req: web.Request) -> web.Response:
        anchors = await _resolve_era_anchors(svc)
        client_id = await svc.get_cfg("client_id", "")
        vin = anchors["vin"]
        return web.json_response(
            {
                "domain": DOMAIN,
                "telemetry_host": DOMAIN,
                "telemetry_port": TELEMETRY_PORT,
                "public_key_url": f"https://{DOMAIN}/.well-known/appspecific/com.tesla.3p.public-key.pem",
                "redirect_uri": f"{PUBLIC_BASE}/oauth/callback",
                "virtual_key_url": build_virtual_key_url(DOMAIN),
                "client_id": client_id,
                "has_client_secret": bool(await svc.get_cfg("client_secret", "")),
                "vin": vin,
                "bark_url": await svc.get_cfg("bark_url", ""),
                "partner_registered": (await svc.get_cfg("partner_registered", "false")) == "true",
                "oauth_connected": bool(await svc.get_cfg("user_refresh_token", "")),
                "key_paired": (await svc.get_cfg("key_paired", "false")) == "true",
                "telemetry_configured": (await svc.get_cfg("telemetry_configured", "false")) == "true",
                "fsd_activated_date": anchors["fsd_activated_date"],
                "fsd_activated_odometer_km": anchors["fsd_activated_odometer_km"],
                "current_odometer_km": anchors["current_odometer_km"],
                "telemetry_enabled_at": anchors["telemetry_enabled_at"],
            }
        )

    async def handle_fleet_save_config(req: web.Request) -> web.Response:
        body = await req.json()
        for field in (
            "client_id",
            "client_secret",
            "vin",
            "bark_url",
            "fsd_activated_date",
            "fsd_activated_odometer_km",
        ):
            if field in body and body[field] is not None:
                val = str(body[field]).strip()
                if field == "client_secret" and not val:
                    continue
                await svc.set_cfg(field, val)
        return await handle_fleet_status(req)

    async def handle_register_partner(_req: web.Request) -> web.Response:
        assert svc.http is not None
        client_id = await svc.get_cfg("client_id", "")
        client_secret = await svc.get_cfg("client_secret", "")
        if not client_id or not client_secret:
            return web.json_response({"error": "请先保存 Client ID 与 Client Secret"}, status=400)

        async with svc.http.post(
            f"{CHINA_AUTH_BASE}/token",
            data={
                "grant_type": "client_credentials",
                "client_id": client_id,
                "client_secret": client_secret,
                "scope": "openid user_data vehicle_device_data vehicle_location vehicle_cmds vehicle_charging_cmds energy_device_data energy_cmds",
                "audience": CHINA_FLEET_AUDIENCE,
            },
        ) as tok_resp:
            tok_data = await tok_resp.json(content_type=None)
            if tok_resp.status != 200 or "access_token" not in tok_data:
                return web.json_response({"error": "获取合作伙伴令牌失败", "detail": tok_data}, status=400)

        partner_token = tok_data["access_token"]
        async with svc.http.post(
            f"{CHINA_FLEET_AUDIENCE}/api/1/partner_accounts",
            headers={"Authorization": f"Bearer {partner_token}", "Content-Type": "application/json"},
            json={"domain": DOMAIN},
        ) as reg_resp:
            reg_data = await reg_resp.json(content_type=None)
            if reg_resp.status not in (200, 201):
                return web.json_response({"error": "注册国服 Partner 域名失败", "detail": reg_data}, status=400)

        await svc.set_cfg("partner_registered", "true")
        return web.json_response({"ok": True, "response": reg_data})

    async def handle_oauth_url(_req: web.Request) -> web.Response:
        client_id = await svc.get_cfg("client_id", "")
        if not client_id:
            return web.json_response({"error": "请先配置 Client ID"}, status=400)
        state = secrets.token_urlsafe(18)
        await svc.set_cfg("oauth_state", state)
        url = build_china_oauth_authorize_url(
            client_id=client_id,
            redirect_uri=f"{PUBLIC_BASE}/oauth/callback",
            state=state,
        )
        return web.json_response({"authorize_url": url})

    async def handle_oauth_callback(req: web.Request) -> web.Response:
        assert svc.http is not None
        code = req.query.get("code", "")
        state = req.query.get("state", "")
        expected_state = await svc.get_cfg("oauth_state", "")
        if not code or (expected_state and state != expected_state):
            return web.Response(text="OAuth 参数校验失败，请返回 TeteFSD App 重试。", status=400)

        client_id = await svc.get_cfg("client_id", "")
        client_secret = await svc.get_cfg("client_secret", "")
        async with svc.http.post(
            f"{CHINA_AUTH_BASE}/token",
            data={
                "grant_type": "authorization_code",
                "client_id": client_id,
                "client_secret": client_secret,
                "code": code,
                "audience": CHINA_FLEET_AUDIENCE,
                "redirect_uri": f"{PUBLIC_BASE}/oauth/callback",
            },
        ) as resp:
            data = await resp.json(content_type=None)
            if resp.status != 200 or "access_token" not in data:
                return web.Response(text=f"换取特斯拉令牌失败: {data}", status=400)

        await svc.set_cfg("user_access_token", data["access_token"])
        if data.get("refresh_token"):
            await svc.set_cfg("user_refresh_token", data["refresh_token"])
        await svc.set_cfg("user_token_expires_at", str(time.time() + int(data.get("expires_in", 28800))))

        html = """<!doctype html><html lang="zh-CN"><head><meta charset="utf-8">
        <meta name="viewport" content="width=device-width,initial-scale=1"><title>授权成功</title></head>
        <body style="font-family:-apple-system,sans-serif;text-align:center;padding:48px 20px;background:#0b0e14;color:#fff">
        <h2>特斯拉国服账号授权成功</h2>
        <p>现在可以返回 TeteFSD App 继续配对虚拟钥匙并开启 FSD 实时遥测。</p>
        <a href="tetefsd://oauth-complete" style="display:inline-block;margin-top:16px;padding:12px 24px;background:#238636;color:#fff;border-radius:10px;text-decoration:none">返回 TeteFSD App</a>
        </body></html>"""
        return web.Response(text=html, content_type="text/html")

    async def _safe_read_json(resp: aiohttp.ClientResponse) -> dict[str, Any]:
        raw = await resp.text()
        if not raw or not raw.strip():
            return {}
        try:
            parsed = json.loads(raw)
            return parsed if isinstance(parsed, dict) else {"data": parsed}
        except json.JSONDecodeError:
            return {"raw_text": raw[:400]}

    async def handle_check_key(_req: web.Request) -> web.Response:
        assert svc.http is not None
        try:
            access_token = await svc.get_valid_user_access_token()
        except ValueError as exc:
            return web.json_response({"error": str(exc)}, status=400)

        vin = (await svc.get_cfg("vin", DEFAULT_VIN)).strip()
        if not vin:
            return web.json_response({"error": "请先配置车辆 VIN"}, status=400)

        async with svc.http.post(
            f"{CHINA_FLEET_AUDIENCE}/api/1/vehicles/fleet_status",
            headers={
                "Authorization": f"Bearer {access_token}",
                "Content-Type": "application/json",
            },
            json={"vins": [vin]},
        ) as resp:
            data = await _safe_read_json(resp)
            if resp.status != 200:
                return web.json_response({"error": "查询车辆钥匙状态失败", "detail": data}, status=400)

        key_paired = parse_fleet_status_key_paired(data, vin)
        if not key_paired:
            async with svc.http.get(
                f"{CHINA_FLEET_AUDIENCE}/api/1/vehicles/{vin}/fleet_telemetry_config",
                headers={"Authorization": f"Bearer {access_token}"},
            ) as tc_resp:
                if tc_resp.status == 200:
                    tc_data = await _safe_read_json(tc_resp)
                    if parse_fleet_status_key_paired(tc_data, vin):
                        key_paired = True

        await svc.set_cfg("key_paired", "true" if key_paired else "false")
        return web.json_response({"ok": True, "key_paired": key_paired, "detail": data.get("response", {})})

    async def handle_enable_telemetry(_req: web.Request) -> web.Response:
        assert svc.http is not None
        try:
            access_token = await svc.get_valid_user_access_token()
        except ValueError as exc:
            return web.json_response({"error": str(exc)}, status=400)

        vin = (await svc.get_cfg("vin", DEFAULT_VIN)).strip()
        if not vin:
            return web.json_response({"error": "请先配置车辆 VIN"}, status=400)
        ca_pem = Path(SERVER_CA_PATH).read_text(encoding="utf-8")
        payload = build_fleet_telemetry_config(
            vin=vin,
            hostname=DOMAIN,
            port=TELEMETRY_PORT,
            ca_pem=ca_pem,
        )

        # Call through official tesla-http-proxy so command is signed with our EC prime256v1 private key
        insecure_ssl = ssl.create_default_context()
        insecure_ssl.check_hostname = False
        insecure_ssl.verify_mode = ssl.CERT_NONE

        async with svc.http.post(
            f"{TESLA_PROXY_URL}/api/1/vehicles/fleet_telemetry_config",
            headers={"Authorization": f"Bearer {access_token}", "Content-Type": "application/json"},
            json=payload,
            ssl=insecure_ssl,
        ) as resp:
            data = await _safe_read_json(resp)
            if resp.status not in (200, 201):
                return web.json_response({"error": "下发 FSD 遥测配置失败", "detail": data}, status=400)

        ok, err_msg = evaluate_telemetry_config_result(data, vin)
        if not ok:
            return web.json_response({"error": err_msg, "detail": data}, status=400)

        await svc.set_cfg("key_paired", "true")
        await svc.set_cfg("telemetry_configured", "true")
        return web.json_response({"ok": True, "response": data})

    app.router.add_get("/", handle_landing)
    app.router.add_get("/public-key.pem", handle_public_key)
    app.router.add_get("/.well-known/appspecific/com.tesla.3p.public-key.pem", handle_public_key)
    app.router.add_get("/api/health", handle_health)
    app.router.add_get("/api/fsd/summary", handle_fsd_summary)
    app.router.add_get("/api/fsd/drives", handle_fsd_drives)
    app.router.add_get("/api/notifications", handle_notifications)
    app.router.add_post("/api/notifications/test", handle_test_notification)
    app.router.add_get("/api/events", handle_sse_events)
    app.router.add_get("/api/fleet/status", handle_fleet_status)
    app.router.add_post("/api/fleet/config", handle_fleet_save_config)
    app.router.add_post("/api/fleet/register-partner", handle_register_partner)
    app.router.add_get("/api/fleet/oauth-url", handle_oauth_url)
    app.router.add_get("/oauth/callback", handle_oauth_callback)
    app.router.add_get("/api/fleet/check-key", handle_check_key)
    app.router.add_post("/api/fleet/enable-telemetry", handle_enable_telemetry)
    return app


async def main() -> None:
    svc = CompanionService()
    await svc.start()
    loop = asyncio.get_running_loop()
    mqtt_client = svc.start_mqtt_loop(loop)
    watcher_task = asyncio.create_task(svc.poll_closed_drives_loop())

    app = create_web_app(svc)
    runner = web.AppRunner(app)
    await runner.setup()
    site = web.TCPSite(runner, "0.0.0.0", 18090)
    await site.start()
    log.info("TeteFSD Companion listening on 0.0.0.0:18090 (domain=%s)", DOMAIN)

    try:
        while True:
            await asyncio.sleep(3600)
    finally:
        watcher_task.cancel()
        mqtt_client.loop_stop()
        await runner.cleanup()
        await svc.stop()


if __name__ == "__main__":
    asyncio.run(main())
