#!/usr/bin/env python3
"""Make Android treat every release of the port as a system update (/system/framework/services.jar).

Android 9 decides "the system was updated" by comparing the stored build fingerprint with
Build.FINGERPRINT. Only then PackageManager drops its parsed-package and code caches, grants the
default permissions to new system apps and rescans shortcuts. SlimBOX keeps one fingerprint for
all its releases (9.20 and 9.22 included), so an update that keeps /data would leave stale state
behind. ro.build.fingerprint itself stays as SlimBOX set it (Google registration of the device);
only system_server's own comparison gets the port version added:

  a new class com.android.server.pm.RombicaBuildId with ID = Build.FINGERPRINT + "/rombica-" +
  ro.rombica.port.version, and in the classes that store and compare the fingerprint the field
  Build.FINGERPRINT is read from RombicaBuildId.ID instead (same instruction, same register).
  Places that only write the fingerprint to logs keep Build.FINGERPRINT.

services.jar is not signed; its oat files no longer match and are removed by build.sh.

usage: make_services_portid.py <services.jar from the SlimBOX system image> <out.jar>
"""
import hashlib
import os
import subprocess
import sys
import tempfile
import zipfile

from apkpatch import jar

JAR_MD5 = '7768dd43020b0454c7f4b341a240e718'          # SlimBOX 9.22 (ATV and AOSP builds)
OLD = 'Landroid/os/Build;->FINGERPRINT:Ljava/lang/String;'
NEW = 'Lcom/android/server/pm/RombicaBuildId;->ID:Ljava/lang/String;'
# class -> number of reads of Build.FINGERPRINT in it (checked)
CLASSES = {
    'com/android/server/pm/PackageManagerService.smali': 4,
    'com/android/server/pm/Settings$VersionInfo.smali': 1,
    'com/android/server/pm/Settings$RuntimePermissionPersistence.smali': 3,
    'com/android/server/pm/UserManagerService.smali': 4,
    'com/android/server/pm/ShortcutService.smali': 1,
    'com/android/server/am/UserController.smali': 1,
}
HELPER = '''.class public final Lcom/android/server/pm/RombicaBuildId;
.super Ljava/lang/Object;

# Rombica port: the build identity system_server stores and compares (make_services_portid.py)
.field public static final ID:Ljava/lang/String;

.method static constructor <clinit>()V
    .registers 2

    new-instance v0, Ljava/lang/StringBuilder;

    invoke-direct {v0}, Ljava/lang/StringBuilder;-><init>()V

    sget-object v1, Landroid/os/Build;->FINGERPRINT:Ljava/lang/String;

    invoke-virtual {v0, v1}, Ljava/lang/StringBuilder;->append(Ljava/lang/String;)Ljava/lang/StringBuilder;

    const-string v1, "/rombica-"

    invoke-virtual {v0, v1}, Ljava/lang/StringBuilder;->append(Ljava/lang/String;)Ljava/lang/StringBuilder;

    const-string v1, "ro.rombica.port.version"

    invoke-static {v1}, Landroid/os/SystemProperties;->get(Ljava/lang/String;)Ljava/lang/String;

    move-result-object v1

    invoke-virtual {v0, v1}, Ljava/lang/StringBuilder;->append(Ljava/lang/String;)Ljava/lang/StringBuilder;

    invoke-virtual {v0}, Ljava/lang/StringBuilder;->toString()Ljava/lang/String;

    move-result-object v0

    sput-object v0, Lcom/android/server/pm/RombicaBuildId;->ID:Ljava/lang/String;

    return-void
.end method
'''


def edit(smali_dir):
    for name, count in CLASSES.items():
        path = os.path.join(smali_dir, name)
        s = open(path, encoding='utf-8').read()
        assert s.count(OLD) == count, '%s: %d reads of FINGERPRINT, expected %d' % (name, s.count(OLD), count)
        open(path, 'w', encoding='utf-8').write(s.replace(OLD, NEW))
    helper = os.path.join(smali_dir, 'com/android/server/pm/RombicaBuildId.smali')
    assert not os.path.exists(helper)
    open(helper, 'w', encoding='utf-8').write(HELPER)


def main(src, dst):
    assert hashlib.md5(open(src, 'rb').read()).hexdigest() == JAR_MD5, \
        'not the SlimBOX 9.22 services.jar'
    with tempfile.TemporaryDirectory() as w:
        with zipfile.ZipFile(src) as z:
            infos = [(i, z.read(i)) for i in z.infolist()]
        dex = os.path.join(w, 'classes.dex')
        open(dex, 'wb').write(dict((i.filename, d) for i, d in infos)['classes.dex'])
        # one thread: the same input then always gives the same dex
        subprocess.check_call(['java', '-jar', jar('baksmali'), 'd', '-j', '1',
                               '-o', os.path.join(w, 'smali'), dex])
        edit(os.path.join(w, 'smali'))
        out = os.path.join(w, 'classes_new.dex')
        subprocess.check_call(['java', '-jar', jar('smali'), 'a', '-j', '1', '-a', '28', '-o', out,
                               os.path.join(w, 'smali')])
        new_dex = open(out, 'rb').read()
    with zipfile.ZipFile(dst, 'w') as z:      # entries, dates and compression as in the original
        for info, data in infos:
            z.writestr(info, new_dex if info.filename == 'classes.dex' else data)
    print('services.jar with the port version in the system-update check: %s' % dst)


if __name__ == '__main__':
    main(*sys.argv[1:3])
