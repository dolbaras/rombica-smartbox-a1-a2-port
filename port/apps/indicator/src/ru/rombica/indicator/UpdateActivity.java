package ru.rombica.indicator;

import android.app.Activity;
import android.os.Bundle;
import android.os.Handler;
import android.os.Looper;
import android.os.PowerManager;
import android.os.RecoverySystem;
import android.os.StatFs;
import android.view.View;
import android.view.WindowManager;
import android.widget.Button;
import android.widget.LinearLayout;
import android.widget.ProgressBar;
import android.widget.ScrollView;
import android.widget.TextView;

import org.json.JSONArray;
import org.json.JSONObject;

import java.io.BufferedReader;
import java.io.ByteArrayOutputStream;
import java.io.File;
import java.io.FileOutputStream;
import java.io.IOException;
import java.io.InputStream;
import java.io.InputStreamReader;
import java.net.HttpURLConnection;
import java.net.URL;
import java.nio.charset.StandardCharsets;

/**
 * Update of the port over the air, keeping /data: the latest release on GitHub, its OTA package
 * for this board and variant (rombica_BOARD_android9_VARIANT_vN-ota.zip), downloaded to
 * /data/ota_package, checked against the port's certificate (/system/etc/security/otacerts.zip)
 * and handed to Android's RecoverySystem, which reboots into the recovery to install it. The
 * recovery accepts packages signed with the port's key only.
 */
public class UpdateActivity extends Activity {
    private static final String RELEASE =
            "https://api.github.com/repos/dolbaras/rombica-smartbox-a1-a2-roms/releases/latest";
    // /cache, not /data: the recovery mounts it and reads the package as a plain file (a package on
    // the encrypted /data would reach the update script as a block map, which its busybox cannot
    // read beyond 2 GB)
    private static final File DIR = new File("/cache");
    static final File PACKAGE = new File(DIR, "rombica-update.zip");

    private final Handler ui = new Handler(Looper.getMainLooper());
    private TextView status;
    private ProgressBar progress;
    private Button check;
    private Button install;
    private String url;          // of the package of the newer release
    private long size;
    private volatile boolean busy;

    @Override
    protected void onCreate(Bundle savedInstanceState) {
        super.onCreate(savedInstanceState);
        int pad = (int) (48 * getResources().getDisplayMetrics().density);
        LinearLayout box = new LinearLayout(this);
        box.setOrientation(LinearLayout.VERTICAL);
        box.setPadding(pad * 2, pad, pad * 2, pad);

        TextView head = new TextView(this);
        head.setTextSize(18);
        head.setText(getString(R.string.update_installed, prop("ro.rombica.port.version")));
        box.addView(head);
        check = new Button(this);
        check.setText(R.string.update_check);
        check.setOnClickListener(new View.OnClickListener() {
            public void onClick(View v) { check(); }
        });
        box.addView(check);
        install = new Button(this);
        install.setText(R.string.update_install);
        install.setVisibility(View.GONE);
        install.setOnClickListener(new View.OnClickListener() {
            public void onClick(View v) { install(); }
        });
        box.addView(install);
        progress = new ProgressBar(this, null, android.R.attr.progressBarStyleHorizontal);
        progress.setVisibility(View.GONE);
        box.addView(progress);
        status = new TextView(this);
        status.setTextSize(16);
        status.setPadding(0, pad / 3, 0, 0);
        box.addView(status);

        ScrollView scroll = new ScrollView(this);
        scroll.addView(box);
        setContentView(scroll);
        check.requestFocus();
    }

    private void say(final String text) {
        ui.post(new Runnable() {
            public void run() { status.setText(text); }
        });
    }

    private void done(final Runnable then) {
        ui.post(new Runnable() {
            public void run() {
                busy = false;
                check.setEnabled(true);
                install.setEnabled(true);
                progress.setVisibility(View.GONE);
                getWindow().clearFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON);
                if (then != null) then.run();
            }
        });
    }

    private boolean start() {
        if (busy) return false;
        busy = true;
        check.setEnabled(false);
        install.setEnabled(false);
        getWindow().addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON);
        return true;
    }

    private void check() {
        if (!start()) return;
        install.setVisibility(View.GONE);
        status.setText(R.string.update_checking);
        new Thread() {
            public void run() {
                Runnable then = null;
                try {
                    String override = prop("persist.vendor.rombica.update_url");
                    HttpURLConnection c = open(override.isEmpty() ? RELEASE : override);
                    final JSONObject release;
                    try (InputStream in = c.getInputStream()) {
                        release = new JSONObject(new String(readAll(in), StandardCharsets.UTF_8));
                    }
                    final String tag = release.getString("tag_name").replaceFirst("^v", "");
                    if (!newer(tag, prop("ro.rombica.port.version"))) {
                        say(getString(R.string.update_latest, tag));
                    } else {
                        String name = "rombica_" + prop("ro.rombica.port.board") + "_android9_"
                                + prop("ro.rombica.port.variant") + "_v" + tag + "-ota.zip";
                        url = null;
                        JSONArray assets = release.getJSONArray("assets");
                        for (int i = 0; i < assets.length(); i++) {
                            JSONObject a = assets.getJSONObject(i);
                            if (name.equals(a.getString("name"))) {
                                url = a.getString("browser_download_url");
                                size = a.getLong("size");
                            }
                        }
                        if (url == null) {
                            say(getString(R.string.update_no_package, tag, name));
                        } else {
                            say(getString(R.string.update_found, tag, size >> 20,
                                    release.optString("body")));
                            then = new Runnable() {
                                public void run() {
                                    install.setVisibility(View.VISIBLE);
                                    install.requestFocus();
                                }
                            };
                        }
                    }
                } catch (Exception e) {
                    say(getString(R.string.update_error, e.toString()));
                }
                done(then);
            }
        }.start();
    }

    private void install() {
        if (!start()) return;
        progress.setVisibility(View.VISIBLE);
        progress.setProgress(0);
        new Thread() {
            public void run() {
                PowerManager.WakeLock lock = ((PowerManager) getSystemService(POWER_SERVICE))
                        .newWakeLock(PowerManager.PARTIAL_WAKE_LOCK, "rombica:update");
                lock.acquire(60 * 60 * 1000L);
                try {
                    PACKAGE.delete();
                    // room for the package and the recovery's logs
                    if (new StatFs(DIR.getPath()).getAvailableBytes() < size + (8L << 20))
                        throw new IOException(getString(R.string.update_no_space, (size >> 20) + 8));
                    download();
                    say(getString(R.string.update_verifying));
                    RecoverySystem.verifyPackage(PACKAGE, new RecoverySystem.ProgressListener() {
                        public void onProgress(int p) { bar(p); }
                    }, null);
                    say(getString(R.string.update_rebooting));
                    RecoverySystem.installPackage(UpdateActivity.this, PACKAGE);
                } catch (Exception e) {
                    PACKAGE.delete();
                    say(getString(R.string.update_error, e.toString()));
                } finally {
                    lock.release();
                }
                done(null);
            }
        }.start();
    }

    private void download() throws IOException {
        HttpURLConnection c = open(url);
        try (InputStream in = c.getInputStream(); FileOutputStream out = new FileOutputStream(PACKAGE)) {
            byte[] buf = new byte[1 << 16];
            long got = 0;
            int n, shown = -1;
            while ((n = in.read(buf)) > 0) {
                out.write(buf, 0, n);
                got += n;
                int p = (int) (got * 100 / size);
                if (p != shown) {
                    shown = p;
                    bar(p);
                    say(getString(R.string.update_downloading, got >> 20, size >> 20));
                }
            }
            out.getFD().sync();
            if (got != size) throw new IOException("size " + got + " != " + size);
        }
        // system_server reads the package to check it, the recovery to install it
        PACKAGE.setReadable(true, false);
    }

    private void bar(final int p) {
        ui.post(new Runnable() {
            public void run() { progress.setProgress(p); }
        });
    }

    private static HttpURLConnection open(String address) throws IOException {
        HttpURLConnection c = (HttpURLConnection) new URL(address).openConnection();
        c.setConnectTimeout(20000);
        c.setReadTimeout(60000);
        c.setRequestProperty("User-Agent", "rombica-port-updater");
        int code = c.getResponseCode();
        if (code != 200) throw new IOException("HTTP " + code);
        return c;
    }

    private static byte[] readAll(InputStream in) throws IOException {
        ByteArrayOutputStream out = new ByteArrayOutputStream();
        byte[] buf = new byte[8192];
        int n;
        while ((n = in.read(buf)) > 0) out.write(buf, 0, n);
        return out.toByteArray();
    }

    /** "1.10" is newer than "1.9" */
    static boolean newer(String a, String b) {
        String[] x = a.split("\\."), y = b.split("\\.");
        for (int i = 0; i < Math.max(x.length, y.length); i++) {
            int p = i < x.length ? Integer.parseInt(x[i]) : 0;
            int q = i < y.length ? Integer.parseInt(y[i]) : 0;
            if (p != q) return p > q;
        }
        return false;
    }

    private static String prop(String name) {
        try {
            Process p = new ProcessBuilder("/system/bin/getprop", name).start();
            try (BufferedReader r = new BufferedReader(new InputStreamReader(p.getInputStream()))) {
                String line = r.readLine();
                return line == null ? "" : line.trim();
            }
        } catch (IOException e) {
            return "";
        }
    }
}
