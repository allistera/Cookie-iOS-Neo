#!/bin/bash
# Picks and boots the smallest or largest available iOS 27 iPhone simulator,
# writing `udid` and `name` cleanly to GITHUB_OUTPUT without polluting it with
# simctl progress output.
set -euo pipefail

MODE="${1:-smallest}"

python3 - "$MODE" <<'PY'
import json
import os
import subprocess
import sys

mode = sys.argv[1]
inventory = json.loads(
    subprocess.check_output(["xcrun", "simctl", "list", "devices", "available", "--json"])
)

ios_runtimes = sorted(
    [k for k in inventory["devices"] if k.startswith("com.apple.CoreSimulator.SimRuntime.iOS-27")],
    reverse=True,
)
if not ios_runtimes:
    ios_runtimes = sorted(
        [k for k in inventory["devices"] if k.startswith("com.apple.CoreSimulator.SimRuntime.iOS-")],
        reverse=True,
    )
if not ios_runtimes:
    raise SystemExit("No available iOS simulator runtimes found")

iphones = [
    d for d in inventory["devices"][ios_runtimes[0]]
    if d.get("isAvailable") and d["name"].startswith("iPhone")
]
if not iphones:
    raise SystemExit(f"No available iPhone simulators found in {ios_runtimes[0]}")

print("Available iPhones:", [d["name"] for d in iphones], file=sys.stderr)

smallest_priority = [
    "iPhone SE (3rd generation)",
    "iPhone 13 mini",
    "iPhone 16e",
    "iPhone 17e",
    "iPhone 16",
    "iPhone 17",
    "iPhone 18",
    "iPhone 18 Pro",
    "iPhone 17 Pro",
]
largest_priority = [
    "iPhone 18 Pro Max",
    "iPhone 17 Pro Max",
    "iPhone 16 Pro Max",
    "iPhone 16 Plus",
    "iPhone Air",
    "iPhone 18 Pro",
]

priority = smallest_priority if mode == "smallest" else largest_priority
by_name = {d["name"]: d for d in iphones}
non_duo = [d for d in iphones if "Duo" not in d["name"]]
fallback_pool = non_duo if non_duo else iphones
chosen = next(
    (by_name[name] for name in priority if name in by_name),
    fallback_pool[0 if mode == "smallest" else -1],
)

print(f"Selected ({mode}): {chosen['name']} ({chosen['udid']})", file=sys.stderr)

if chosen["state"] != "Booted":
    subprocess.run(
        ["xcrun", "simctl", "boot", chosen["udid"]],
        check=True,
        stdout=sys.stderr,
        stderr=sys.stderr,
    )
subprocess.run(
    ["xcrun", "simctl", "bootstatus", chosen["udid"], "-b"],
    check=True,
    stdout=sys.stderr,
    stderr=sys.stderr,
)

github_output = os.environ.get("GITHUB_OUTPUT")
if github_output:
    with open(github_output, "a", encoding="utf-8") as handle:
        handle.write(f"udid={chosen['udid']}\n")
        handle.write(f"name={chosen['name']}\n")
else:
    print(f"udid={chosen['udid']}")
    print(f"name={chosen['name']}")
PY
