#!/usr/bin/env python3
"""Check an Android boot image (header v0/v1): the sizes and id in the header match the contents,
the ramdisk (if any: SlimBOX's boot.img has none,
it boots system-as-root) is one gzip stream, the second stage (dtb) starts where the header says.

usage: check_boot.py <boot.img> [file that must be part of the ramdisk]
"""
import sys, struct, gzip, zlib, hashlib
d = open(sys.argv[1], 'rb').read()
ks, _, rs, _, ss, _, _, page, hver, _ = struct.unpack_from('<10I', d, 8)
pg = lambda n: (n + page - 1) // page
o = page; parts = []
for n in (ks, rs, ss):
    parts.append(d[o:o + n]); o += pg(n) * page
dtbo = struct.unpack_from('<I', d, 1632)[0] if hver == 1 else 0
if hver == 1: parts.append(d[o:o + dtbo])
sha = hashlib.sha1()
for p in parts: sha.update(p); sha.update(struct.pack('<I', len(p)))
assert d[576:596] == sha.digest(), 'header id does not match the contents'
rd = b''
if rs:
    do = zlib.decompressobj(31); rd = do.decompress(parts[1]); assert do.eof and not do.unused_data, 'ramdisk size in the header is wrong'
assert parts[2][:4] in (b'AML_', b'\xd0\x0d\xfe\xed') or parts[2][:2] == b'\x1f\x8b', 'second stage (dtb) not where the header says: %r' % parts[2][:4]
if len(sys.argv) > 2:
    assert rd.count(open(sys.argv[2], 'rb').read()) == 1, '/res/keys not in the ramdisk'
print('boot image ok: kernel %d, ramdisk %d, second %d (%r), dtbo %d' % (ks, rs, ss, parts[2][:4], dtbo))
