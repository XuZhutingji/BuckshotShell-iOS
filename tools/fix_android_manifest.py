#!/usr/bin/env python3
"""Fix Godot 4.3 non-Gradle Android export manifest attribute types.

Godot's Mobile (Vulkan) renderer makes the exporter append
<uses-feature android:name="android.hardware.vulkan.*"> entries to the
binary AndroidManifest.xml, but writes android:required / android:version
as *string* typed values ("true"/"false"/"4194307"). aapt dump badging
rejects that ("android:required ... not integer/boolean") and Android's
package parser expects boolean/int. There is no export-preset field that
controls this (package/unique_name only sets the package id, which was
already com.xu.buckshotshell in the exported APK), so rewrite those two
attribute values in place to proper boolean/int types, strip the old v1
signature, and let CI zipalign + re-sign with the debug keystore.

Usage:
  fix_android_manifest.py IN.apk OUT.apk   # rewrite manifest, strip sig
  fix_android_manifest.py --verify APK     # assert package + attr types
"""
import struct
import sys
import zipfile

EXPECTED_PACKAGE = "com.xu.buckshotshell"
TYPE_STRING = 0x03
TYPE_INT_DEC = 0x10
TYPE_BOOLEAN = 0x12
NO_INDEX = 0xFFFFFFFF


def parse_strings(data):
    def u16(o):
        return struct.unpack_from("<H", data, o)[0]

    def u32(o):
        return struct.unpack_from("<I", data, o)[0]

    off = 8  # after file header
    _typ, header_size, chunk_size = u16(off), u16(off + 2), u32(off + 4)
    count, _styles, flags, strings_start, _styles_start = struct.unpack_from(
        "<IIIII", data, off + 8
    )
    strings = []
    for i in range(count):
        so = off + strings_start + u32(off + header_size + i * 4)
        if flags & 0x100:  # UTF-8 pool
            p = so
            for _ in range(2):  # utf16 len, utf8 len (1-2 bytes each)
                b = data[p]
                p += 1
                if b & 0x80:
                    p += 1
            end = data.index(b"\0", p)
            strings.append(data[p:end].decode("utf-8", "replace"))
        else:  # UTF-16 pool
            ln = u16(so)
            p = so + 2
            if ln & 0x8000:
                ln = ((ln & 0x7FFF) << 16) | u16(p)
                p += 2
            strings.append(data[p:p + ln * 2].decode("utf-16le", "replace"))
    return strings, 8 + chunk_size


def iter_elements(data, strings, off):
    """Yield (element_name, [(attr_name, attr_offset, raw, vtype, vdata)])."""
    def u16(o):
        return struct.unpack_from("<H", data, o)[0]

    def u32(o):
        return struct.unpack_from("<I", data, o)[0]

    while off < len(data):
        typ, _hs, size = u16(off), u16(off + 2), u32(off + 4)
        if size <= 0:
            break
        if typ == 0x0102:  # START_ELEMENT
            _ns, name, astart, asize, acount = struct.unpack_from(
                "<IIHHH", data, off + 16
            )
            attrs = []
            for i in range(acount):
                ao = off + 16 + astart + i * asize
                _ans, aname, raw = struct.unpack_from("<III", data, ao)
                _vsize, _vzero, vtype, vdata = struct.unpack_from(
                    "<HBBI", data, ao + 12
                )
                attrs.append((strings[aname], ao, raw, vtype, vdata))
            yield strings[name], attrs
        off += size


def manifest_info(data):
    strings, off = parse_strings(data)
    package = None
    problems = []
    fixed = []
    for elem, attrs in iter_elements(data, strings, off):
        if elem == "manifest":
            for aname, _ao, _raw, vtype, vdata in attrs:
                if aname == "package" and vtype == TYPE_STRING:
                    package = strings[vdata]
        if elem == "uses-feature":
            for aname, ao, _raw, vtype, vdata in attrs:
                if aname == "required":
                    if vtype == TYPE_STRING:
                        problems.append(("required", ao, strings[vdata]))
                    elif vtype != TYPE_BOOLEAN:
                        problems.append(("required-badtype", ao, vtype))
                if aname == "version":
                    if vtype == TYPE_STRING:
                        problems.append(("version", ao, strings[vdata]))
                    elif vtype not in (TYPE_INT_DEC, 0x11):
                        problems.append(("version-badtype", ao, vtype))
    return package, problems


def fix_manifest(data):
    strings, off = parse_strings(data)
    buf = bytearray(data)
    changed = 0
    for elem, attrs in iter_elements(data, strings, off):
        if elem != "uses-feature":
            continue
        for aname, ao, _raw, vtype, vdata in attrs:
            if vtype != TYPE_STRING:
                continue
            sval = strings[vdata]
            if aname == "required" and sval in ("true", "false"):
                # rawValue = none, typed value = boolean
                struct.pack_into("<I", buf, ao + 8, NO_INDEX)
                struct.pack_into(
                    "<HBBI", buf, ao + 12, 8, 0, TYPE_BOOLEAN,
                    0xFFFFFFFF if sval == "true" else 0,
                )
                changed += 1
            elif aname == "version" and sval.isdigit():
                struct.pack_into("<I", buf, ao + 8, NO_INDEX)
                struct.pack_into(
                    "<HBBI", buf, ao + 12, 8, 0, TYPE_INT_DEC, int(sval)
                )
                changed += 1
    return bytes(buf), changed


def is_signature_entry(name):
    upper = name.upper()
    return upper.startswith("META-INF/") and (
        upper.endswith((".SF", ".RSA", ".DSA", ".EC"))
        or upper == "META-INF/MANIFEST.MF"
    )


def rewrite_apk(src, dst):
    zin = zipfile.ZipFile(src)
    manifest = zin.read("AndroidManifest.xml")
    package, _problems = manifest_info(manifest)
    assert package == EXPECTED_PACKAGE, f"package={package!r} != {EXPECTED_PACKAGE}"
    fixed_manifest, changed = fix_manifest(manifest)
    package2, problems2 = manifest_info(fixed_manifest)
    assert package2 == EXPECTED_PACKAGE and not problems2, (package2, problems2)
    with zipfile.ZipFile(dst, "w", zipfile.ZIP_DEFLATED) as zout:
        for item in zin.infolist():
            if is_signature_entry(item.filename):
                continue
            data = fixed_manifest if item.filename == "AndroidManifest.xml" \
                else zin.read(item.filename)
            # Preserve stored/deflated choice per entry (native libs stored).
            info = zipfile.ZipInfo(item.filename, item.date_time)
            info.compress_type = item.compress_type
            info.external_attr = item.external_attr
            zout.writestr(info, data)
    print(f"ANDROID_MANIFEST_FIX package={package} attrs_fixed={changed}")
    return changed


def verify_apk(path):
    manifest = zipfile.ZipFile(path).read("AndroidManifest.xml")
    package, problems = manifest_info(manifest)
    print(f"ANDROID_MANIFEST_VERIFY package={package} problems={problems}")
    assert package == EXPECTED_PACKAGE, f"package={package!r}"
    assert not problems, f"string-typed uses-feature attrs remain: {problems}"


if __name__ == "__main__":
    if len(sys.argv) == 3 and sys.argv[1] == "--verify":
        verify_apk(sys.argv[2])
    elif len(sys.argv) == 3:
        rewrite_apk(sys.argv[1], sys.argv[2])
    else:
        sys.exit(__doc__)
