"""Prints the id of a simulator on the newest iOS 26 (or newest) runtime: simulator.py iPhone|iPad"""
import json, subprocess, sys
devices = json.loads(subprocess.run(["xcrun", "simctl", "list", "devices", "available", "-j"], check=True, capture_output=True).stdout)["devices"]
names = sorted((n for n in devices if "iOS" in n), key=lambda n: ("iOS-26" in n, n), reverse=True)
for runtime in names:
    found = [d for d in devices[runtime] if d["name"].startswith(sys.argv[1]) and "Pro" in d["name"] and "Max" not in d["name"]]
    if found:
        print(found[0]["udid"]); print(runtime, found[0]["name"], file=sys.stderr); break
