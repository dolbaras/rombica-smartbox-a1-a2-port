package ru.rombica.indicator;

import android.content.BroadcastReceiver;
import android.content.Context;
import android.content.Intent;

/**
 * Android is up again: a downloaded update package has been installed (or the recovery gave up on
 * it); either way it is no longer needed and would take most of /cache.
 */
public class BootReceiver extends BroadcastReceiver {
    @Override
    public void onReceive(Context context, Intent intent) {
        if (Intent.ACTION_BOOT_COMPLETED.equals(intent.getAction())) UpdateActivity.PACKAGE.delete();
    }
}
