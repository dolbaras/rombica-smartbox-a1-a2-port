#!/usr/bin/env python3
"""Keys of the port's OTA packages.

  keys.py new                     create the key pair once: the private key stays on the developer's
                                  computer (port/keys/ota.key.pem, never published), the certificate
                                  is part of the sources (port/ota/ota_cert.x509.pem)
  keys.py recovery <cert> <out>   the certificate's public key in the text form of /res/keys of an
                                  Android 9 recovery (v4: RSA-2048, e = 65537, SHA-256)

The build puts the public key into the recovery (/res/keys: it installs only packages signed with
it) and the certificate into /system/etc/security/otacerts.zip (Android's RecoverySystem checks a
package before rebooting into the recovery).
"""
import os
import subprocess
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
KEY = os.path.join(HERE, '../keys/ota.key.pem')
CERT = os.path.join(HERE, 'ota_cert.x509.pem')


def new():
    if os.path.exists(KEY) or os.path.exists(CERT):
        sys.exit('a key or certificate already exists (%s, %s): updates of installed boxes need '
                 'the same key, so it is never replaced by this tool' % (KEY, CERT))
    os.makedirs(os.path.dirname(KEY), mode=0o700, exist_ok=True)
    os.umask(0o077)
    subprocess.check_call(['openssl', 'req', '-x509', '-newkey', 'rsa:2048', '-nodes', '-sha256',
                           '-days', '36500', '-subj', '/CN=Rombica port OTA/O=Dolbaras',
                           '-keyout', KEY, '-out', CERT], stderr=subprocess.DEVNULL)
    os.chmod(CERT, 0o644)
    print('private key %s (keep a copy somewhere safe)\ncertificate %s' % (KEY, CERT))


def recovery_key(cert):
    out = subprocess.check_output(['openssl', 'x509', '-in', cert, '-noout', '-modulus', '-text']).decode()
    n = int(next(l for l in out.splitlines() if l.startswith('Modulus=')).split('=')[1], 16)
    assert n.bit_length() == 2048 and 'Exponent: 65537' in out, 'need an RSA-2048 key with e = 65537'
    words = lambda v: ','.join(str(v >> 32 * i & 0xffffffff) for i in range(64))
    n0inv = -pow(n, -1, 1 << 32) % (1 << 32)
    rr = pow(2, 4096, n)
    return 'v4 {64,0x%x,{%s},{%s}}' % (n0inv, words(n), words(rr))


if __name__ == '__main__':
    if sys.argv[1:] == ['new']:
        new()
    elif len(sys.argv) == 4 and sys.argv[1] == 'recovery':
        open(sys.argv[3], 'w').write(recovery_key(sys.argv[2]) + '\n')
    else:
        sys.exit(__doc__)
