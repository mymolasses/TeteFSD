import os
import tempfile
import unittest
from urllib.parse import parse_qs, urlparse

from fleet_provision import (
    CHINA_AUTH_BASE,
    CHINA_FLEET_AUDIENCE,
    build_china_oauth_authorize_url,
    build_virtual_key_url,
    ensure_ec_prime256v1_keypair,
)


class FleetProvisionTests(unittest.TestCase):
    def test_ensure_ec_prime256v1_keypair_creates_valid_pem_files_idempotently(self):
        with tempfile.TemporaryDirectory() as tmp:
            priv_path = os.path.join(tmp, "private-key.pem")
            pub_path = os.path.join(tmp, "com.tesla.3p.public-key.pem")

            priv1, pub1 = ensure_ec_prime256v1_keypair(priv_path, pub_path)
            self.assertIn("BEGIN EC PRIVATE KEY", priv1 + "BEGIN PRIVATE KEY")
            self.assertTrue(pub1.startswith("-----BEGIN PUBLIC KEY-----"))

            # Calling a second time must preserve existing keypair, never overwrite!
            priv2, pub2 = ensure_ec_prime256v1_keypair(priv_path, pub_path)
            self.assertEqual(pub1, pub2)
            self.assertEqual(priv1, priv2)

    def test_build_china_oauth_authorize_url_includes_required_fleet_scopes(self):
        url = build_china_oauth_authorize_url(
            client_id="cid-123",
            redirect_uri="https://telemetry.example.com/tesla-fsd/oauth/callback",
            state="st-abc",
        )
        self.assertTrue(url.startswith(f"{CHINA_AUTH_BASE}/authorize?"))
        qs = parse_qs(urlparse(url).query)
        self.assertEqual(qs["client_id"], ["cid-123"])
        self.assertEqual(qs["redirect_uri"], ["https://telemetry.example.com/tesla-fsd/oauth/callback"])
        self.assertEqual(qs["state"], ["st-abc"])
        scopes = set(qs["scope"][0].split())
        self.assertTrue(
            {"openid", "offline_access", "vehicle_device_data", "vehicle_cmds", "vehicle_location"}.issubset(scopes)
        )
        self.assertEqual(CHINA_FLEET_AUDIENCE, "https://fleet-api.prd.cn.vn.cloud.tesla.cn")

    def test_build_virtual_key_url_uses_china_tesla_domain(self):
        self.assertEqual(
            build_virtual_key_url("telemetry.example.com"),
            "https://www.tesla.cn/_ak/telemetry.example.com",
        )


if __name__ == "__main__":
    unittest.main()
