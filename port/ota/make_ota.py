#!/usr/bin/env python3
"""Build the signed OTA package of a firmware image: an update that keeps /data.

usage: make_ota.py <firmware.img built by build.sh> <out.zip> [--testkey]

The package holds the partitions of the image (dtb, logo, boot, odm, vendor, product, system,
recovery; not the bootloader, which an interrupted write would leave unbootable), our
update-binary (ota/update-binary) and a manifest with their sizes and checksums. It is signed as
a whole file, the way the Android 9 recovery verifies it:

  default     with the port's OTA key (port/keys/ota.key.pem, see ota/keys.py): for boxes with
              port v1.5 or later, whose recovery and system trust this key only
  --testkey   with the public AOSP test key, which SlimBOX's recovery (port v1.4 and earlier)
              trusts: the one-time step from those versions

needs: simg2img, debugfs, openssl (and curl once, for --testkey)
"""
import argparse
import hashlib
import os
import struct
import subprocess
import sys
import tempfile
import zipfile

HERE = os.path.dirname(os.path.abspath(__file__))
PORT = os.path.dirname(HERE)
# manifest order = write order; the recovery last
PARTS = [('dtb', '_aml_dtb'), ('logo', 'logo'), ('boot', 'boot'), ('odm', 'odm'), ('vendor', 'vendor'),
         ('product', 'product'), ('system', 'system'), ('recovery', 'recovery')]
SPARSE = struct.pack('<I', 0xed26ff3a)
CHIPS = {'S905L2': ('26', 'Rombica A2 (S905L2)'), 'S905X': ('21', 'Rombica A1/A2 (S905X)')}
# AOSP build/target/product/security (public test key)
TESTKEY_URL = ('https://android.googlesource.com/platform/build/+/refs/tags/android-9.0.0_r61/'
               'target/product/security/testkey.%s?format=TEXT')


def run(*args, **kw):
    return subprocess.run(list(args), check=True, stdout=subprocess.PIPE, **kw).stdout


def testkey(tmp):
    """the AOSP test key and certificate in PEM (downloaded once, kept in toolchains/)"""
    import base64
    d = os.path.join(PORT, 'toolchains/aosp-testkey')
    os.makedirs(d, exist_ok=True)
    for ext in ('pk8', 'x509.pem'):
        path = os.path.join(d, 'testkey.' + ext)
        if not os.path.exists(path):
            open(path, 'wb').write(base64.b64decode(run('curl', '-sfL', '--retry', '3', TESTKEY_URL % ext)))
    cert = os.path.join(d, 'testkey.x509.pem')
    fp = run('openssl', 'x509', '-in', cert, '-noout', '-fingerprint', '-sha256').decode()
    assert fp.strip().split('=')[1].replace(':', '').startswith('A40DA80A59D170CA'), 'not the AOSP testkey'
    key = os.path.join(tmp, 'testkey.pem')
    run('openssl', 'pkcs8', '-inform', 'DER', '-nocrypt', '-in', os.path.join(d, 'testkey.pk8'), '-out', key)
    return key, cert


def sign(path, key, cert, md):
    """append the whole-file signature of SignApk -w (what bootable/recovery/verifier.cpp reads)"""
    d = open(path, 'rb').read()
    assert d[-22:-18] == b'PK\x05\x06' and d[-2:] == b'\0\0', 'unexpected end of the ZIP'
    with tempfile.NamedTemporaryFile() as f:
        f.write(d[:-2])                       # everything before the comment length
        f.flush()
        sig = run('openssl', 'cms', '-sign', '-binary', '-noattr', '-md', md, '-signer', cert,
                  '-inkey', key, '-outform', 'DER', '-in', f.name)
        with tempfile.NamedTemporaryFile() as s:
            s.write(sig)
            s.flush()
            run('openssl', 'cms', '-verify', '-binary', '-inform', 'DER', '-in', s.name, '-content', f.name,
                '-certfile', cert, '-noverify', '-out', os.devnull, stderr=subprocess.DEVNULL)
    message = b'signed by SignApk\0'
    size = len(message) + len(sig) + 6
    assert size <= 0xffff
    comment = message + sig + struct.pack('<HHH', len(sig) + 6, 0xffff, size)
    assert b'PK\x05\x06' not in comment
    with open(path, 'r+b') as f:
        f.seek(len(d) - 2)
        f.write(struct.pack('<H', size) + comment)


def add(z, name, data=None, path=None, mode=0o644):
    info = zipfile.ZipInfo(name, (2009, 1, 1, 0, 0, 0))      # fixed: same input, same package
    info.compress_type = zipfile.ZIP_DEFLATED
    info.external_attr = (0o100000 | mode) << 16
    if path is None:
        z.writestr(info, data, compresslevel=6)
        return
    info.file_size = os.path.getsize(path)
    info._compresslevel = 6
    with z.open(info, 'w') as out, open(path, 'rb') as f:
        for block in iter(lambda: f.read(1 << 20), b''):
            out.write(block)


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument('image'); ap.add_argument('out'); ap.add_argument('--testkey', action='store_true')
    a = ap.parse_args()
    with tempfile.TemporaryDirectory(dir=os.path.dirname(os.path.abspath(a.out))) as tmp:
        ex = os.path.join(tmp, 'x')
        run(sys.executable, os.path.join(PORT, 'pack/extract_aml_image.py'), a.image, ex)
        files = {}
        for name, src in PARTS:
            p = os.path.join(ex, src + '.PARTITION')
            if open(p, 'rb').read(4) == SPARSE:
                run('simg2img', p, p + '.raw')
                os.remove(p)
                p += '.raw'
            files[name] = p

        def props(image, path):
            text = run('debugfs', '-R', 'cat ' + path, files[image], stderr=subprocess.DEVNULL).decode()
            return dict(l.split('=', 1) for l in text.splitlines() if '=' in l and not l.startswith('#'))

        system = props('system', '/system/build.prop')
        version = props('vendor', '/default.prop')['ro.rombica.port.version']
        variant = system['ro.product.version'].split()[1]
        soc = next(s for s in CHIPS if '(%s)' % s in system['ro.build.display.id'])
        assert variant in ('ATV', 'AOSP')
        lines = ['format 1', 'version ' + version, 'variant ' + variant, 'cpu ' + CHIPS[soc][0],
                 'board ' + CHIPS[soc][1]]
        for name, _ in PARTS:
            h = hashlib.sha1()
            with open(files[name], 'rb') as f:
                for block in iter(lambda: f.read(1 << 20), b''):
                    h.update(block)
            lines.append('part %s %d %s' % (name, os.path.getsize(files[name]), h.hexdigest()))
        manifest = '\n'.join(lines) + '\n'

        with zipfile.ZipFile(a.out, 'w') as z:
            add(z, 'META-INF/com/android/metadata',
                'ota-type=BLOCK\npost-build-incremental=%s\npre-device=%s\n' % (version, soc))
            add(z, 'META-INF/com/google/android/update-binary',
                open(os.path.join(HERE, 'update-binary'), 'rb').read(), mode=0o755)
            add(z, 'rombica-update.txt', manifest)
            for name, _ in PARTS:
                add(z, name + '.img', path=files[name])
        if a.testkey:
            key, cert = testkey(tmp)
            sign(a.out, key, cert, 'sha1')
        else:
            sign(a.out, os.path.join(PORT, 'keys/ota.key.pem'), os.path.join(HERE, 'ota_cert.x509.pem'), 'sha256')
    # the box downloads the package to /cache (1.1 GB), where its recovery reads it
    size = os.path.getsize(a.out)
    assert size <= 1000 * 1000 * 1000, 'package of %d bytes does not fit into /cache' % size
    print('%s: port %s %s %s, signed with %s' % (a.out, version, variant, soc,
                                                 'the AOSP test key' if a.testkey else 'the port key'))
    print(manifest, end='')


if __name__ == '__main__':
    main()
