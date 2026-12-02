#!/usr/bin/env python3
"""Compare two command catalogs emitted by Screens --list-commands."""
import argparse
import json
import re
from pathlib import Path


def read_catalog(path):
    definitions = json.loads(path.read_text())
    by_name = {tool["name"]: tool for tool in definitions}
    if len(by_name) != len(definitions):
        raise ValueError(f"Duplicate command name in {path}")
    return by_name


def compare_schema(old, new, path, inputs, issues):
    def flag(message):
        issues.append(f"{path}: {message}")

    if old.get("type") != new.get("type"):
        flag("changed value type")
    old_props, new_props = old.get("properties", {}), new.get("properties", {})
    for key in sorted(old_props.keys() - new_props.keys()):
        flag(f"removed field {key}")
    old_required, new_required = set(old.get("required", [])), set(new.get("required", []))
    changed = new_required - old_required if inputs else old_required - new_required
    for key in sorted(changed):
        flag(f"{key} is now required" if inputs else f"{key} is no longer guaranteed")
    old_values, new_values = old.get("enum"), new.get("enum")
    if inputs and new_values is not None and (old_values is None or set(old_values) - set(new_values)):
        flag("narrower accepted values")
    if inputs:
        if new.get("minimum", -float("inf")) > old.get("minimum", -float("inf")):
            flag("increased minimum")
        if new.get("maximum", float("inf")) < old.get("maximum", float("inf")):
            flag("decreased maximum")
    for key in sorted(old_props.keys() & new_props.keys()):
        compare_schema(old_props[key], new_props[key], f"{path}.{key}", inputs, issues)
    if "items" in old or "items" in new:
        compare_schema(old.get("items", {}), new.get("items", {}), f"{path}[]", inputs, issues)


def main():
    args = argparse.ArgumentParser(description=__doc__)
    args.add_argument("before", type=Path)
    args.add_argument("after", type=Path)
    args.add_argument("--native-sources", type=Path, help="Check literal native command calls in this Swift source directory.")
    args.add_argument("--additional-catalog", type=Path, action="append", default=[],
                      help="Also accept commands from another platform when checking shared sources.")
    paths = args.parse_args()
    before, after = read_catalog(paths.before), read_catalog(paths.after)
    issues = [f"Removed command {key}" for key in sorted(before.keys() - after.keys())]
    for key in sorted(after.keys() - before.keys()):
        print(f"Added {key}")
    for key in sorted(before.keys() & after.keys()):
        for field in ("inputSchema", "outputSchema"):
            compare_schema(before[key].get(field, {}), after[key].get(field, {}),
                           f"{key}.{field}", field == "inputSchema", issues)
    if paths.native_sources:
        if not paths.native_sources.is_dir():
            args.error("--native-sources must be a directory")
        available = set(after)
        for catalog in paths.additional_catalog:
            available.update(read_catalog(catalog))
        literal = re.compile(r'(?:\b(?:perform|performAsync|run|execute)|\.command)\s*\(\s*"([a-z][a-z0-9_]+)"')
        used = set()
        for source in sorted(paths.native_sources.rglob("*.swift")):
            contents = source.read_text()
            for match in literal.finditer(contents):
                name = match.group(1)
                used.add(name)
                if name not in available:
                    line = contents.count("\n", 0, match.start()) + 1
                    issues.append(f"{source}:{line}: no registered command named {name}")
        print(f"Checked {len(used)} distinct literal command calls from native sources.")
    for issue in issues:
        print(issue)
    print(f"Compared {len(before)} and {len(after)} registered commands.")
    return bool(issues)


if __name__ == "__main__":
    raise SystemExit(main())
