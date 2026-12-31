// WHAT: Alles, was ohne offenes Fenster läuft: Hintergrund-Abruf (PLAN D10), Vordergrunddienst für den Direktempfang (D27, R9), Zwischenablage leeren (D29), Wiederanlauf nach Geräte-/Profilstart (R4).
// WHY: „führt nur aus": was laufen soll, hat Dart entschieden (`lib/app/plan.dart`) und hier hinterlegt; nach einem Neustart wird genau das wiederhergestellt.
package com.martin27222.simpleshare

import android.Manifest
import android.app.AlarmManager
import android.app.Notification
import android.app.PendingIntent
import android.app.Service
import android.app.job.JobInfo
import android.app.job.JobParameters
import android.app.job.JobScheduler
import android.app.job.JobService
import android.content.BroadcastReceiver
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.content.pm.ServiceInfo
import android.content.pm.PackageManager
import android.os.Build
import android.os.IBinder
import android.os.SystemClock
import android.util.Log

private const val TAG = "SimpleShare"
private const val PREFS = "background"
private const val PREF_SERVICE = "receiveService"
private const val PREF_WIFI_NAME = "readsWifiName"
private const val PREF_TITLE = "serviceTitle"
private const val PREF_TEXT = "serviceText"
private const val JOB_POLL = 1
private const val JOB_ONCE = 2
private const val SERVICE_NOTICE_ID = 2

/** Standort „genau" erteilt (PLAN D27: nur damit nennt Android den Namen des WLANs). */
fun hasFineLocation(context: Context): Boolean =
    context.checkSelfPermission(Manifest.permission.ACCESS_FINE_LOCATION) == PackageManager.PERMISSION_GRANTED

object Background {
    /** Arten, mit denen der Dienst zuletzt lief; `null` = läuft nicht. */
    @Volatile
    var runningTypes: Int? = null

    private fun prefs(context: Context) = context.getSharedPreferences(PREFS, Context.MODE_PRIVATE)

    private fun jobs(context: Context) = context.getSystemService(JobScheduler::class.java)

    private fun syncJob(context: Context, id: Int) =
        JobInfo.Builder(id, ComponentName(context, SyncJobService::class.java))
            .setRequiredNetworkType(JobInfo.NETWORK_TYPE_ANY)

    /** Auftrag von Dart: Abruf-Takt und Dienst so einstellen – und für den Neustart merken. */
    fun applyPlan(
        context: Context,
        pollMinutes: Int?,
        receiveService: Boolean,
        readsWifiName: Boolean,
        serviceTitle: String,
        serviceText: String,
    ) {
        prefs(context).edit()
            .putBoolean(PREF_SERVICE, receiveService)
            .putBoolean(PREF_WIFI_NAME, readsWifiName)
            .putString(PREF_TITLE, serviceTitle)
            .putString(PREF_TEXT, serviceText)
            .apply()
        if (pollMinutes == null) {
            jobs(context).cancel(JOB_POLL)
        } else {
            // WHY persisted: der Takt überlebt den Neustart des Geräts.
            jobs(context).schedule(
                syncJob(context, JOB_POLL).setPeriodic(pollMinutes * 60_000L).setPersisted(true).build(),
            )
        }
        setService(context, receiveService)
    }

    private fun setService(context: Context, wanted: Boolean) {
        val service = Intent(context, ReceiveService::class.java)
        if (!wanted) {
            context.stopService(service)
            return
        }
        try {
            context.startForegroundService(service)
        } catch (e: IllegalStateException) {
            // Android verbietet den Start aus dem Hintergrund (z. B. während eines Hintergrund-Abrufs).
            // Der Dienst startet dann beim nächsten Öffnen der App oder Geräte-Start.
            Log.w(TAG, "Dienst jetzt nicht startbar: ${e.message}")
        }
    }

    /** Ein einzelner Hintergrund-Abruf, sobald das System ihn zulässt (Netz vorhanden). */
    fun syncSoon(context: Context) {
        jobs(context).schedule(syncJob(context, JOB_ONCE).build())
    }

    /**
     * Läuft der Dienst, mit dem gespeicherten Auftrag neu starten (Standort-Recht eben erteilt).
     * WHY: die Art „Standort" gilt erst ab dem nächsten `startForeground`; nur aus dem Vordergrund
     * erlaubt (Android 14), also gleich nach der Antwort im Dialog.
     */
    fun reapply(context: Context) {
        setService(context, prefs(context).getBoolean(PREF_SERVICE, false))
    }

    /**
     * Beim Öffnen der App: lief der Dienst ohne „Standort", obwohl der Auftrag ihn verlangt und das
     * Recht da ist (Start aus dem Hintergrund nach Geräte-Start/Update), jetzt neu starten.
     */
    fun reapplyIfLocationMissing(context: Context) {
        val running = runningTypes ?: return
        val wanted = serviceTypes(context)
        if (wanted != 0 && (running and wanted) == 0) {
            reapply(context)
        }
    }

    /** Dienst-Arten laut Auftrag; „Standort" nur mit Recht (sonst wirft `startForeground`). */
    fun serviceTypes(context: Context): Int {
        val wanted = prefs(context).getBoolean(PREF_WIFI_NAME, false)
        return if (wanted && hasFineLocation(context)) ServiceInfo.FOREGROUND_SERVICE_TYPE_LOCATION else 0
    }

    /** Nach Geräte-/Profilstart oder App-Update: Dienst wiederherstellen, einmal abrufen (PLAN D10). */
    fun restore(context: Context) {
        setService(context, prefs(context).getBoolean(PREF_SERVICE, false))
        syncSoon(context)
    }

    fun serviceNotification(context: Context): Notification {
        Notices.ensureChannels(context)
        val prefs = prefs(context)
        val open = PendingIntent.getActivity(
            context,
            0,
            Intent(context, MainActivity::class.java),
            PendingIntent.FLAG_IMMUTABLE,
        )
        return Notification.Builder(context, CHANNEL_SERVICE)
            .setSmallIcon(R.drawable.ic_stat_share)
            .setContentTitle(prefs.getString(PREF_TITLE, context.getString(R.string.app_name)))
            .setContentText(prefs.getString(PREF_TEXT, ""))
            .setContentIntent(open)
            .setOngoing(true)
            .build()
    }

    /** Leeren in [afterMs] ansetzen; ein neuer Auftrag ersetzt den alten (gleiche Absicht). */
    fun scheduleClipboardClear(context: Context, afterMs: Long) {
        val clear = PendingIntent.getBroadcast(
            context,
            0,
            Intent(context, ClipboardClearReceiver::class.java),
            PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT,
        )
        // WHY AllowWhileIdle und ungenau: läuft auch im Ruhezustand des Geräts und braucht keine
        // Berechtigung für exakte Wecker.  Folge: geleert wird nach 5 min, evtl. etwas später.
        context.getSystemService(AlarmManager::class.java).setAndAllowWhileIdle(
            AlarmManager.ELAPSED_REALTIME_WAKEUP,
            SystemClock.elapsedRealtime() + afterMs,
            clear,
        )
    }
}

/** Hält den Prozess – und damit Dart-Server und Sync – am Leben, solange „Im Hintergrund empfangen" an ist. */
class ReceiveService : Service() {
    override fun onCreate() {
        super.onCreate()
        EngineHolder.ensure(this)
    }

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        val notification = Background.serviceNotification(this)
        // WHY Standort zusätzlich (PLAN D27): nur dann nennt Android im Hintergrund den Namen des
        // WLANs (Recht „Während der Nutzung" gilt für einen Dienst dieser Art weiter).
        val location = Background.serviceTypes(this)
        val types = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.UPSIDE_DOWN_CAKE) {
            // WHY specialUse: der einzige Typ ohne Zeitlimit, der zu „dauerhaft empfangsbereit" passt (R9).
            ServiceInfo.FOREGROUND_SERVICE_TYPE_SPECIAL_USE or location
        } else {
            location
        }
        try {
            startForeground(SERVICE_NOTICE_ID, notification, types)
            Background.runningTypes = types
        } catch (e: SecurityException) {
            // Android 14 verweigert „Standort" beim Start aus dem Hintergrund (z. B. nach dem
            // Geräte-Start).  Dann ohne: der Name bleibt geschwärzt, Dart hält den Port zu und die
            // Einstellung zeigt den Grund.  Beim nächsten Öffnen der App startet `reapplyIfLocationMissing`
            // ihn mit vollem Auftrag neu.
            Log.w(TAG, "Dienst ohne Standort gestartet: ${e.message}")
            val reduced = types and location.inv()
            startForeground(SERVICE_NOTICE_ID, notification, reduced)
            Background.runningTypes = reduced
        }
        return START_STICKY
    }

    override fun onDestroy() {
        Background.runningTypes = null
        super.onDestroy()
    }

    override fun onBind(intent: Intent?): IBinder? = null
}

/** Ein Sync-Lauf im Hintergrund, angestoßen vom System (Takt oder Start). */
class SyncJobService : JobService() {
    override fun onStartJob(params: JobParameters): Boolean {
        EngineHolder.bridge(this).backgroundSync { jobFinished(params, false) }
        return true // Läuft weiter, bis Dart fertig meldet.
    }

    // Das System bricht ab (Zeitlimit, kein Netz mehr) → nicht neu einplanen; der Takt kommt wieder.
    override fun onStopJob(params: JobParameters): Boolean = false
}

class BootReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        when (intent.action) {
            Intent.ACTION_BOOT_COMPLETED, Intent.ACTION_MY_PACKAGE_REPLACED -> Background.restore(context)
        }
    }
}

class ClipboardClearReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) = ClipboardBox.clear(context)
}
