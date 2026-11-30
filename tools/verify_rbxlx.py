#!/usr/bin/env python3
"""
verify_rbxlx.py — Post-build inspector for Rojo-compiled .rbxlx XML place artifacts.
Verifies directly inside compiled XML output that:
  1. Deprecated Workspace.FilteringEnabled is NOT serialized anywhere.
  2. HttpService.HttpEnabled == false on HttpService.
  3. SoundService.RespectFilteringEnabled == true on SoundService.
  4. ServerScriptService.LoadStringEnabled == false on ServerScriptService.
  5. Workspace.StreamingEnabled == true on Workspace.
  6. Main place build contains zero A-Chassis instances, while sandbox build isolates them.
"""

from __future__ import annotations

import os
import sys
import xml.etree.ElementTree as ET


def fail(msg: str) -> None:
    print(f"[FAIL] {msg}", file=sys.stderr)
    sys.exit(1)


def read_bool_prop(item: ET.Element, prop_name: str) -> str | None:
    props = item.find("Properties")
    if props is None:
        return None
    for child in props:
        if child.tag == "bool" and child.attrib.get("name") == prop_name:
            return (child.text or "").strip().lower()
    return None


def read_string_prop(item: ET.Element, prop_name: str) -> str | None:
    props = item.find("Properties")
    if props is None:
        return None
    for child in props:
        if child.tag == "string" and child.attrib.get("name") == prop_name:
            return child.text or ""
    return None


def inspect_place(path: str, expect_achassis: bool) -> None:
    if not os.path.isfile(path) or os.path.getsize(path) == 0:
        fail(f"Missing or empty Rojo build artifact: {path}")

    size_bytes = os.path.getsize(path)
    tree = ET.parse(path)
    root = tree.getroot()
    if root.tag != "roblox":
        fail(f"{path}: expected <roblox> root element, got <{root.tag}>")

    # Ensure FilteringEnabled never appears anywhere in compiled XML
    for elem in root.iter():
        if elem.attrib.get("name") == "FilteringEnabled":
            fail(f"{path}: deprecated property 'FilteringEnabled' present in compiled XML")

    top_services: dict[str, ET.Element] = {}
    for item in root.findall("Item"):
        cls = item.attrib.get("class", "")
        top_services[cls] = item

    checks = [
        ("HttpService", "HttpEnabled", "false"),
        ("SoundService", "RespectFilteringEnabled", "true"),
        ("ServerScriptService", "LoadStringEnabled", "false"),
        ("Workspace", "StreamingEnabled", "true"),
    ]
    for svc_class, prop_name, expected in checks:
        svc = top_services.get(svc_class)
        if svc is None:
            fail(f"{path}: missing top-level service <Item class='{svc_class}'>")
        actual = read_bool_prop(svc, prop_name)
        if actual != expected:
            fail(
                f"{path}: {svc_class}.{prop_name} expected '{expected}', got '{actual}'"
            )

    has_achassis = False
    item_count = 0
    for item in root.iter("Item"):
        item_count += 1
        nm = read_string_prop(item, "Name") or ""
        if nm == "AChassisVendor":
            has_achassis = True

    if expect_achassis and not has_achassis:
        fail(f"{path}: expected isolated AChassisVendor folder in sandbox build")
    if not expect_achassis and has_achassis:
        fail(f"{path}: AChassisVendor leaked into main game build")

    print(
        f"[PASS] Verified compiled Rojo artifact {path} "
        f"({size_bytes:,} bytes, {item_count} instances, "
        f"HttpEnabled=false, RespectFilteringEnabled=true, LoadStringEnabled=false, StreamingEnabled=true)"
    )


def main() -> None:
    inspect_place("build/modern-city-tycoon.rbxlx", expect_achassis=False)
    inspect_place("build/achassis-sandbox.rbxlx", expect_achassis=True)


if __name__ == "__main__":
    main()
