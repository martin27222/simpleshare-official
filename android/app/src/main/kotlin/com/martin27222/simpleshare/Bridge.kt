// WHAT: Brücke zwischen Dart und Android: EIN Kanal, über den Dart Aufträge erteilt und Android Ereignisse meldet.
// WHY: nur ausführen: jede Entscheidung fällt in Dart (`lib/app`); hier steht kein „wenn … dann" über Einstellungen oder Inhalte (Constitution: Entscheiden ≠ Ausführen).
package com.martin27222.simpleshare

import android.Manifest
import android.app.Activity
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.net.Uri
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.provider.DocumentsContract
import android.provider.Settings
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.lang.ref.WeakReference
import java.util.concurrent.Executors

const val ACTION_SEND_CLIPBOARD = "com.martin27222.simpleshare.SEND_CLIPBOARD"
const val ACTION_NOTICE = "com.martin27222.simpleshare.NOTICE"
const val EXTRA_NOTICE_ACTION = "action"
const val EXTRA_NOTICE_ITEM = "itemId"

private const val CHANNEL = "simpleshare/platform"
private const val REQUEST_FILES = 4101
private const val REQUEST_FOLDER = 4102
private const val REQUEST_NOTIFICATIONS = 4103
private const val REQUEST_NEARBY = 4104
private const val REQUEST_LOCATION = 4105
private const val PREFS_BRIDGE = "bridge"
private const val PREF_LOCATION_ASKED = "locationAsked"
private const val FOCUS_WAIT_MS = 3000L

class Bridge(private val context: Context, messenger: BinaryMessenger) :
    MethodChannel.MethodCallHandler {
    private val channel = MethodChannel(messenger, CHANNEL)
    private val main = Handler(Looper.getMainLooper())

    // WHY ein Thread: Datei-Aufträge laufen nacheinander und nie auf dem Haupt-Thread.
    private val io = Executors.newSingleThreadExecutor()
    private val storage = Storage(context)
    private val clipboard = ClipboardBox(context, storage)
    private val notices = Notices(context)
    private val secrets = SecretBox(context)
    private val network = NetworkWatch(context) { emit("networkChanged", null) }
    private val hotspot = Hotspot(context, main, network)

    private var activity = WeakReference<MainActivity>(null)
    private var dartReady = false
    private val waitingForDart = ArrayList<() -> Unit>()
    private var waitingForFocus: (() -> Unit)? = null
    private var pendingResult: MethodChannel.Result? = null

    // Hotspot-Start, der auf das Recht „Geräte in der Nähe" wartet.
    private var pendingHotspot: MethodChannel.Result? = null

    // Frage nach dem Standort-Recht für den WLAN-Namen (PLAN D27).
    private var pendingLocation: MethodChannel.Result? = null

    init {
        channel.setMethodCallHandler(this)
        io.execute { storage.clearIncoming() }
    }

    // --- Fenster ---

    fun attach(activity: MainActivity) {
        this.activity = WeakReference(activity)
    }

    fun detach(activity: MainActivity) {
        if (this.activity.get() === activity) {
            this.activity = WeakReference(null)
            // WHY: ohne Fenster kommt keine Antwort mehr; sonst sperrte die Frage jede weitere.
            pendingLocation?.success("denied")
            pendingLocation = null
            // WHY: ohne Fenster kommt keine Antwort auf die Rechte-Frage mehr; Dart wartete ewig.
            pendingHotspot?.success(mapOf("error" to "permissionDenied"))
            pendingHotspot = null
        }
    }

    /** Fenster sichtbar: Empfangsdienst ggf. mit „Standort" neu starten (PLAN D27). */
    fun onResume() {
        if (hasFineLocation(context)) {
            Background.reapplyIfLocationMissing(context)
            // WHY: Fähigkeiten, die im Hintergrund geschwärzt ankamen (Geräte-Start, Standort war
            // aus), liefert Android erst nach neuer Anmeldung mit Namen.
            network.refreshWifi()
        }
    }

    fun onFocus() {
        waitingForFocus?.let {
            waitingForFocus = null
            it()
        }
    }

    // --- Android → Dart ---

    /** Ruft Dart, sobald dessen Seite des Kanals steht. */
    private fun whenDartReady(call: () -> Unit) {
        if (dartReady) call() else waitingForDart.add(call)
    }

    private fun emit(method: String, arguments: Any?) = whenDartReady {
        channel.invokeMethod(method, arguments)
    }

    /** Hintergrund-Abruf (PLAN D10): Dart führt einen Sync-Lauf aus; [done] danach, egal wie er endet. */
    fun backgroundSync(done: () -> Unit) = whenDartReady {
        channel.invokeMethod("backgroundSync", null, object : MethodChannel.Result {
            override fun success(result: Any?) = done()
            override fun error(code: String, message: String?, details: Any?) = done()
            override fun notImplemented() = done()
        })
    }

    fun handleIntent(intent: Intent) {
        when (intent.action) {
            Intent.ACTION_SEND, Intent.ACTION_SEND_MULTIPLE -> share(intent)
            ACTION_SEND_CLIPBOARD -> emit("intent", mapOf("type" to "clipboard"))
            ACTION_NOTICE -> emit(
                "intent",
                mapOf(
                    "type" to "notice",
                    "action" to intent.getStringExtra(EXTRA_NOTICE_ACTION),
                    "itemId" to intent.getStringExtra(EXTRA_NOTICE_ITEM),
                ),
            )
        }
    }

    /** Teilen-Ziel (PLAN D28, D34): Dateien in den eigenen Zwischenordner kopieren, dann melden. */
    private fun share(intent: Intent) {
        val shortcut = intent.getStringExtra(Intent.EXTRA_SHORTCUT_ID)
        val uris = sharedUris(intent)
        val text = intent.getCharSequenceExtra(Intent.EXTRA_TEXT)?.toString()
        if (uris.isNotEmpty()) {
            io.execute {
                val files = uris.mapNotNull(storage::copyIn)
                main.post { emit("intent", mapOf("type" to "share", "files" to files, "shortcut" to shortcut)) }
            }
        } else if (text != null) {
            emit("intent", mapOf("type" to "share", "text" to text, "shortcut" to shortcut))
        }
    }

    @Suppress("DEPRECATION") // Die typisierte Variante gibt es erst ab API 33 (minSdk 31).
    private fun sharedUris(intent: Intent): List<Uri> = when (intent.action) {
        Intent.ACTION_SEND -> listOfNotNull(intent.getParcelableExtra<Uri>(Intent.EXTRA_STREAM))
        else -> intent.getParcelableArrayListExtra<Uri>(Intent.EXTRA_STREAM).orEmpty()
    }

    // --- Dart → Android ---

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "ready" -> {
                dartReady = true
                waitingForDart.toList().also { waitingForDart.clear() }.forEach { it() }
                result.success(null)
            }
            "dirs" -> result.success(
                mapOf("files" to context.filesDir.path, "cache" to context.cacheDir.path),
            )
            "deviceName" -> result.success(
                Settings.Global.getString(context.contentResolver, Settings.Global.DEVICE_NAME)
                    ?: Build.MODEL,
            )
            "secretRead" -> onIo(result) { secrets.read(call.required("key")) }
            "secretWrite" -> onIo(result) { secrets.write(call.required("key"), call.required("value")) }
            "secretDelete" -> onIo(result) { secrets.delete(call.required("key")) }
            "saveFile" -> onIo(result) {
                storage.save(
                    path = call.required("path"),
                    name = call.required("name"),
                    mime = call.required("mime"),
                    target = call.required("target"),
                    folder = call.argument("folder"),
                )
            }
            "setClipboardText" -> reply(result) { clipboard.setText(call.required("text")) }
            "setClipboardImage" -> onIo(result) {
                clipboard.setImage(call.required("path"), call.required("mime"))
            }
            "scheduleClipboardClear" -> reply(result) {
                Background.scheduleClipboardClear(context, call.required<Number>("ms").toLong())
            }
            "readClipboard" -> whenFocused(result) { onIo(result) { clipboard.read() } }
            "showNotice" -> reply(result) {
                notices.show(
                    key = call.required("key"),
                    title = call.required("title"),
                    text = call.required("text"),
                    action = call.required("action"),
                    itemId = call.argument("itemId"),
                )
            }
            "cancelNotice" -> reply(result) { notices.cancel(call.required("key")) }
            "requestNotifications" -> reply(result) { requestNotifications() }
            "network" -> reply(result) { network.facts() }
            "networkDiagnosis" -> reply(result) { network.diagnosis() }
            "applyBackground" -> reply(result) {
                Background.applyPlan(
                    context,
                    pollMinutes = call.argument<Number>("pollMinutes")?.toInt(),
                    receiveService = call.required("receiveService"),
                    readsWifiName = call.required("readsWifiName"),
                    serviceTitle = call.required("serviceTitle"),
                    serviceText = call.required("serviceText"),
                )
            }
            "syncSoon" -> reply(result) { Background.syncSoon(context) }
            "setShareTargets" -> reply(result) {
                ShareTargets.set(context, call.required<List<Map<String, String>>>("targets"))
            }
            "pickFiles" -> launch(
                result,
                REQUEST_FILES,
                Intent(Intent.ACTION_OPEN_DOCUMENT)
                    .addCategory(Intent.CATEGORY_OPENABLE)
                    .setType("*/*")
                    .putExtra(Intent.EXTRA_ALLOW_MULTIPLE, true),
            )
            "pickFolder" -> launch(
                result,
                REQUEST_FOLDER,
                folderPicker(call.argument<String>("initial")),
            )
            "moveToBack" -> reply(result) { activity.get()?.moveTaskToBack(true) }
            "hotspotStart" -> startHotspot(result)
            "hotspotStop" -> reply(result) { hotspot.stop() }
            "openWifiPanel" -> reply(result) {
                // WHY Schnellmenü: Apps dürfen WLAN seit Android 10 nicht selbst schalten (H6).
                (activity.get() ?: error("Kein Fenster")).startActivity(Intent(Settings.Panel.ACTION_WIFI))
            }
            "wifiNameAllow" -> requestLocation(result)
            "permissionSettings" -> reply(result) {
                (activity.get() ?: error("Kein Fenster")).startActivity(
                    Intent(
                        Settings.ACTION_APPLICATION_DETAILS_SETTINGS,
                        Uri.fromParts("package", context.packageName, null),
                    ),
                )
            }
            "locationSettings" -> reply(result) {
                (activity.get() ?: error("Kein Fenster")).startActivity(
                    Intent(Settings.ACTION_LOCATION_SOURCE_SETTINGS),
                )
            }
            "shareText" -> reply(result) {
                val send = Intent(Intent.ACTION_SEND)
                    .setType("text/plain")
                    .putExtra(Intent.EXTRA_TEXT, call.required<String>("text"))
                // WHY Fenster nötig: der Auswahldialog gehört zur sichtbaren App (Link fertig).
                (activity.get() ?: error("Kein Fenster")).startActivity(Intent.createChooser(send, null))
            }
            else -> result.notImplemented()
        }
    }

    /**
     * Ordnerauswahl; startet in [initial] (Kennung eines früher gewählten Ordners), falls gegeben.
     * WHY Umweg über die Dokument-Kennung: das System erwartet als Startpunkt ein Dokument, gespeichert
     * ist aber der Baum.  Unlesbare Kennung → Start im Standardordner des Systems.
     */
    private fun folderPicker(initial: String?): Intent {
        val intent = Intent(Intent.ACTION_OPEN_DOCUMENT_TREE)
        if (initial != null) {
            runCatching {
                val tree = Uri.parse(initial)
                DocumentsContract.buildDocumentUriUsingTree(
                    tree,
                    DocumentsContract.getTreeDocumentId(tree),
                )
            }.onSuccess { intent.putExtra(DocumentsContract.EXTRA_INITIAL_URI, it) }
        }
        return intent
    }

    private fun <T : Any> MethodCall.required(name: String): T =
        argument<T>(name) ?: throw IllegalArgumentException("Argument \"$name\" fehlt")

    /** Führt [body] sofort aus und meldet Ergebnis oder Fehler an Dart. */
    private fun reply(result: MethodChannel.Result, body: () -> Any?) {
        try {
            result.success(body().takeUnless { it is Unit })
        } catch (e: Exception) {
            result.error("failed", e.message, null)
        }
    }

    /** Wie [reply], aber auf dem Datei-Thread; die Antwort geht auf dem Haupt-Thread zurück. */
    private fun onIo(result: MethodChannel.Result, body: () -> Any?) = io.execute {
        val outcome = runCatching { body().takeUnless { it is Unit } }
        main.post {
            outcome.fold(
                onSuccess = result::success,
                onFailure = { result.error("failed", it.message, null) },
            )
        }
    }

    /**
     * Führt [body] aus, sobald das Fenster den Fokus hat.
     * WHY: Android gibt die Zwischenablage nur an die App mit Fokus (PLAN D28).
     * Ohne Fenster oder ohne Fokus binnen [FOCUS_WAIT_MS] lautet die Antwort „nichts" (`null`).
     */
    private fun whenFocused(result: MethodChannel.Result, body: () -> Unit) {
        val window = activity.get()
        if (window == null) {
            result.success(null)
        } else if (window.hasWindowFocus()) {
            body()
        } else {
            val waiting = { body() }
            waitingForFocus = waiting
            main.postDelayed({
                if (waitingForFocus === waiting) {
                    waitingForFocus = null
                    result.success(null)
                }
            }, FOCUS_WAIT_MS)
        }
    }

    /**
     * Local-only-Hotspot (H1).  Ab Android 13 genügt das Recht „Geräte in der Nähe" mit
     * `neverForLocation`; davor verlangt Android den genauen Standort → dort nicht angeboten.
     */
    private fun startHotspot(result: MethodChannel.Result) {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.TIRAMISU) {
            result.success(mapOf("error" to "unsupported"))
            return
        }
        val permission = Manifest.permission.NEARBY_WIFI_DEVICES
        if (context.checkSelfPermission(permission) == PackageManager.PERMISSION_GRANTED) {
            hotspot.start { result.success(it) }
            return
        }
        val window = activity.get()
        if (window == null || pendingHotspot != null) {
            result.success(mapOf("error" to "permissionDenied"))
            return
        }
        pendingHotspot = result
        window.requestPermissions(arrayOf(permission), REQUEST_NEARBY)
    }

    /**
     * Standort „Während der Nutzung" für den WLAN-Namen (PLAN D27).  WHY genau + ungefähr: Android 12+
     * lehnt eine Frage nur nach dem genauen ab; den Namen gibt es nur mit dem genauen.
     */
    private fun requestLocation(result: MethodChannel.Result) {
        val fine = Manifest.permission.ACCESS_FINE_LOCATION
        if (hasFineLocation(context)) {
            result.success("granted")
            return
        }
        val window = activity.get()
        if (window == null || pendingLocation != null) {
            result.success("denied")
            return
        }
        val prefs = context.getSharedPreferences(PREFS_BRIDGE, Context.MODE_PRIVATE)
        if (prefs.getBoolean(PREF_LOCATION_ASKED, false) && !window.shouldShowRequestPermissionRationale(fine)) {
            // WHY Fakt melden: nach „Nicht mehr fragen" zeigt Android keinen Dialog mehr (Dart öffnet
            // dann die App-Info).
            result.success("blocked")
            return
        }
        prefs.edit().putBoolean(PREF_LOCATION_ASKED, true).apply()
        pendingLocation = result
        window.requestPermissions(arrayOf(fine, Manifest.permission.ACCESS_COARSE_LOCATION), REQUEST_LOCATION)
    }

    private fun onLocationResult() {
        val result = pendingLocation ?: return
        pendingLocation = null
        val granted = hasFineLocation(context)
        if (granted) {
            network.refreshWifi()
            Background.reapply(context)
        }
        result.success(if (granted) "granted" else "denied")
    }

    fun onPermissionResult(request: Int, granted: Boolean) {
        if (request == REQUEST_LOCATION) {
            // WHY eigene Prüfung statt `granted`: wählt der Nutzer „ungefähr", ist nur eins erteilt.
            onLocationResult()
            return
        }
        if (request != REQUEST_NEARBY) {
            return
        }
        val result = pendingHotspot ?: return
        pendingHotspot = null
        if (granted) {
            hotspot.start { result.success(it) }
        } else {
            result.success(mapOf("error" to "permissionDenied"))
        }
    }

    private fun requestNotifications() {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            activity.get()?.requestPermissions(
                arrayOf(Manifest.permission.POST_NOTIFICATIONS),
                REQUEST_NOTIFICATIONS,
            )
        }
    }

    // --- Auswahl-Dialoge des Systems ---

    private fun launch(result: MethodChannel.Result, request: Int, intent: Intent) {
        val window = activity.get()
        if (window == null || pendingResult != null) {
            result.error("busy", "Kein Fenster oder Auswahl läuft schon", null)
            return
        }
        pendingResult = result
        @Suppress("DEPRECATION") // Ohne androidx gibt es nur diesen Weg.
        window.startActivityForResult(intent, request)
    }

    fun onActivityResult(request: Int, resultCode: Int, data: Intent?) {
        val result = pendingResult ?: return
        if (request != REQUEST_FILES && request != REQUEST_FOLDER) {
            return
        }
        pendingResult = null
        if (resultCode != Activity.RESULT_OK || data == null) {
            result.success(null) // Abgebrochen.
            return
        }
        when (request) {
            REQUEST_FILES -> onIo(result) { pickedUris(data).mapNotNull(storage::copyIn) }
            else -> onIo(result) { storage.adoptFolder(data.data ?: error("Ordnerauswahl ohne Adresse")) }
        }
    }

    private fun pickedUris(data: Intent): List<Uri> {
        val clip = data.clipData
        return if (clip != null) {
            (0 until clip.itemCount).mapNotNull { clip.getItemAt(it).uri }
        } else {
            listOfNotNull(data.data)
        }
    }
}
