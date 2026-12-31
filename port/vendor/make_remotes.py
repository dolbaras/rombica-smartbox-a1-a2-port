#!/usr/bin/env python3
"""Remote control tables of the port: as many remotes as possible in every image.

The kernel keeps one key map per NEC custom code (a later one replaces it), so there is one built-in
table per code, merged from all sources. A source earlier in the list wins: its keys and its mouse
mode are kept, later sources only add scancodes that are still free. Order:
  1. the Rombica remotes (port/remotes/) and SlimBOX's remote.tab1..5
  2. the key maps of the device tree (the kernel loads them, remotecfg would replace them)
  3. the CoreELEC collection of Amlogic remotes (github.com/CoreELEC/remotes, AmRemote/, CC0)
On the S905X images (the Rombica A1 is one) the A1 remote comes before SlimBOX's "A95X" one; both
use code 0xdf00 and differ in one scancode (0x48: the A1 mouse key, "down" on the A95X).
Every remote is also written as its own table (etc/rombica_port/remotes/), for
/data/vendor/remote/user.tab.

usage: make_remotes.py <s905l2|s905x> <SlimBOX tab dir> <_aml_dtb> <CoreELEC remotes> <A2 tab>
                       <A1 tab> <keylayout.kl> <out vendor overlay dir>
"""
import gzip
import os
import re
import subprocess
import sys

# remotecfg field <- the names used by the CoreELEC (amremote) files
MOUSE = {"fn_key_scancode": "fn_key_scancode",
         "cursor_left_scancode": "left_key_scancode",
         "cursor_right_scancode": "right_key_scancode",
         "cursor_up_scancode": "up_key_scancode",
         "cursor_down_scancode": "down_key_scancode",
         "cursor_ok_scancode": "ok_key_scancode"}
# Linux key codes used by Kodi-oriented and DTB tables that the port's key layout does not list ->
# the listed code with the same meaning
ANDROID = {172: 102,   # HOMEPAGE -> HOME
           174: 158,   # EXIT -> BACK
           223: 158,   # CANCEL -> BACK
           352: 97,    # OK
           353: 97,    # SELECT
           111: 14,    # DELETE
           141: 395,   # SETUP -> SETTINGS
           171: 395,   # CONFIG
           164: 119,   # PLAYPAUSE
           207: 119,   # PLAY
           201: 119,   # PAUSECD
           163: 123,   # NEXTSONG
           165: 122,   # PREVIOUSSONG
           208: 120,   # FASTFORWARD
           159: 120,   # FORWARD
           168: 121,   # REWIND
           166: 128,   # STOPCD
           138: 133,   # HELP -> INFO
           358: 133,   # INFO
           362: 62,    # PROGRAM -> GUIDE
           365: 62,    # EPG
           402: 177,   # CHANNELUP
           403: 178,   # CHANNELDOWN
           142: 116,   # SLEEP -> POWER
           512: 11, 513: 2, 514: 3, 515: 4, 516: 5,
           517: 6, 518: 7, 519: 8, 520: 9, 521: 10}   # NUMERIC_0..9


def number(text):
    return int(text, 0)


def parse_tab(path):
    """A remotecfg table or a CoreELEC amremote remote.conf; None if it has no code or keys."""
    fields, keys, in_keys = {}, {}, False
    with open(path, encoding="utf-8", errors="replace") as f:
        for line in f:
            line = line.split("#", 1)[0].strip()
            if not line:
                continue
            if line in ("key_begin", "key_end"):
                in_keys = line == "key_begin"
                continue
            if in_keys:
                part = line.split()
                try:
                    scancode, keycode = number(part[0]), number(part[1])
                except (IndexError, ValueError):
                    continue
                if 0 <= scancode <= 0xff and 0 < keycode < 0x300:
                    keys.setdefault(scancode, keycode)
                continue
            name, sep, value = line.partition("=")
            if sep:
                fields[name.strip()] = value.strip()
    try:
        if "custom_code" in fields:
            code = number(fields["custom_code"])
            mouse = {k: number(fields[k]) for k in MOUSE if k in fields}
        else:                                  # amremote: custom code in the upper 16 bits
            code = number(fields["factory_code"]) >> 16
            mouse = {k: number(fields[v]) for k, v in MOUSE.items() if v in fields}
    except (KeyError, ValueError):
        return None
    if not keys or not 0 < code <= 0xffff:
        return None
    return {"code": code, "name": fields.get("custom_name", "")[:40], "keys": keys, "mouse": mouse}


def dtb_maps(path):
    with open(path, "rb") as f:
        data = f.read()
    if data[:2] == b"\x1f\x8b":
        data = gzip.decompress(data)
    at = data.find(b"\xd0\x0d\xfe\xed")          # first device tree of the container
    if at < 0:
        sys.exit("no device tree in " + path)
    size = int.from_bytes(data[at + 4:at + 8], "big")
    dts = subprocess.run(["dtc", "-q", "-I", "dtb", "-O", "dts", "-"], input=data[at:at + size],
                         capture_output=True, check=True).stdout.decode()
    maps = []
    for node in re.findall(r"\{([^{}]*\bmapname = [^{}]*)\}", dts):
        name = re.search(r'mapname = "([^"]*)"', node)
        code = re.search(r"customcode = <(0x[0-9a-f]+)>", node)
        keymap = re.search(r"keymap = <([^>]*)>", node)
        if not (name and code and keymap):
            continue
        keys = {}
        for word in keymap.group(1).split():
            v = int(word, 16)
            if v >> 16 <= 0xff and v & 0xffff:
                keys.setdefault(v >> 16, v & 0xffff)
        maps.append({"code": int(code.group(1), 16), "name": name.group(1)[:40], "keys": keys,
                     "mouse": {}})
    return maps


def translate(table, known):
    table["keys"] = {s: (k if k in known else ANDROID.get(k, k)) for s, k in table["keys"].items()}
    return table


def write_tab(path, table, comment):
    lines = ["# " + comment, "custom_name = " + (table["name"] or "remote-0x%04x" % table["code"]),
             "custom_code = 0x%04x" % table["code"], "release_delay = 80", ""]
    lines += ["%s = 0x%02x" % (k, table["mouse"][k]) for k in MOUSE if k in table["mouse"]]
    lines += ["", "key_begin"]
    lines += ["\t0x%02x %d" % item for item in table["keys"].items()]
    lines += ["key_end", ""]
    with open(path, "w", encoding="utf-8") as f:
        f.write("\n".join(lines))


def main():
    if len(sys.argv) != 9 or sys.argv[1] not in ("s905l2", "s905x"):
        sys.exit(__doc__)
    soc, slimbox, dtb, collection, a2_tab, a1_tab, layout, out = sys.argv[1:]
    with open(layout, encoding="utf-8") as f:
        known = {int(m) for m in re.findall(r"^key\s+(\d+)", f.read(), re.M)}

    def required(path):
        table = parse_tab(path)
        if not table:
            sys.exit("not a remote table: " + path)
        return table

    a2, a1 = required(a2_tab), required(a1_tab)
    slim = [required(os.path.join(slimbox, "remote.tab%d" % n)) for n in range(1, 6)]
    a95x = next(t for t in slim if t["code"] == a1["code"])
    ours = [a2, a1] if soc == "s905x" else [a2]
    sources = ours + slim + ([a1] if soc == "s905l2" else [])
    sources += [translate(t, known) for t in dtb_maps(dtb)]

    library = {"rombica_a2": a2, "rombica_a1": a1, "a95x": a95x}
    base = os.path.join(collection, "AmRemote")
    for directory, subdirs, files in os.walk(base):
        subdirs.sort()
        for name in sorted(files):
            if not name.endswith(".conf"):
                continue
            table = parse_tab(os.path.join(directory, name))
            if not table:
                continue
            title = os.path.relpath(directory, base)
            table = translate(table, known)
            slug = re.sub(r"[^a-z0-9]+", "_", title.lower()).strip("_")
            table["name"] = slug[:40]
            while slug in library:
                slug += "_" + re.sub(r"\W", "", name[:-5].lower())
            library[slug] = table
            sources.append(table)

    merged = {}
    for t in sources:
        m = merged.get(t["code"])
        if m is None:
            merged[t["code"]] = {"code": t["code"], "name": t["name"], "keys": dict(t["keys"]),
                                 "mouse": dict(t["mouse"])}
        else:
            for scancode, keycode in t["keys"].items():
                m["keys"].setdefault(scancode, keycode)

    if max(len(t["keys"]) for t in merged.values()) > 256:     # MAX_KEYMAP_SIZE of the driver
        sys.exit("a merged table has more than 256 keys")
    etc = os.path.join(out, "etc")
    remotes = os.path.join(etc, "rombica_port", "remotes")
    os.makedirs(remotes, exist_ok=True)
    os.makedirs(os.path.join(etc, "init"), exist_ok=True)
    # remote.tab1..6 keep their codes (SlimBOX's services remotecfg1..6 read them), then the rest
    order = [t["code"] for t in slim] + [a2["code"]]
    order += sorted(set(merged) - set(order))
    rc = ["# Built-in remote tables beyond SlimBOX's remotecfg1..6 (vendor/make_remotes.py)."]
    for n, code in enumerate(order, 1):
        write_tab(os.path.join(etc, "remote.tab%d" % n), merged[code],
                  "merged by the port's vendor/make_remotes.py, custom code 0x%04x" % code)
        if n > 6:
            rc += ["service remotecfg%d /vendor/bin/remotecfg -t /vendor/etc/remote.tab%d" % (n, n),
                   "    class core", "    oneshot", ""]
    with open(os.path.join(etc, "init", "rombica_remotes.rc"), "w", encoding="utf-8") as f:
        f.write("\n".join(rc))
    for slug, table in library.items():
        write_tab(os.path.join(remotes, slug + ".tab"), table, "single remote: " + slug)
    biggest = max(len(t["keys"]) for t in merged.values())
    print("largest table: %d keys" % biggest)
    missing = sorted({k for t in merged.values() for k in t["keys"].values()} - known - {388})
    print("remotes: %d codes, %d single tables, %d keys; key codes not in the layout: %s"
          % (len(order), len(library), sum(len(t["keys"]) for t in merged.values()),
             " ".join(map(str, missing)) or "none"))


if __name__ == "__main__":
    main()
