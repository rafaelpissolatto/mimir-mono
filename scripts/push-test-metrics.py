#!/usr/bin/env python3
"""Push test metrics to Mimir for scaling validation.

Tries multiple methods:
  1. mimirtool (if installed)
  2. Backfill endpoint (text format)
  3. Remote-write endpoint (protobuf + snappy)

This is optional for the scaling test; failure is non-fatal.
"""

import os
import subprocess
import sys
import time

MIMIR_URL = os.environ.get("MIMIR_URL", "http://localhost:8080")
MIMIR_ADDRESS = MIMIR_URL.replace("http://", "").replace("https://", "")


def try_mimirtool():
    """Push metrics using mimirtool."""
    try:
        subprocess.run(
            ["mimirtool", "remote-write", "--address=" + MIMIR_ADDRESS],
            input="# TYPE test_scaling_total counter\ntest_scaling_total{job=\"scaling-test\"} 1\n"
                  "# TYPE test_scaling_timestamp_seconds gauge\ntest_scaling_timestamp_seconds " + str(time.time()) + "\n",
            text=True,
            capture_output=True,
            timeout=30,
        )
        print("  OK: Pushed via mimirtool")
        return True
    except (FileNotFoundError, subprocess.TimeoutExpired):
        return False


def try_backfill():
    """Push via Mimir's /prometheus/api/v1/import/prometheus endpoint."""
    try:
        import requests
    except ImportError:
        print("  WARN: requests not installed (pip install requests)")
        return False

    body = (
        "# HELP test_scaling_total Total test requests\n"
        "# TYPE test_scaling_total counter\n"
        "test_scaling_total{job=\"scaling-test\"} 1\n"
        "# HELP test_scaling_timestamp_seconds Timestamp\n"
        "# TYPE test_scaling_timestamp_seconds gauge\n"
        f"test_scaling_timestamp_seconds{'{job=\"scaling-test\"}'} {time.time()}\n"
    )

    try:
        resp = requests.post(
            f"{MIMIR_URL}/prometheus/api/v1/import/prometheus",
            data=body.encode(),
            headers={"Content-Type": "text/plain; version=0.0.4"},
            timeout=10,
        )
        if resp.status_code in (200, 204):
            print("  OK: Pushed via backfill endpoint")
            return True
        print(f"  WARN: Backfill returned {resp.status_code}")
    except requests.exceptions.RequestException as e:
        print(f"  WARN: Backfill failed: {e}")

    return False


def try_remote_write():
    """Push via /api/v1/push (remote-write protobuf)."""
    try:
        import requests
        import snappy
    except ImportError:
        print("  WARN: requests or snappy not installed")
        return False

    # Build minimal protobuf WriteRequest message.
    # This generates a valid Snappy-compressed protobuf.
    try:
        from collections import OrderedDict
        from google.protobuf import descriptor_pb2, descriptor_pool, message_factory, symbol_database
    except ImportError:
        print("  WARN: protobuf not installed (pip install protobuf)")
        return False

    # The prometheus_client library has built-in remote-write support.
    try:
        from prometheus_client import CollectorRegistry, Counter, Gauge
        from prometheus_client.remote_write import generate_write_request
    except ImportError:
        print("  WARN: prometheus_client >= 0.20 with remote_write module needed")
        return False

    registry = CollectorRegistry()
    c = Counter("test_scaling_total", "", ["job", "instance"], registry=registry)
    g = Gauge("test_scaling_timestamp_seconds", "", ["job"], registry=registry)
    c.labels(job="scaling-test", instance="mimir-monolithic").inc()
    g.labels(job="scaling-test").set(time.time())

    try:
        data = generate_write_request(registry)
        compressed = snappy.compress(data)
        resp = requests.post(
            f"{MIMIR_URL}/api/v1/push",
            data=compressed,
            headers={
                "Content-Type": "application/x-protobuf",
                "Content-Encoding": "snappy",
                "X-Prometheus-Remote-Write-Version": "0.1.0",
            },
            timeout=10,
        )
        if resp.status_code in (200, 204):
            print("  OK: Pushed via remote-write (protobuf)")
            return True
        print(f"  WARN: Remote-write returned {resp.status_code}")
    except Exception as e:
        print(f"  WARN: Remote-write failed: {e}")

    return False


def main():
    if try_mimirtool():
        return
    if try_backfill():
        return
    if try_remote_write():
        return
    print("  WARN: Could not push test metrics (non-fatal)")
    print("  Install deps: pip install requests snappy protobuf prometheus-client")


if __name__ == "__main__":
    main()
