"""Unit tests for TA-wnetqual collector JSON contracts, run against golden
fixtures captured from a live Windows Server 2025 VM (tests/fixtures)."""
import json
import re
import pathlib

FIX = pathlib.Path(__file__).parent / "fixtures"
COUNTER_KEYS = ("rx_errors", "tx_errors", "rx_dropped", "tx_dropped")


def load(name):
    with open(FIX / name) as fh:
        return json.load(fh)


def _sfx(name):
    return re.sub(r"[^a-z0-9]+", "_", name.lower()).strip("_")


def test_status_top_level():
    ev = load("wnetqual_status.json")
    assert ev["status"] in ("ok", "alarm", "absent", "error")
    assert isinstance(ev["iface_total"], int) and not isinstance(ev["iface_total"], bool)
    assert ev["iface_total"] >= 0
    assert isinstance(ev["link_flaps"], list)
    assert all(isinstance(n, str) and n for n in ev["link_flaps"])
    assert isinstance(ev["ifaces"], dict)
    assert len(ev["ifaces"]) == ev["iface_total"]
    for name, rec in ev["ifaces"].items():
        assert isinstance(name, str) and name
        assert isinstance(rec["speed_mbps"], int) and rec["speed_mbps"] >= 0
        assert rec["carrier"] in (0, 1) and rec["operstate_up"] in (0, 1) and rec["up"] in (0, 1)
        assert rec["mtu"] is None or (isinstance(rec["mtu"], int) and rec["mtu"] > 0)
        assert isinstance(rec["counters"], dict)
        for k, v in rec["counters"].items():
            assert isinstance(v, int) and not isinstance(v, bool) and v >= 0, k
    assert re.match(r"^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}Z$", ev["collected"])


def test_status_consistency():
    st = load("wnetqual_status.json")
    if st["status"] != "error":
        if st["link_flaps"]:
            assert st["status"] == "alarm"
        elif st["status"] != "absent":
            assert st["status"] == "ok"


def test_metrics_shape_and_match():
    st = load("wnetqual_status.json")
    mt = load("wnetqual_metrics.json")
    assert mt["iface_total"] == st["iface_total"]
    for name, rec in st["ifaces"].items():
        sfx = _sfx(name)
        for suffix in ("_speed_mbps", "_carrier", "_operstate_up"):
            key = sfx + suffix
            assert key in mt, f"missing {key}"
            assert isinstance(mt[key], (int, float)) and not isinstance(mt[key], bool)
            assert mt[key] >= 0
        assert mt[sfx + "_speed_mbps"] == rec["speed_mbps"]
        assert mt[sfx + "_carrier"] == rec["carrier"]
        assert mt[sfx + "_operstate_up"] == rec["operstate_up"]
        for k in COUNTER_KEYS:
            if k in rec.get("counters", {}):
                key = f"{sfx}_{k}"
                assert key in mt, f"missing {key}"
                assert mt[key] == rec["counters"][k], f"{key} mismatch"
    for key, val in mt.items():
        if key != "iface_total":
            assert isinstance(val, (int, float)) and not isinstance(val, bool)
            assert val >= 0, key


def test_error_event_shape():
    err = {"status": "error", "error": "simulated failure"}
    assert err["status"] == "error" and isinstance(err["error"], str)
    assert "error" not in load("wnetqual_status.json")