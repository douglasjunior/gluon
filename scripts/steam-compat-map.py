#!/usr/bin/env python3
"""Offline edit of the "CompatToolMapping" block in Steam's config.vdf (Steam must NOT be running).

  steam-compat-map.py [--config FILE] [--backup-dir DIR] [--rename OLD=NEW]... [--set-default ID]

--rename OLD=NEW   every mapping whose tool name is exactly OLD gets name NEW (everything else is untouched)
--set-default ID   sets the global Steam Play mapping (app "0", priority 75) to ID; Steam applies it only to
                   titles without a native macOS build (the "Default" entry of the compatibility picker)
The file is backed up first and only the touched lines change; the rest stays byte-identical."""
import argparse, os, re, shutil, subprocess, sys, time

p = argparse.ArgumentParser()
p.add_argument("--config", default=os.path.expanduser("~/Library/Application Support/Steam/config/config.vdf"))
p.add_argument("--backup-dir", default=os.path.expanduser("~/Library/Application Support/gluon/backups"))
p.add_argument("--rename", action="append", default=[])
p.add_argument("--set-default")
a = p.parse_args()

if subprocess.call(["pgrep", "-x", "steam_osx"], stdout=subprocess.DEVNULL) == 0:
    sys.exit("steam-compat-map: Steam is running; quit it first (it rewrites config.vdf on exit).")
renames = dict(r.split("=", 1) for r in a.rename)
text = open(a.config, encoding="utf-8", newline="").read()
lines = text.split("\n")

start = next((i for i, l in enumerate(lines) if l.strip() == '"CompatToolMapping"'), None)
if start is None:
    sys.exit("steam-compat-map: no CompatToolMapping block in %s" % a.config)
# find the block's closing brace
depth, end = 0, None
for i in range(start + 1, len(lines)):
    s = lines[i].strip()
    if s == "{":
        depth += 1
    elif s == "}":
        depth -= 1
        if depth == 0:
            end = i
            break
indent = re.match(r"\t*", lines[start]).group(0)
changed = []
current, zero_seen = None, False
for i in range(start + 2, end):
    m = re.match(r'^\t*"(\d+)"\s*$', lines[i])
    if m and len(lines[i]) - len(lines[i].lstrip("\t")) == len(indent) + 1:
        current = m.group(1)
        zero_seen = zero_seen or current == "0"
    m = re.match(r'^(\t*"name"\t+)"([^"]*)"\s*$', lines[i])
    if m and current is not None:
        old = m.group(2)
        if current == "0" and a.set_default:
            new = a.set_default
        else:
            new = renames.get(old, old)
        if new != old:
            lines[i] = '%s"%s"' % (m.group(1), new)
            changed.append("app %s: %s -> %s" % (current, old, new))
if a.set_default and not zero_seen:
    i1 = indent + "\t"
    block = [i1 + '"0"', i1 + "{", i1 + '\t"name"\t\t"%s"' % a.set_default, i1 + '\t"config"\t\t""',
             i1 + '\t"priority"\t\t"75"', i1 + "}"]
    lines[start + 2:start + 2] = block
    changed.append("app 0: (new) -> %s priority 75" % a.set_default)
if not changed:
    print("steam-compat-map: nothing to change")
    sys.exit(0)
os.makedirs(a.backup_dir, exist_ok=True)
bak = os.path.join(a.backup_dir, "config.vdf.%s" % time.strftime("%Y%m%d-%H%M%S"))
shutil.copy2(a.config, bak)
open(a.config, "w", encoding="utf-8", newline="").write("\n".join(lines))
print("steam-compat-map: backup %s" % bak)
for c in changed:
    print("  " + c)
