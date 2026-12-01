#!/usr/bin/env python3
"""
verify_foundation.py — Automated architectural, service-configuration, licensing,
and strict-Luau policy gate. Runs in GitHub Actions CI and locally offline.
"""

from __future__ import annotations

import json
import os
import re
import sys
import tomllib

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))

APPROVED_WALLY_DEPS = {
    "Trove": "sleitnick/trove@1.8.0",
    "Signal": "sleitnick/signal@2.0.3",
    "TableUtil": "sleitnick/table-util@1.2.1",
    "t": "osyrisrblx/t@3.1.1",
    "Vide": "centau/vide@0.4.1",
}

APPROVED_ROKIT_TOOLS = {
    "rojo": "rojo-rbx/rojo@7.7.1",
    "wally": "UpliftGames/wally@0.3.2",
    "selene": "Kampfkarren/selene@0.32.0",
    "stylua": "JohnnyMorganz/StyLua@2.6.0",
    "lune": "lune-org/lune@0.11.1",
}

REQUIRED_LICENSE_FILES = [
    "THIRD_PARTY_NOTICES.md",
    "licenses/Apache-2.0-ProfileStore.txt",
    "licenses/MIT-RbxUtil.txt",
    "licenses/MIT-t.txt",
    "licenses/MIT-Vide.txt",
    "licenses/MIT-Paddock.txt",
    "licenses/MPL-2.0-AChassis.txt",
    "src/server/Vendor/ProfileStore/LICENSE",
    "src/server/Vendor/ProfileStore/UPSTREAM.md",
    "src/shared/Vendor/Paddock/LICENSE",
    "src/shared/Vendor/Paddock/UPSTREAM.md",
    "vendor/a-chassis/LICENSE",
    "vendor/a-chassis/UPSTREAM.md",
]

JSON_CONFIG_FILES = [
    "default.project.json",
    "achassis-sandbox.project.json",
    ".luaurc",
    ".vscode/extensions.json",
    ".vscode/settings.json",
]

ROJO_PROJECT_FILES = (
    "default.project.json",
    "achassis-sandbox.project.json",
)

TOML_CONFIG_FILES = [
    "rokit.toml",
    "wally.toml",
    "selene.toml",
    "stylua.toml",
]


def fail(msg: str) -> None:
    print(f"[FAIL] {msg}", file=sys.stderr)
    sys.exit(1)


# Governance guard: the local verification host is developer tooling only. It must
# never become a runtime dependency, so its host runtime may not appear in the
# pinned Wally/Rokit manifests or in addressed module sources.
LOCAL_HOST_TOOL = "tools/local_lune_host.mjs"
LOCAL_HOST_DEPENDENCY = "@luau-rs/luau"
ADDRESSED_SOURCE_ROOTS = ("src", "vendor")


def verify_no_local_host_dependency() -> None:
    """Ensure the optional local VM tooling is not wired into the project."""
    for manifest in ("wally.toml", "rokit.toml"):
        manifest_path = os.path.join(ROOT, manifest)
        if not os.path.isfile(manifest_path):
            continue
        with open(manifest_path, encoding="utf-8") as handle:
            if LOCAL_HOST_DEPENDENCY in handle.read():
                fail(f"{manifest} must not depend on {LOCAL_HOST_DEPENDENCY} (local tooling only)")
    for root in ADDRESSED_SOURCE_ROOTS:
        for dirpath, _dirnames, filenames in os.walk(os.path.join(ROOT, root)):
            for name in filenames:
                if not name.endswith((".luau", ".lua")):
                    continue
                with open(os.path.join(dirpath, name), encoding="utf-8") as handle:
                    if LOCAL_HOST_DEPENDENCY in handle.read():
                        fail(f"{os.path.relpath(os.path.join(dirpath, name), ROOT)} must not reference local tooling")
    print("[PASS] Local verification tooling stays out of pinned dependencies and addressed sources")


def walk_rojo_nodes(node: object, path: str = "tree"):
    if isinstance(node, dict):
        yield path, node
        for key, value in node.items():
            if not key.startswith("$"):
                yield from walk_rojo_nodes(value, f"{path}.{key}")


def verify_rojo_project(project_file: str, data: dict) -> None:
    tree = data.get("tree")
    if not isinstance(tree, dict) or tree.get("$className") != "DataModel":
        fail(f"{project_file}: root tree must have $className == 'DataModel'")

    # 1. Forbid deprecated Workspace.FilteringEnabled anywhere in Rojo configs
    for node_path, node in walk_rojo_nodes(tree):
        props = node.get("$properties", {})
        if isinstance(props, dict) and "FilteringEnabled" in props:
            fail(
                f"{project_file}: deprecated property 'FilteringEnabled' found at {node_path}"
            )
        # Ensure HttpEnabled and RespectFilteringEnabled are NEVER misplaced on wrong services
        if isinstance(props, dict) and "HttpEnabled" in props:
            if node.get("$className") != "HttpService" or node_path != "tree.HttpService":
                fail(
                    f"{project_file}: 'HttpEnabled' misplaced on {node_path} (must be on tree.HttpService)"
                )
        if isinstance(props, dict) and "RespectFilteringEnabled" in props:
            if (
                node.get("$className") != "SoundService"
                or node_path != "tree.SoundService"
            ):
                fail(
                    f"{project_file}: 'RespectFilteringEnabled' misplaced on {node_path} (must be on tree.SoundService)"
                )

    # 2. Verify required security & service configurations on their exact services
    http_svc = tree.get("HttpService")
    if not isinstance(http_svc, dict) or http_svc.get("$className") != "HttpService":
        fail(f"{project_file}: missing HttpService ($className='HttpService')")
    http_props = http_svc.get("$properties", {})
    if not isinstance(http_props, dict) or http_props.get("HttpEnabled") is not False:
        fail(f"{project_file}: HttpService.$properties.HttpEnabled must be explicitly false")

    sound_svc = tree.get("SoundService")
    if not isinstance(sound_svc, dict) or sound_svc.get("$className") != "SoundService":
        fail(f"{project_file}: missing SoundService ($className='SoundService')")
    sound_props = sound_svc.get("$properties", {})
    if (
        not isinstance(sound_props, dict)
        or sound_props.get("RespectFilteringEnabled") is not True
    ):
        fail(
            f"{project_file}: SoundService.$properties.RespectFilteringEnabled must be explicitly true"
        )

    sss = tree.get("ServerScriptService")
    if not isinstance(sss, dict) or sss.get("$className") != "ServerScriptService":
        fail(f"{project_file}: missing ServerScriptService ($className='ServerScriptService')")
    sss_props = sss.get("$properties", {})
    if not isinstance(sss_props, dict) or sss_props.get("LoadStringEnabled") is not False:
        fail(
            f"{project_file}: ServerScriptService.$properties.LoadStringEnabled must be explicitly false"
        )

    ws = tree.get("Workspace")
    if not isinstance(ws, dict) or ws.get("$className") != "Workspace":
        fail(f"{project_file}: missing Workspace ($className='Workspace')")
    ws_props = ws.get("$properties", {})
    if not isinstance(ws_props, dict) or ws_props.get("StreamingEnabled") is not True:
        fail(f"{project_file}: Workspace.$properties.StreamingEnabled must be explicitly true")

    # 3. Verify all $path entries resolve to real directories/files in repository (except gitignored Packages when run pre-wally)
    for node_path, node in walk_rojo_nodes(tree):
        rel_path = node.get("$path")
        if isinstance(rel_path, str) and rel_path != "Packages":
            if not os.path.exists(rel_path):
                fail(f"{project_file}: {node_path}.$path '{rel_path}' does not exist")


def main() -> None:
    os.chdir(ROOT)

    # 1. Validate JSON configs & Rojo service configuration
    for jf in JSON_CONFIG_FILES:
        if not os.path.isfile(jf):
            fail(f"Missing required JSON config: {jf}")
        with open(jf, "r", encoding="utf-8") as f:
            data = json.load(f)
        if jf == ".luaurc" and data.get("languageMode") != "strict":
            fail(".luaurc must set languageMode = 'strict'")
        if jf in ROJO_PROJECT_FILES:
            verify_rojo_project(jf, data)
        if jf == "default.project.json":
            raw = json.dumps(data)
            if "a-chassis" in raw.lower() or "achassis" in raw.lower():
                fail("A-Chassis must remain isolated from default.project.json in Phase 0")
    print(
        f"[PASS] Verified {len(JSON_CONFIG_FILES)} JSON configs & Rojo service rules "
        "(zero FilteringEnabled; HttpService.HttpEnabled=false; SoundService.RespectFilteringEnabled=true)"
    )

    # 2. Validate TOML configs & approved dependency lock
    parsed_toml = {}
    for tf in TOML_CONFIG_FILES:
        if not os.path.isfile(tf):
            fail(f"Missing required TOML config: {tf}")
        with open(tf, "rb") as f:
            parsed_toml[tf] = tomllib.load(f)

    wally_deps = parsed_toml["wally.toml"].get("dependencies", {})
    for key in wally_deps:
        if "fusion" in key.lower() or "fusion" in str(wally_deps[key]).lower():
            fail("Fusion must NOT be installed alongside Vide")
    if wally_deps != APPROVED_WALLY_DEPS:
        fail(f"Unapproved or mismatched Wally dependencies: {wally_deps} != {APPROVED_WALLY_DEPS}")
    for extra_sec in ("server-dependencies", "dev-dependencies"):
        if parsed_toml["wally.toml"].get(extra_sec):
            fail(f"Unexpected unapproved {extra_sec} in wally.toml")

    rokit_tools = parsed_toml["rokit.toml"].get("tools", {})
    if rokit_tools != APPROVED_ROKIT_TOOLS:
        fail(f"Mismatched Rokit tools: {rokit_tools} != {APPROVED_ROKIT_TOOLS}")
    print("[PASS] Verified TOML manifests & strict dependency whitelist (zero Fusion / unapproved deps)")

    # 3. Verify third-party licenses & modification disclosure records
    for lf in REQUIRED_LICENSE_FILES:
        if not os.path.isfile(lf) or os.path.getsize(lf) < 100:
            fail(f"Missing or incomplete license/provenance file: {lf}")
    print(f"[PASS] Verified {len(REQUIRED_LICENSE_FILES)} third-party license & provenance files")

    # 4. Enforce --!strict header & A-Chassis isolation on all authored src/ modules
    authored_count = 0
    for dirpath, _, filenames in sorted(os.walk("src")):
        norm_dir = dirpath.replace("\\", "/")
        if "/Vendor" in norm_dir:
            continue
        for fn in sorted(filenames):
            if not fn.endswith((".luau", ".lua")):
                continue
            full = os.path.join(norm_dir, fn).replace("\\", "/")
            with open(full, "r", encoding="utf-8") as f:
                lines = f.readlines()
            if not lines or lines[0].strip() != "--!strict":
                fail(f"Authored Luau module missing '--!strict' on line 1: {full}")
            code_only = "\n".join(
                ln for ln in lines if not ln.lstrip().startswith("--")
            )
            if re.search(r"require\s*\(.*(?:AChassisVendor|a-chassis)", code_only, re.IGNORECASE):
                fail(f"Authored gameplay module breaks A-Chassis isolation: {full}")
            authored_count += 1
    print(f"[PASS] Verified '--!strict' header & A-Chassis isolation across {authored_count} authored modules")

    verify_no_local_host_dependency()


if __name__ == "__main__":
    main()
