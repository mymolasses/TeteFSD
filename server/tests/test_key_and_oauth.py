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
    evaluate_telemetry_config_result,
    parse_fleet_status_key_paired,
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

    def test_parse_fleet_status_key_paired_reads_key_paired_vins_list(self):
        vin = "5YJYGDEE0MF000001"
        unpaired_payload = {
            "response": {
                "key_paired_vins": [],
                "unpaired_vins": [vin],
                "vehicle_info": {vin: {"total_number_of_keys": 13}},
            }
        }
        paired_payload = {
            "response": {
                "key_paired_vins": [vin],
                "unpaired_vins": [],
                "vehicle_info": {vin: {"total_number_of_keys": 13}},
            }
        }
        self.assertFalse(parse_fleet_status_key_paired(unpaired_payload, vin))
        self.assertTrue(parse_fleet_status_key_paired(paired_payload, vin))

    def test_evaluate_telemetry_config_result_rejects_skipped_missing_key(self):
        vin = "5YJYGDEE0MF000001"
        skipped = {
            "response": {
                "updated_vehicles": 0,
                "skipped_vehicles": {
                    "missing_key": [vin],
                    "unsupported_hardware": [],
                    "unsupported_firmware": [],
                    "max_configs": [],
                },
            }
        }
        ok, err = evaluate_telemetry_config_result(skipped, vin)
        self.assertFalse(ok)
        self.assertIn("钥匙", err)

        updated = {
            "response": {
                "updated_vehicles": 1,
                "skipped_vehicles": {},
            }
        }
        ok2, err2 = evaluate_telemetry_config_result(updated, vin)
        self.assertTrue(ok2)
        self.assertEqual(err2, "")


if __name__ == "__main__":
    unittest.main()
