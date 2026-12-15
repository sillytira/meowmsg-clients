package com.meowmsg.lite;

import android.Manifest;
import android.annotation.TargetApi;
import android.app.Notification;
import android.app.NotificationChannel;
import android.app.NotificationManager;
import android.app.PendingIntent;
import android.app.Service;
import android.content.Context;
import android.content.Intent;
import android.content.pm.PackageManager;
import android.content.pm.ServiceInfo;
import android.os.Build;
import android.os.IBinder;
import android.os.PowerManager;

/**
 * API-21 safe Foreground Service that keeps voice call audio, microphone capture,
 * and WebView networking alive across Android 5.0 - 15 when screen dims or app backgrounds.
 */
public class VoiceCallService extends Service {

    private static final String CALL_CHANNEL_ID = "meowmsg_lite_voice_call";
    private static final int NOTIF_ID = 5201;
    private static final int FLAG_IMMUTABLE_COMPAT = 0x04000000;
    private static final String WAKE_LOCK_TAG = "MeowMSGLite:VoiceCallWakeLock";

    private PowerManager.WakeLock wakeLock;

    @Override
    public IBinder onBind(Intent intent) {
        return null;
    }

    @Override
    public void onCreate() {
        super.onCreate();
        if (Build.VERSION.SDK_INT >= 26) {
            Api26Compat.ensureChannel(this, CALL_CHANNEL_ID);
        }
    }

    @SuppressWarnings("deprecation")
    @Override
    public int onStartCommand(Intent intent, int flags, int startId) {
        acquireWakeLock();
        Notification notification = buildCallNotification();
        try {
            if (Build.VERSION.SDK_INT >= 30) {
                Api30Compat.startForeground(this, NOTIF_ID, notification);
            } else if (Build.VERSION.SDK_INT >= 29) {
                Api29Compat.startForeground(this, NOTIF_ID, notification);
            } else {
                startForeground(NOTIF_ID, notification);
            }
        } catch (Throwable ignored) {
            stopSelf();
        }
        return START_STICKY;
    }

    @SuppressWarnings("deprecation")
    @Override
    public void onDestroy() {
        releaseWakeLock();
        try {
            if (Build.VERSION.SDK_INT >= 24) {
                Api24Compat.stopForeground(this);
            } else {
                stopForeground(true);
            }
        } catch (Throwable ignored) {
        }
        super.onDestroy();
    }

    @SuppressWarnings("deprecation")
    private Notification buildCallNotification() {
        Intent openIntent = new Intent(this, MainActivity.class);
        openIntent.addFlags(Intent.FLAG_ACTIVITY_SINGLE_TOP | Intent.FLAG_ACTIVITY_CLEAR_TOP);
        int piFlags = PendingIntent.FLAG_UPDATE_CURRENT;
        if (Build.VERSION.SDK_INT >= 23) {
            piFlags |= FLAG_IMMUTABLE_COMPAT;
        }
        PendingIntent pi = PendingIntent.getActivity(this, 0, openIntent, piFlags);

        Notification.Builder builder = Build.VERSION.SDK_INT >= 26
                ? Api26Compat.newBuilder(this, CALL_CHANNEL_ID)
                : new Notification.Builder(this);

        builder.setSmallIcon(R.drawable.ic_meow_notif)
                .setContentTitle("MeowMSG Lite Voice Call")
                .setContentText("Voice & audio connection active")
                .setOngoing(true)
                .setContentIntent(pi);

        if (Build.VERSION.SDK_INT < 26) {
            builder.setPriority(Notification.PRIORITY_LOW);
        }
        return builder.build();
    }

    private void acquireWakeLock() {
        try {
            if (wakeLock == null) {
                PowerManager pm = (PowerManager) getSystemService(Context.POWER_SERVICE);
                if (pm == null) return;
                wakeLock = pm.newWakeLock(PowerManager.PARTIAL_WAKE_LOCK, WAKE_LOCK_TAG);
                wakeLock.setReferenceCounted(false);
            }
            if (!wakeLock.isHeld()) {
                wakeLock.acquire(6L * 60L * 60L * 1000L);
            }
        } catch (Throwable ignored) {
        }
    }

    private void releaseWakeLock() {
        try {
            if (wakeLock != null && wakeLock.isHeld()) {
                wakeLock.release();
            }
        } catch (Throwable ignored) {
        }
        wakeLock = null;
    }

    @TargetApi(24)
    private static final class Api24Compat {
        static void stopForeground(Service svc) {
            svc.stopForeground(Service.STOP_FOREGROUND_REMOVE);
        }
    }

    @TargetApi(26)
    private static final class Api26Compat {
        static void ensureChannel(Context ctx, String channelId) {
            try {
                NotificationManager nm = (NotificationManager) ctx.getSystemService(Context.NOTIFICATION_SERVICE);
                if (nm == null) return;
                NotificationChannel ch = new NotificationChannel(
                        channelId,
                        "Voice Calls",
                        NotificationManager.IMPORTANCE_LOW
                );
                ch.setDescription("Active voice call & bot audio playback");
                ch.setShowBadge(false);
                nm.createNotificationChannel(ch);
            } catch (Throwable ignored) {
            }
        }

        static Notification.Builder newBuilder(Context ctx, String channelId) {
            return new Notification.Builder(ctx, channelId);
        }
    }

    @TargetApi(29)
    private static final class Api29Compat {
        static void startForeground(Service svc, int id, Notification n) {
            svc.startForeground(id, n, ServiceInfo.FOREGROUND_SERVICE_TYPE_MEDIA_PLAYBACK);
        }
    }

    @TargetApi(30)
    private static final class Api30Compat {
        static void startForeground(Service svc, int id, Notification n) {
            boolean hasMic = svc.checkSelfPermission(Manifest.permission.RECORD_AUDIO)
                    == PackageManager.PERMISSION_GRANTED;
            int fgsType = hasMic
                    ? (ServiceInfo.FOREGROUND_SERVICE_TYPE_MICROPHONE | ServiceInfo.FOREGROUND_SERVICE_TYPE_MEDIA_PLAYBACK)
                    : ServiceInfo.FOREGROUND_SERVICE_TYPE_MEDIA_PLAYBACK;
            svc.startForeground(id, n, fgsType);
        }
    }
}
