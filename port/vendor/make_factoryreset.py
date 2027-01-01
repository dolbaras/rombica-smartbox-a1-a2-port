#!/usr/bin/env python3
"""SlimBOX's first-boot setup (/vendor/bin/factoryreset.sh) must not run again after an update.

The script runs its setup (settings, default apps, app preferences copied over /data) unless the
mark named after the SlimBOX release is in /data/local. SlimBOX is installed by wiping the box, so a
new mark name always meant a new box. The port's update packages keep /data: there a mark of an
earlier release means the box is set up already, and the user's settings and app data must stay.

usage: make_factoryreset.py <factoryreset.sh> <out>
"""
import hashlib
import sys

MD5 = '6c6dc242adfd597b3e6218a6a5b13bb7'          # SlimBOX 9.22 (ATV and AOSP builds)
OLD = b'if [ ! -e $MARK ]; then'
NEW = b'''# Rombica port: a mark of an earlier release = an update that kept /data, the box is set up
if [ ! -e $MARK ] && ls /data/local/sbx_instal_* >/dev/null 2>&1; then touch $MARK; fi
''' + OLD


def main():
    src, dst = sys.argv[1:]
    data = open(src, 'rb').read()
    assert hashlib.md5(data).hexdigest() == MD5, 'not the factoryreset.sh this patch was made for'
    assert data.count(OLD) == 1 and b'MARK=/data/local/sbx_instal_' in data
    if b'\r\n' in data:
        sys.exit('unexpected CR line ends')
    open(dst, 'wb').write(data.replace(OLD, NEW))
    print('factoryreset.sh: the first-boot setup is skipped on a box already set up')


if __name__ == '__main__':
    main()
