#!/usr/bin/env python3
"""BuckshotShell whole-pack converter (local only).

Reads the user's own Steam exe (embedded Godot 4.1.1 PCK), produces a
converted game.pck for the Godot 4.3 iOS shell:
  - BC textures (DXT1/DXT5/DXT_RA_AS_RG/BPTC) -> ASTC ctex
    NOTE: Godot 4.3 Image::Format only exposes ASTC 4x4 and 8x8
    (no 6x6), so: 4x4 for UI/text/small/normal-map textures,
    8x8 for large (>=1024px) non-UI albedo textures.
  - project.binary patched: Mobile renderer, 960x540 keep-letterbox, touch emulation,
    Steam stub + touch overlay autoloads injected (_shell/).
  - .import remaps updated .s3tc/.bptc -> .astc.
Output stays under game-source/converted/. Never upload the output.
"""
import os, sys, struct, hashlib, json, math, subprocess, time, re
import concurrent.futures
import numpy as np
from PIL import Image

ROOT = os.path.expanduser("~/workspace/buckshot-ios-shell")
EXE = os.environ.get("BUCKSHOT_EXE",
                     os.path.join(ROOT, "game-source/Buckshot Roulette.exe"))
OUTDIR = os.environ.get("BUCKSHOT_OUTDIR",
                        os.path.join(ROOT, "game-source/converted"))
WORK = os.path.join(OUTDIR, "work")
ASTCENC = os.environ.get("ASTCENC", "/tmp/s1/bin/astcenc-sse4.1")
GODOT = os.environ.get("GODOT", "/tmp/s1/Godot_v4.3-stable_linux.x86_64")

FMT_DXT1, FMT_DXT5, FMT_DXT_RA_AS_RG, FMT_BPTC_RGBFU = 17, 19, 34, 24
FMT_ASTC_4x4, FMT_ASTC_8x8 = 35, 37
UI_KEYWORDS = ("ui", "menu", "text", "font", "icon", "cursor", "logo",
               "checkmark", "hud", "button", "indicator", "label", "title")

# ---------------- PCK ----------------
def parse_pck(data):
    size = len(data)
    off = struct.unpack('<Q', data[size-12:size-4])[0]
    start = size - 12 - off
    magic, ver, maj, mi, pat, flags, file_base = struct.unpack(
        '<4sIIIIIQ', data[start:start+32])
    assert magic == b'GDPC', magic
    pos = start + 32 + 64
    count = struct.unpack('<I', data[pos:pos+4])[0]; pos += 4
    files = []
    for _ in range(count):
        plen = struct.unpack('<I', data[pos:pos+4])[0]; pos += 4
        path = data[pos:pos+plen].rstrip(b'\x00').decode(); pos += plen
        foff, fsize = struct.unpack('<QQ', data[pos:pos+16]); pos += 16
        md5 = data[pos:pos+16]; pos += 16
        fflags = struct.unpack('<I', data[pos:pos+4])[0]; pos += 4
        files.append(dict(path=path, off=file_base+foff, size=fsize,
                          md5=md5, flags=fflags))
    return files

def write_pck(out_path, entries):
    """entries: list of (res_path, bytes). GDPC v2, engine 4.3.0."""
    # directory size first (offsets are relative to file_base)
    dir_size = 32 + 64 + 4
    for path, blob in entries:
        dir_size += 4 + len(path.encode()) + 16 + 16 + 4
    file_base = dir_size
    with open(out_path, 'wb') as f:
        f.write(struct.pack('<4sIIIIIQ', b'GDPC', 2, 4, 3, 0, 0, file_base))
        f.write(b'\x00' * 64)
        f.write(struct.pack('<I', len(entries)))
        offset = 0
        for path, blob in entries:
            pb = path.encode()
            f.write(struct.pack('<I', len(pb))); f.write(pb)
            f.write(struct.pack('<QQ', offset, len(blob)))
            f.write(hashlib.md5(blob).digest())
            f.write(struct.pack('<I', 0))
            offset += len(blob)
        assert f.tell() == file_base
        for path, blob in entries:
            f.write(blob)
        # Godot main-pack trailer is not needed for load_resource_pack,
        # but harmless: magic + offset back to header.
        f.write(struct.pack('<I', 0x43504447))  # 'GDPC' LE marker value
    return os.path.getsize(out_path)

# ---------------- BC decode (numpy) ----------------
def _rgb565(c):
    r = ((c >> 11) & 31).astype(np.uint16); g = ((c >> 5) & 63).astype(np.uint16); b = (c & 31).astype(np.uint16)
    r = (r << 3) | (r >> 2); g = (g << 2) | (g >> 4); b = (b << 3) | (b >> 2)
    return np.stack([r, g, b], -1).astype(np.float32)

def _bc_color_blocks(blocks, punch_alpha):
    """blocks: (N,8) uint8 color block. Returns (N,4,4,4) uint8 RGBA."""
    c0 = blocks[:, 0].astype(np.uint16) | (blocks[:, 1].astype(np.uint16) << 8)
    c1 = blocks[:, 2].astype(np.uint16) | (blocks[:, 3].astype(np.uint16) << 8)
    idx = np.zeros((len(blocks), 16), np.uint8)
    for i in range(4):
        byte = blocks[:, 4+i].astype(np.uint16)
        for j in range(4):
            idx[:, i*4+j] = (byte >> (2*j)) & 3
    col0, col1 = _rgb565(c0), _rgb565(c1)
    pal = np.zeros((len(blocks), 4, 4), np.float32)
    pal[:, 0, :3] = col0; pal[:, 1, :3] = col1
    gt = c0 > c1
    pal[gt, 2, :3] = (2*col0[gt] + col1[gt]) / 3
    pal[gt, 3, :3] = (col0[gt] + 2*col1[gt]) / 3
    pal[~gt, 2, :3] = (col0[~gt] + col1[~gt]) / 2
    pal[~gt, 3, :3] = 0
    pal[:, :, 3] = 255
    if punch_alpha:
        pal[~gt, 3, 3] = 0
    out = pal[np.arange(len(blocks))[:, None], idx]
    return out.reshape(-1, 4, 4, 4).clip(0, 255).astype(np.uint8)

def _bc_alpha_block(blocks):
    """blocks: (N,8) BC4-style alpha. Returns (N,4,4) uint8."""
    a0 = blocks[:, 0].astype(np.float32); a1 = blocks[:, 1].astype(np.float32)
    bits = np.zeros(len(blocks), np.uint64)
    for i in range(6):
        bits |= blocks[:, 2+i].astype(np.uint64) << (8*i)
    idx = np.zeros((len(blocks), 16), np.uint8)
    for i in range(16):
        idx[:, i] = (bits >> (3*i)) & 7
    pal = np.zeros((len(blocks), 8), np.float32)
    pal[:, 0] = a0; pal[:, 1] = a1
    gt = a0 > a1
    for k in range(2, 8):
        pal[gt, k] = ((8-k)*a0[gt] + (k-1)*a1[gt]) / 7
    for k in range(2, 6):
        pal[~gt, k] = ((6-k)*a0[~gt] + (k-1)*a1[~gt]) / 5
    pal[~gt, 6] = 0; pal[~gt, 7] = 255
    out = pal[np.arange(len(blocks))[:, None], idx]
    return out.reshape(-1, 4, 4).clip(0, 255).astype(np.uint8)

def decode_bc(data, w, h, fmt):
    bw, bh = math.ceil(w/4), math.ceil(h/4)
    if fmt == FMT_DXT1:
        blocks = np.frombuffer(data[:bw*bh*8], np.uint8).reshape(-1, 8)
        img = _bc_color_blocks(blocks, punch_alpha=True)
    elif fmt == FMT_DXT5:
        blocks = np.frombuffer(data[:bw*bh*16], np.uint8).reshape(-1, 16)
        img = _bc_color_blocks(blocks[:, 8:], punch_alpha=False)
        img[:, :, :, 3] = _bc_alpha_block(blocks[:, :8])
    elif fmt == FMT_DXT_RA_AS_RG:
        # DXT5 layout, NOT BC5: normal X in color block R, Y in
        # alpha block (Godot "RA as RG"). v<=13 decoded both
        # halves as alpha blocks -> G garbage (mean ~22), B=0,
        # black blotchy lighting (shotgun worst). Rebuild Z.
        blocks = np.frombuffer(data[:bw*bh*16], np.uint8).reshape(-1, 16)
        color = _bc_color_blocks(blocks[:, 8:], punch_alpha=False)
        img = np.zeros((len(blocks), 4, 4, 4), np.uint8)
        img[:, :, :, 0] = color[:, :, :, 0]
        img[:, :, :, 1] = _bc_alpha_block(blocks[:, :8])
        x = img[:, :, :, 0].astype(np.float32) / 255.0 * 2 - 1
        y = img[:, :, :, 1].astype(np.float32) / 255.0 * 2 - 1
        z = np.sqrt(np.clip(1.0 - x * x - y * y, 0.0, 1.0))
        img[:, :, :, 2] = ((z * 0.5 + 0.5) * 255).astype(np.uint8)
        img[:, :, :, 3] = 255
    else:
        raise ValueError(f"unsupported fmt {fmt}")
    img = img.reshape(bh, bw, 4, 4, 4).transpose(0, 2, 1, 3, 4)
    return img.reshape(bh*4, bw*4, 4)[:h, :w]

# ---------------- ctex ----------------
def parse_ctex(d):
    assert d[:4] == b'GST2'
    ver, w, h, flags = struct.unpack('<4I', d[4:20])
    w2, h2 = struct.unpack('<2H', d[40:44])
    mips, fmt = struct.unpack('<2I', d[44:52])
    return dict(ver=ver, w=w, h=h, flags=flags, w2=w2, h2=h2,
                mips=mips, fmt=fmt, header=d[:52], payload=d[52:])

def astc_encode(img_rgba, block, tmpbase):
    """img: PIL RGBA. Returns raw ASTC blocks."""
    png = tmpbase + ".png"; astc = tmpbase + ".astc"
    img_rgba.save(png)
    subprocess.run([ASTCENC, "-cl", png, astc, f"{block}x{block}",
                    "-fast", "-silent"], check=True,
                   stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
    raw = open(astc, 'rb').read()[16:]
    os.unlink(png); os.unlink(astc)
    return raw

def choose_block(path, w, h, fmt):
    """4x4: UI/text/small/normal. 8x8: large non-UI albedo only."""
    p = path.lower()
    if fmt == FMT_DXT_RA_AS_RG:
        return 4, "normal-map"
    if max(w, h) <= 256:
        return 4, "small<=256"
    if any(k in p for k in UI_KEYWORDS):
        return 4, "ui-keyword"
    if max(w, h) >= 1024:
        return 8, "large-albedo"
    return 4, "mid"

def convert_texture(path, blob, tmpdir):
    """Returns (new_blob, info) or (None, reason) if keep original."""
    if blob[:4] != b'GST2':
        return None, "no-gst2-header"
    c = parse_ctex(blob)
    if c['fmt'] in (4, 5, 0):  # RGB8/RGBA8/L8 uncompressed: iOS OK
        return None, f"uncompressed-fmt{c['fmt']}"
    if c['fmt'] not in (FMT_DXT1, FMT_DXT5, FMT_DXT_RA_AS_RG, FMT_BPTC_RGBFU):
        return None, f"unknown-fmt{c['fmt']}"
    block, why = choose_block(path, c['w'], c['h'], c['fmt'])
    if c['fmt'] == FMT_BPTC_RGBFU:
        img = decode_bptc_via_godot(path, blob, tmpdir)
    else:
        img = decode_bc(c['payload'], c['w2'], c['h2'], c['fmt'])
    # mip chain from padded dims, matching original mip count
    levels = []
    cur = Image.fromarray(img, 'RGBA')
    for i in range(c['mips'] + 1):
        mw = max(1, c['w2'] >> i); mh = max(1, c['h2'] >> i)
        lvl = cur if i == 0 else cur.resize((mw, mh), Image.LANCZOS)
        levels.append(lvl)
    tmpbase = os.path.join(tmpdir, hashlib.md5(path.encode()).hexdigest())
    payload = b''.join(astc_encode(lvl, block, tmpbase) for lvl in levels)
    header = bytearray(c['header'])
    struct.pack_into('<I', header, 48, FMT_ASTC_4x4 if block == 4 else FMT_ASTC_8x8)
    return bytes(header) + payload, f"fmt{c['fmt']}->{block}x{block}({why}) {c['w']}x{c['h']} mips{c['mips']}"

def decode_bptc_via_godot(path, blob, tmpdir):
    """Single HDR BPTC texture: BC6H decode clamped to RGBA8.
    Prefer texture2ddecoder (no Godot needed); fall back to Godot."""
    try:
        import texture2ddecoder
        c = parse_ctex(blob)
        payload = blob[52:52 + c['w2'] * c['h2']]  # BC6H: 1 byte/px
        out = texture2ddecoder.decode_bc6(payload, c['w2'], c['h2'])
        return np.frombuffer(out, dtype=np.uint8).reshape(c['h2'], c['w2'], 4).copy()
    except ImportError:
        pass
    proj = os.path.join(tmpdir, "bptc_proj"); os.makedirs(proj, exist_ok=True)
    open(os.path.join(proj, "tex.ctex"), 'wb').write(blob)
    open(os.path.join(proj, "project.godot"), 'w').write(
        'config_version=5\n[application]\nconfig/name="bptc"\n')
    script = os.path.join(proj, "dec.gd")
    open(script, 'w').write(
        'extends SceneTree\nfunc _init():\n'
        '\tvar t = load("res://tex.ctex")\n'
        '\tvar img = t.get_image()\n'
        '\timg.convert(Image.FORMAT_RGBA8)\n'
        '\timg.save_png("res://out.png")\n\tquit()\n')
    subprocess.run([GODOT, "--headless", "--path", proj, "-s", "dec.gd"],
                   check=True, capture_output=True, timeout=120)
    return np.array(Image.open(os.path.join(proj, "out.png")).convert('RGBA'))

def fix_import_text(txt):
    """Rewrite a VRAM texture .import remap for the converted pack.

    Root cause of the device v6 failure (2026-12-25): renaming the
    target .s3tc.ctex -> .astc.ctex is not enough. Godot's
    ResourceFormatImporter only uses a path.<feature>= line when
    OS.has_feature(feature) is true; iOS has "etc2", not "s3tc" or
    "bptc", so every VRAM texture resolved to an empty path and
    failed instantly, while lossless (plain path=) textures loaded.
    The mobile variant key is path.etc2 even when the payload file
    is .astc.ctex. A plain path= fallback after it covers platforms
    with neither feature (first matching line wins)."""
    txt = txt.replace('.s3tc.ctex', '.astc.ctex').replace(
        '.bptc.ctex', '.astc.ctex')
    out = []
    for line in txt.split('\n'):
        key = next((k for k in ('path.s3tc=', 'path.bptc=')
                    if line.startswith(k)), None)
        if key and '.astc.ctex' in line:
            value = line[len(key):]
            out.append('path.etc2=' + value)
            out.append('path=' + value)
        elif '"s3tc_bptc"' in line:
            out.append(line.replace('"s3tc_bptc"', '"etc2_astc"'))
        else:
            out.append(line)
    return '\n'.join(out)

# ---------------- project.binary (ECFG) ----------------
def _variant(v):
    if isinstance(v, bool):
        return struct.pack('<II', 1, 1 if v else 0)
    if isinstance(v, int):
        return struct.pack('<Ii', 2, v)
    if isinstance(v, str):
        b = v.encode(); pad = (4 - len(b) % 4) % 4
        return struct.pack('<II', 4, len(b)) + b + b'\x00' * pad
    if isinstance(v, (list, tuple)):  # PackedStringArray
        out = struct.pack('<II', 34, len(v))
        for s in v:
            b = s.encode(); pad = (4 - len(b) % 4) % 4
            out += struct.pack('<I', len(b)) + b + b'\x00' * pad
        return out
    raise TypeError(v)

def patch_project_binary(blob):
    assert blob[:4] == b'ECFG'
    count = struct.unpack('<I', blob[4:8])[0]; pos = 8
    entries = []
    for _ in range(count):
        kl = struct.unpack('<I', blob[pos:pos+4])[0]; pos += 4
        key = blob[pos:pos+kl].decode(); pos += kl
        vl = struct.unpack('<I', blob[pos:pos+4])[0]; pos += 4
        entries.append([key, blob[pos:pos+vl]]); pos += vl
    def setk(k, v):
        for e in entries:
            if e[0] == k:
                e[1] = _variant(v); return
        entries.append([k, _variant(v)])
    setk("application/config/features", ["4.3", "Mobile"])
    # Original design resolution 960x540; expand fills 19.5:9
    # fullscreen (v10, user rejected v9 letterbox). The v8 strip was
    # the fixed-size viewblocker mask, stretched full-rect at runtime
    # by TouchOverlay; tap offset was stale hover raycast, patched
    # in InteractionManager below.
    setk("display/window/size/viewport_width", 960)
    setk("display/window/size/viewport_height", 540)
    setk("display/window/stretch/mode", "canvas_items")
    setk("display/window/stretch/aspect", "expand")
    # 3=Playback; default Ambient is silenced by the iOS silent switch.
    setk("audio/general/ios/session_category", 3)
    setk("display/window/handheld/orientation", 4)  # landscape
    setk("rendering/renderer/rendering_method", "mobile")
    setk("rendering/renderer/rendering_method.mobile", "mobile")
    setk("rendering/textures/vram_compression/import_etc2_astc", True)
    setk("input_devices/pointing/emulate_mouse_from_touch", True)
    setk("input_devices/pointing/emulate_touch_from_mouse", True)
    # Steam stub must exist before GlobalSteam _ready runs: autoload order
    # follows entry order, so insert Steam/TouchOverlay before GlobalVariables.
    idx = next(i for i, e in enumerate(entries) if e[0].startswith("autoload/"))
    entries[idx:idx] = [
        ["autoload/Steam", _variant("*res://_shell/steam_stub.gd")],
        ["autoload/TouchOverlay", _variant("*res://_shell/touch_overlay.gd")],
    ]
    out = bytearray(b'ECFG' + struct.pack('<I', len(entries)))
    for key, val in entries:
        kb = key.encode()
        out += struct.pack('<I', len(kb)) + kb
        out += struct.pack('<I', len(val)) + val
    return bytes(out)


# ---------------- project_config.json ----------------
# load_resource_pack() does NOT apply the pack's project settings, so
# the shell needs the input actions / audio bus layout / first-run
# settings defaults in a form it can apply itself. Extract them from
# project.binary here and ship as _shell/project_config.json in the
# pack. Input events are emitted as Godot var_to_str() strings; the
# shell restores them with str_to_var().
def _decode_variant(b, pos=0):
    raw = struct.unpack('<I', b[pos:pos+4])[0]; pos += 4
    t, wide = raw & 0xffff, bool(raw & 0x10000)
    if t == 0:
        return None, pos
    if t == 1:
        return bool(struct.unpack('<I', b[pos:pos+4])[0]), pos + 4
    if t == 2:
        return ((struct.unpack('<q', b[pos:pos+8])[0], pos + 8) if wide
                else (struct.unpack('<i', b[pos:pos+4])[0], pos + 4))
    if t == 3:
        return ((struct.unpack('<d', b[pos:pos+8])[0], pos + 8) if wide
                else (struct.unpack('<f', b[pos:pos+4])[0], pos + 4))
    if t in (4, 21, 22):  # String / StringName / NodePath
        ln = struct.unpack('<I', b[pos:pos+4])[0]; pos += 4
        return b[pos:pos+ln].decode(), pos + ln + ((4 - ln % 4) % 4)
    if t == 5:  # Vector2
        x, y = struct.unpack('<2f', b[pos:pos+8])
        return ('Vector2', x, y), pos + 8
    if t == 6:  # Vector2i
        x, y = struct.unpack('<2i', b[pos:pos+8])
        return ('Vector2i', x, y), pos + 8
    if t == 9:  # Vector3
        x, y, z = struct.unpack('<3f', b[pos:pos+12])
        return ('Vector3', x, y, z), pos + 12
    if t == 12:  # Color
        r, g, bl, a = struct.unpack('<4f', b[pos:pos+16])
        return ('Color', r, g, bl, a), pos + 16
    if t == 24:  # Object
        ln = struct.unpack('<I', b[pos:pos+4])[0]; pos += 4
        cls = b[pos:pos+ln].decode(); pos += ln + ((4 - ln % 4) % 4)
        n = struct.unpack('<I', b[pos:pos+4])[0]; pos += 4
        props = {}
        for _ in range(n):
            ln = struct.unpack('<I', b[pos:pos+4])[0]; pos += 4
            name = b[pos:pos+ln].decode(); pos += ln + ((4 - ln % 4) % 4)
            props[name], pos = _decode_variant(b, pos)
        return ('Object', cls, props), pos
    if t == 34:  # PackedStringArray
        n = struct.unpack('<I', b[pos:pos+4])[0]; pos += 4
        out = []
        for _ in range(n):
            ln = struct.unpack('<I', b[pos:pos+4])[0]; pos += 4
            out.append(b[pos:pos+ln].decode()); pos += ln + ((4 - ln % 4) % 4)
        return out, pos
    if t == 27:  # Dictionary
        n = struct.unpack('<I', b[pos:pos+4])[0]; pos += 4
        d = {}
        for _ in range(n):
            k, pos = _decode_variant(b, pos)
            d[k], pos = _decode_variant(b, pos)
        return d, pos
    if t == 28:  # Array
        n = struct.unpack('<I', b[pos:pos+4])[0]; pos += 4
        a = []
        for _ in range(n):
            v, pos = _decode_variant(b, pos)
            a.append(v)
        return a, pos
    raise ValueError(f"unsupported variant type {raw} at {pos}")

def _var_to_str(v):
    if v is None:
        return "null"
    if isinstance(v, bool):
        return "true" if v else "false"
    if isinstance(v, int):
        return str(v)
    if isinstance(v, float):
        return repr(v) if v != int(v) else f"{v:.1f}"
    if isinstance(v, str):
        return json.dumps(v, ensure_ascii=False)
    if isinstance(v, tuple) and v[0] == 'Object':
        props = ",".join(f"{json.dumps(k)}:{_var_to_str(val)}"
                         for k, val in v[2].items())
        return f"Object({v[1]},{props})" if props else f"Object({v[1]})"
    if isinstance(v, tuple):  # Vector2/Vector2i/Vector3/Color
        return "%s(%s)" % (v[0], ", ".join(_var_to_str(x) for x in v[1:]))
    raise TypeError(v)

def _project_binary_entries(blob):
    assert blob[:4] == b'ECFG'
    count = struct.unpack('<I', blob[4:8])[0]; pos = 8
    entries = {}
    for _ in range(count):
        kl = struct.unpack('<I', blob[pos:pos+4])[0]; pos += 4
        key = blob[pos:pos+kl].decode(); pos += kl
        vl = struct.unpack('<I', blob[pos:pos+4])[0]; pos += 4
        entries[key] = blob[pos:pos+vl]; pos += vl
    return entries

# OptionsManager indexes [0]=keyboard / [1]=controller events for these
# and reads user://buckshotroulette_options_12.shell; on first run the
# file is missing and its member-init defaults must not be Nil, which
# requires the actions below to exist with >=2 events each.
SETTINGS_INPUTMAP_ACTIONS = ["ui_accept", "ui_cancel", "ui_left",
    "ui_right", "ui_up", "ui_down", "reset", "exit game",
    "free look toggle"]

def build_project_config(project_binary_blob, pack_paths):
    raw = _project_binary_entries(project_binary_blob)
    actions = {}
    for key, val in raw.items():
        if not key.startswith("input/"):
            continue
        decoded, end = _decode_variant(val)
        assert end == len(val), key
        actions[key[6:]] = {
            "deadzone": decoded.get("deadzone", 0.5),
            "events": [_var_to_str(e) for e in decoded.get("events", [])],
        }
    bus_layout = None
    if "audio/buses/default_bus_layout" in raw:
        bus_layout, _ = _decode_variant(raw["audio/buses/default_bus_layout"])
    elif "res://default_bus_layout.tres.remap" in pack_paths:
        bus_layout = "res://default_bus_layout.tres"
    # load_resource_pack does not register translations either: without
    # these the language buttons set a locale with no strings loaded and
    # the UI stays in English keys (device v7).
    translations = []
    if "internationalization/locale/translations" in raw:
        translations, _ = _decode_variant(
            raw["internationalization/locale/translations"])
    config = {
        "version": 2,
        "translations": translations,
        "input_actions": actions,
        "audio_bus_layout": bus_layout,
        "settings": {
            "path": "user://buckshotroulette_options_12.shell",
            "inputmap_actions": SETTINGS_INPUTMAP_ACTIONS,
            # OptionsManager script defaults (first-run values).
            "defaults": {
                "setting_volume": 1,
                "setting_windowed": False,
                "setting_language": "EN",
                "setting_controllerEnabled": False,
                "setting_colorblind": False,
                "setting_music_enabled": True,
                "setting_greyscale_death": True,
            },
        },
    }
    return json.dumps(config, ensure_ascii=False, indent=1).encode()

def parse_standalone_pck(data):
    """Entries of a converted game.pck (header at offset 0)."""
    magic, ver, maj, mi, pat, flags, file_base = struct.unpack(
        '<4sIIIIIQ', data[:32])
    assert magic == b'GDPC', magic
    pos = 32 + 64
    count = struct.unpack('<I', data[pos:pos+4])[0]; pos += 4
    entries = []
    for _ in range(count):
        plen = struct.unpack('<I', data[pos:pos+4])[0]; pos += 4
        path = data[pos:pos+plen].rstrip(b'\x00').decode(); pos += plen
        foff, fsize = struct.unpack('<QQ', data[pos:pos+16]); pos += 36
        entries.append((path, data[file_base+foff:file_base+foff+fsize]))
    return entries

def update_config_only():
    """Incrementally add/replace _shell/project_config.json in the
    already-converted local game.pck (no texture reconversion)."""
    pck_path = os.path.join(OUTDIR, "game.pck")
    entries = parse_standalone_pck(open(pck_path, 'rb').read())
    by_path = dict(entries)
    config = build_project_config(by_path['res://project.binary'],
                                  set(by_path))
    entries = [(p, b) for p, b in entries
               if p != 'res://_shell/project_config.json']
    entries.append(('res://_shell/project_config.json', config))
    tmp = pck_path + ".tmp"
    size = write_pck(tmp, entries)
    os.replace(tmp, pck_path)
    cfg = json.loads(config)
    print(f"project_config.json: {len(cfg['input_actions'])} actions, "
          f"bus_layout={cfg['audio_bus_layout']}, entries={len(entries)}, "
          f"pck_bytes={size}")

def update_import_only():
    """Incrementally fix .import remaps in the already-converted
    local game.pck (no texture reconversion). The shell also fixes
    this at runtime via an overlay pack, so a phone holding the old
    pack does not need a 726MB re-copy; this keeps the local pack
    correct for any future copy."""
    pck_path = os.path.join(OUTDIR, "game.pck")
    entries = parse_standalone_pck(open(pck_path, 'rb').read())
    fixed = 0
    out_entries = []
    for path, blob in entries:
        if path.endswith('.import'):
            txt = blob.decode('utf-8', 'replace')
            new = fix_import_text(txt)
            if new != txt:
                fixed += 1
                blob = new.encode()
        elif path in SCRIPT_PATCHES:
            blob = patch_script(path, blob)
        out_entries.append((path, blob))
    aliases = ctex_alias_entries(out_entries)
    out_entries.extend(aliases)
    print(f"ctex aliases added={len(aliases)}")
    tmp = pck_path + ".tmp"
    size = write_pck(tmp, out_entries)
    os.replace(tmp, pck_path)
    print(f"import remaps fixed={fixed} entries={len(out_entries)} "
          f"pck_bytes={size}")

_RAYCAST_REFRESH = (
    "\t\tmouseRay.mouse = event.position\n"
    "\t\tmouseRay.get_selection()\n"
    "\t\tCheckPickupLerp()\n"
    "\t\tCheckInteractionBranch()\n"
    # v15: first touch tap selects item/shotgun (description),
    # second tap interacts; desktop mouse never deferred.
    "\t\tif TouchOverlay.should_defer_touch_tap(activeInteractionBranch):\n"
    "\t\t\treturn\n"
    "\t\tMainInteractionEvent()")
SCRIPT_PATCHES = {
    # Godot 4.3: @export Node vars illegal in Resource-derived class
    # (was tolerated in 4.1). Plain vars stay settable by resource loader.
    "res://multiplayer/scripts/user scripts/MP_ItemResource_User.gd":
        [(r"@export var (\w+ : Node)", r"var \1")],
    # Touch tap has no hover: raycast updates in _process, click in
    # _input used the previous hover branch (tap X, tap Enter -> X
    # again). Refresh raycast at click position first. The shell
    # overlay applies the same patch to already-copied packs.
    "res://scripts/InteractionManager.gd":
        [(r"\t\tMainInteractionEvent\(\)", _RAYCAST_REFRESH)],
    "res://multiplayer/scripts/user scripts/MP_InteractionManager.gd":
        [(r"\t\tMainInteractionEvent\(\)", _RAYCAST_REFRESH)],
    # v11 death-flow: unload-first scene change (jetsam guard);
    # shell overlay applies the same to already-copied packs.
    "res://scripts/DeathManager.gd": [
        (r'get_tree\(\)\.change_scene_to_file\("res://scenes/death\.tscn"\)',
         'TouchOverlay.change_scene_deferred("res://scenes/death.tscn")'),
        (r'get_tree\(\)\.change_scene_to_file\("res://scenes/heaven\.tscn"\)',
         'TouchOverlay.change_scene_deferred("res://scenes/heaven.tscn")')],
    "res://scripts/TempDeathScreen.gd": [
        (r'get_tree\(\)\.change_scene_to_file\("res://scenes/main\.tscn"\)',
         'TouchOverlay.change_scene_deferred("res://scenes/main.tscn")')],
    "res://scripts/HeavenManager.gd": [
        (r'get_tree\(\)\.change_scene_to_file\("res://scenes/death\.tscn"\)',
         'TouchOverlay.change_scene_deferred("res://scenes/death.tscn")')],
    # v12: every SP scene change unload-first + threaded.
    "res://scripts/MenuManager.gd": [
        (r'get_tree\(\)\.change_scene_to_file\("res://scenes/main\.tscn"\)',
         'TouchOverlay.change_scene_deferred("res://scenes/main.tscn")')],
    "res://scripts/ResetManager.gd": [
        (r'get_tree\(\)\.change_scene_to_file\("res://scenes/death\.tscn"\)',
         'TouchOverlay.change_scene_deferred("res://scenes/death.tscn")')],
    "res://scripts/GameOverManager.gd": [
        (r'get_tree\(\)\.change_scene_to_file\("res://scenes/win\.tscn"\)',
         'TouchOverlay.change_scene_deferred("res://scenes/win.tscn")')],
    "res://scripts/EndingManager.gd": [
        (r'get_tree\(\)\.change_scene_to_file\("res://scenes/menu\.tscn"\)',
         'TouchOverlay.change_scene_deferred("res://scenes/menu.tscn")')],
    "res://scripts/DonUnlockManager.gd": [
        (r'get_tree\(\)\.change_scene_to_file\("res://scenes/menu\.tscn"\)',
         'TouchOverlay.change_scene_deferred("res://scenes/menu.tscn")')],
    "res://scripts/UserExit.gd": [
        (r'get_tree\(\)\.change_scene_to_file\("res://scenes/menu\.tscn"\)',
         'TouchOverlay.change_scene_deferred("res://scenes/menu.tscn")')],
}
def ctex_alias_entries(entries):
    """Binary scenes can reference a .s3tc.ctex path directly (health
    symbols: defib charge png), bypassing .import remaps; renaming
    to .astc.ctex broke it (empty texture, white blocks on device).
    Alias the ASTC payload under the old name for such refs."""
    by_path = dict(entries)
    refs = set()
    for path, blob in entries:
        if path.startswith('res://.godot/exported/') and \
                path.endswith(('.scn', '.res')):
            refs.update(m.decode() for m in re.findall(
                rb"res://[^\x00]{1,200}?\.(?:s3tc|bptc)\.ctex", blob))
    out = []
    for ref in sorted(refs):
        astc = ref.replace('.s3tc.ctex', '.astc.ctex').replace(
            '.bptc.ctex', '.astc.ctex')
        if ref not in by_path and astc in by_path:
            out.append((ref, by_path[astc]))
    return out
def patch_script(path, blob):
    for pat, rep in SCRIPT_PATCHES.get(path, []):
        blob = re.sub(pat, rep, blob.decode()).encode()
    return blob

# ---------------- main ----------------
def main():
    t0 = time.time()
    os.makedirs(OUTDIR, exist_ok=True)
    tmpdir = os.path.join(OUTDIR, "tmp"); os.makedirs(tmpdir, exist_ok=True)
    data = open(EXE, 'rb').read()
    files = parse_pck(data)
    bad_md5 = [f['path'] for f in files
               if hashlib.md5(data[f['off']:f['off']+f['size']]).digest() != f['md5']]
    print(f"files={len(files)} md5_bad={len(bad_md5)}", flush=True)
    if bad_md5:
        print("WARNING corrupted source files:", bad_md5[:10], flush=True)

    assets = os.path.join(os.path.dirname(os.path.abspath(__file__)), "assets")
    entries, stats = [], {"converted": 0, "kept": 0, "reasons": {}}
    tex_jobs = []
    for f in files:
        blob = data[f['off']:f['off']+f['size']]
        path = f['path']
        if path.endswith('.ctex'):
            tex_jobs.append((path, blob))
        elif path == 'res://project.binary':
            entries.append((path, patch_project_binary(blob)))
        elif path.endswith('.import'):
            entries.append((path, fix_import_text(
                blob.decode('utf-8', 'replace')).encode()))
        elif path in SCRIPT_PATCHES:
            entries.append((path, patch_script(path, blob)))
        else:
            entries.append((path, blob))

    def job(item):
        path, blob = item
        try:
            new, info = convert_texture(path, blob, tmpdir)
        except Exception as e:
            return path, blob, f"ERROR {e!r}"
        if new is None:
            return path, blob, "keep:" + info
        newpath = path.replace('.s3tc.ctex', '.astc.ctex').replace('.bptc.ctex', '.astc.ctex')
        return newpath, new, info

    with concurrent.futures.ThreadPoolExecutor(8) as ex:
        for i, (path, blob, info) in enumerate(ex.map(job, tex_jobs)):
            entries.append((path, blob))
            key = info.split(' ')[0]
            stats["reasons"][key] = stats["reasons"].get(key, 0) + 1
            if info.startswith(("keep:", "ERROR")):
                stats["kept"] += 1
                if info.startswith("ERROR"):
                    print("TEXFAIL", path, info, flush=True)
            else:
                stats["converted"] += 1
            if (i + 1) % 200 == 0:
                print(f"textures {i+1}/{len(tex_jobs)} {time.time()-t0:.0f}s", flush=True)

    for name in ("steam_stub.gd", "touch_overlay.gd"):
        entries.append((f"res://_shell/{name}",
                        open(os.path.join(assets, name), 'rb').read()))
    aliases = ctex_alias_entries(entries)
    entries.extend(aliases)
    print(f"ctex aliases added={len(aliases)}", flush=True)
    proj_blob = next(b for p, b in entries if p == 'res://project.binary')
    entries.append(('res://_shell/project_config.json',
                    build_project_config(proj_blob,
                                         {p for p, _ in entries})))

    out = os.path.join(OUTDIR, "game.pck")
    size = write_pck(out, entries)
    report = dict(files=len(files), md5_bad=bad_md5, entries=len(entries),
                  pck_bytes=size, seconds=round(time.time()-t0, 1), **stats)
    json.dump(report, open(os.path.join(OUTDIR, "convert-stats.json"), 'w'),
              indent=1)
    print(json.dumps({k: v for k, v in report.items() if k != 'md5_bad'},
                     indent=1))

if __name__ == '__main__':
    if '--update-config-only' in sys.argv:
        update_config_only()
    elif '--update-import-only' in sys.argv:
        update_import_only()
    else:
        main()
