// WHAT: Netz-Fakten für Dart: jede eigene IPv4-Adresse mit Präfixlänge und der Art ihres Netzes, dazu „getaktet" (PLAN D9, D26, D42, R11), inkl. des eigenen WLAN-Hotspots (H8) und Name + Sicherung des WLANs (D27).  Meldet Änderungen.
// WHY: nur Fakten: an welchen Adressen der Empfangs-Port geöffnet wird, entscheidet Dart (`core/discovery/own_addresses.dart`).
package com.martin27222.simpleshare

import android.content.Context
import android.location.LocationManager
import android.net.ConnectivityManager
import android.net.LinkProperties
import android.net.Network
import android.net.NetworkCapabilities
import android.net.NetworkRequest
import android.net.wifi.WifiInfo
import android.os.Build
import android.os.Handler
import android.os.Looper
import java.net.Inet4Address
import java.net.InterfaceAddress
import java.net.NetworkInterface
import java.util.concurrent.ConcurrentHashMap

private const val SETTLE_MS = 1000L

// WHY Abfrage im Takt: Android meldet Hotspot an/aus nur über versteckte Systemmeldungen, die
// zusätzliche Rechte bräuchten bzw. vermutlich nicht ankommen.  Die Abfrage liest nur die eigenen
// Schnittstellen (kein Binder-Aufruf) und gleicht erst bei einer Änderung voll ab.
private const val HOTSPOT_POLL_MS = 5_000L

// Namen, unter denen Android einen WLAN-Hotspot aufspannt (AOSP: wlanN, apN, bridged ap_br_*;
// Qualcomm: swlanN; manche Hersteller: softapN).  WHY Erlaubt-Liste der Namen: USB-/Bluetooth-
// Tethering (rndis*, usb*, ncm*, bt-pan) und Wi-Fi Direct (p2p*) bleiben zu (D26).
private val HOTSPOT_NAME = Regex("^(wlan\\d+|swlan\\d+|softap\\d+|ap\\d+|ap_br_[A-Za-z0-9_]+)$")

/** Eine eigene IPv4-Adresse einer Schnittstelle: Name, Adresse, Präfixlänge (D42 N8). */
private data class Nic(val name: String, val ip: String, val prefix: Int)

class NetworkWatch(private val context: Context, private val onChange: () -> Unit) {
    private val manager = context.getSystemService(ConnectivityManager::class.java)

    /**
     * Fähigkeiten je Netz, wie sie der Rückruf mit Standort-Angaben liefert (D27).  WHY eigener
     * Speicher: `getNetworkCapabilities` schwärzt den WLAN-Namen ab Android 12 immer; nur ein
     * Rückruf mit `FLAG_INCLUDE_LOCATION_INFO` enthält ihn (bei vorhandenem Standort-Recht).
     */
    private val located = ConcurrentHashMap<Network, NetworkCapabilities>()
    private val main = Handler(Looper.getMainLooper())
    private var lastReported: Map<String, Any>? = null

    private val check = Runnable {
        val now = facts()
        if (now != lastReported) {
            lastReported = now
            onChange()
        }
    }

    private var lastHotspot: List<Nic> = emptyList()

    private val poll = object : Runnable {
        override fun run() {
            val now = candidates() + appHotspot()
            if (now != lastHotspot) {
                lastHotspot = now
                settle()
            }
            main.postDelayed(this, HOTSPOT_POLL_MS)
        }
    }

    // WHY vor `init`: Kotlin setzt Felder in der Reihenfolge der Datei.
    private val wifiRequest = NetworkRequest.Builder()
        .addTransportType(NetworkCapabilities.TRANSPORT_WIFI)
        .build()

    private val wifiCallback = object : ConnectivityManager.NetworkCallback(
        ConnectivityManager.NetworkCallback.FLAG_INCLUDE_LOCATION_INFO,
    ) {
        // WHY ohne Wartezeit: wechselt das WLAN bei gleicher Adresse, darf der Port nicht im alten
        // Vertrauen offen bleiben (PLAN D27).
        override fun onCapabilitiesChanged(network: Network, capabilities: NetworkCapabilities) {
            located[network] = capabilities
            checkNow()
        }

        override fun onLost(network: Network) {
            located.remove(network)
            checkNow()
        }
    }

    init {
        // WHY ohne NOT_VPN: sonst kämen VPN-Netze (Tailscale) hier nie an.
        val all = NetworkRequest.Builder()
            .removeCapability(NetworkCapabilities.NET_CAPABILITY_NOT_VPN)
            .build()
        manager.registerNetworkCallback(all, object : ConnectivityManager.NetworkCallback() {
            override fun onAvailable(network: Network) = settle()
            override fun onLost(network: Network) = settle()
            override fun onLinkPropertiesChanged(network: Network, properties: LinkProperties) = settle()
            override fun onCapabilitiesChanged(network: Network, capabilities: NetworkCapabilities) = settle()
        })
        manager.registerNetworkCallback(wifiRequest, wifiCallback)
        main.postDelayed(poll, HOTSPOT_POLL_MS)
    }

    /**
     * Nach Erteilen des Standort-Rechts bzw. beim Öffnen der App: Rückruf neu anmelden, damit
     * Android die Fähigkeiten erneut (jetzt mit Namen) liefert.  WHY: bereits gelieferte
     * Fähigkeiten bleiben geschwärzt.
     */
    fun refreshWifi() {
        // WHY ohne Leeren: Android liefert nach der Anmeldung jedes WLAN neu; dazwischen sollen
        // keine Fakten „nicht lesbar" den Port kurz schließen.  Verschwundene Netze stehen nicht
        // mehr in `allNetworks` und werden nie gelesen.
        manager.unregisterNetworkCallback(wifiCallback)
        manager.registerNetworkCallback(wifiRequest, wifiCallback)
    }

    /**
     * Schnittstellen, die es vor dem Start des App-Hotspots schon gab; `null` = kein App-Hotspot
     * oder nicht lesbar.  WHY: wie Android den App-Hotspot benennt und ob der ConnectivityManager
     * ihn als Netz führt, ist je Gerät verschieden (Pixel 9: nicht erkannt).  Neu seit dem Start
     * ist eindeutig, unabhängig von Name und Netzart.
     */
    private var baseline: Set<String>? = null

    /** Vor `startLocalOnlyHotspot` rufen. */
    fun beginAppHotspot() {
        baseline = try {
            NetworkInterface.getNetworkInterfaces()?.toList().orEmpty().map { it.name }.toSet()
        } catch (e: java.net.SocketException) {
            // WHY null: ohne Vergleich gälte jede Schnittstelle (auch WLAN) als neu (B5).
            null
        }
    }

    fun endAppHotspot() {
        if (baseline != null) {
            baseline = null
            settle()
        }
    }

    /**
     * App-Hotspot: jede seit [beginAppHotspot] neue Schnittstelle mit IPv4-Adresse.
     * WHY ohne `isUp`: Apps dürfen die Link-Liste nicht lesen; bionic liest die Flags dann über
     * einen Ersatzweg, der scheitern kann (unverifiziert, ob auf dem Pixel 9).  Die Adresse reicht;
     * der Vergleich endet mit dem Hotspot.
     */
    private fun appHotspot(): List<Nic> {
        val before = baseline ?: return emptyList()
        return try {
            NetworkInterface.getNetworkInterfaces()?.toList().orEmpty()
                .filter { !it.isLoopback && it.name !in before }
                .flatMap { nics(it) }
        } catch (e: java.net.SocketException) {
            emptyList()
        }
    }

    /** IPv4-Adressen einer Schnittstelle mit Präfixlänge. */
    private fun nics(nic: NetworkInterface): List<Nic> =
        nic.interfaceAddresses.orEmpty().mapNotNull { entry: InterfaceAddress? ->
            val address = entry ?: return@mapNotNull null
            val ip = (address.address as? Inet4Address)?.hostAddress ?: return@mapNotNull null
            Nic(nic.name, ip, address.networkPrefixLength.toInt())
        }

    private fun checkNow() {
        main.removeCallbacks(check)
        main.post(check)
    }

    /** WHY warten: ein Netzwechsel löst mehrere Meldungen kurz nacheinander aus. */
    private fun settle() {
        main.removeCallbacks(check)
        main.postDelayed(check, SETTLE_MS)
    }

    fun facts(): Map<String, Any> {
        val app = appHotspot()
        val appNames = app.map { it.name }.toSet()
        @Suppress("DEPRECATION") // Einzige Abfrage aller Netze ohne eigenen Zustand.
        val networks = manager.allNetworks.toList()
        val interfaces = networks.flatMap { network ->
            val capabilities = manager.getNetworkCapabilities(network)
            val properties = manager.getLinkProperties(network)
            // WHY App-Hotspot hier überspringen: führt der ConnectivityManager ihn als Netz, käme
            // dieselbe Adresse sonst zusätzlich als WLAN an.
            if (capabilities == null || properties == null || properties.interfaceName in appNames) {
                emptyList()
            } else {
                val transport = transportOf(capabilities)
                // WHY nur bei WLAN: Dart liest Name + Sicherung genau für die Art „wifi".
                val wifi = if (transport == "wifi") wifiOf(network) else emptyMap()
                properties.linkAddresses.filter { it.address is Inet4Address }.mapNotNull { link ->
                    link.address.hostAddress?.let {
                        mapOf("ip" to it, "prefix" to link.prefixLength, "transport" to transport) + wifi
                    }
                }
            }
        }
        // WHY nach Name: jede Schnittstelle, die der ConnectivityManager als Netz führt (auch ohne
        // Fähigkeiten oder noch im Aufbau), ist kein System-Hotspot – sonst gälte das WLAN des
        // Handys (`wlan0`) kurz als Hotspot.
        val listed = networks.mapNotNull { manager.getLinkProperties(it)?.interfaceName }.toSet()
        val system = candidates().filter { it.name !in listed && it.name !in appNames }
        val hotspot = (system + app).map { mapOf("ip" to it.ip, "prefix" to it.prefix, "transport" to "hotspot") }
        return mapOf("interfaces" to interfaces + hotspot, "metered" to manager.isActiveNetworkMetered)
    }

    /**
     * Mögliche Hotspot-Schnittstellen mit IPv4-Adresse (H8).  WHY über `NetworkInterface`:
     * der ConnectivityManager führt Tethering-Schnittstellen nicht als Netz.  Welche davon er doch
     * führt, filtert [facts] heraus.
     */
    private fun candidates(): List<Nic> = try {
        NetworkInterface.getNetworkInterfaces()?.toList().orEmpty()
            .filter { it.isUp && !it.isLoopback && HOTSPOT_NAME.matches(it.name) }
            .flatMap { nics(it) }
    } catch (e: java.net.SocketException) {
        // WHY leer statt Absturz: Fehler beim Lesen = kein Hotspot = Port dort zu (sichere Seite).
        emptyList()
    }

    /**
     * Lesbarer Netz-Befund für die Fehleranzeige (Hotspot ohne Adresse): alle Schnittstellen mit
     * Flag „up" und IPv4, dazu jedes Netz des ConnectivityManager mit seiner Art.
     * WHY: wie Android den App-Hotspot meldet, ist je Version/Hersteller verschieden und nur auf
     * dem Gerät prüfbar.  Bleibt lokal auf dem Bildschirm.
     */
    fun diagnosis(): String {
        val nics = try {
            NetworkInterface.getNetworkInterfaces()?.toList().orEmpty().map { nic ->
                val up = try { nic.isUp.toString() } catch (e: java.net.SocketException) { "?" }
                "${nic.name} up=$up ${shown(nic.inetAddresses.toList())}"
            }
        } catch (e: java.net.SocketException) {
            listOf("Schnittstellen nicht lesbar: ${e.message}")
        }
        @Suppress("DEPRECATION") // wie in [facts].
        val nets = manager.allNetworks.toList().map { network ->
            val properties = manager.getLinkProperties(network)
            val capabilities = manager.getNetworkCapabilities(network)
            val kind = capabilities?.let { transportOf(it) } ?: "ohne Fähigkeiten"
            "net ${properties?.interfaceName} $kind ${shown(properties?.linkAddresses.orEmpty().map { it.address })}"
        }
        val before = "vorher: ${baseline?.sorted()?.joinToString(",") ?: "-"}"
        return "Android ${Build.VERSION.SDK_INT}\n" + (listOf(before) + nics + nets).joinToString("\n")
    }

    /** WHY nur private Adressen im Klartext: der Befund wird kopiert und weitergegeben. */
    private fun shown(addresses: List<java.net.InetAddress>): String =
        addresses.filterIsInstance<Inet4Address>()
            .map { if (it.isSiteLocalAddress) it.hostAddress ?: "?" else "öffentlich" }
            .joinToString(",")

    /**
     * Name + Sicherung des WLANs [network] (D27): `ssid` + `wifiSecurity` (Rohwert von
     * `WifiInfo.getCurrentSecurityType`, Dart ordnet ihn zu) oder `wifiUnreadable` mit Grund.
     * WHY Rohwert: nativer Code entscheidet nichts (`lib/platform/wifi_report.dart`).
     */
    private fun wifiOf(network: Network): Map<String, Any> {
        val info = located[network]?.transportInfo as? WifiInfo
        val ssid = info?.ssid
        // WHY nur in Anführungszeichen: ohne sie meldet Android einen Namen, der kein UTF-8 ist
        // (als Hex), oder `<unknown ssid>` (geschwärzt).
        if (info != null && ssid != null && ssid.length >= 2 && ssid.startsWith("\"") && ssid.endsWith("\"")) {
            return mapOf("ssid" to ssid.substring(1, ssid.length - 1), "wifiSecurity" to info.currentSecurityType)
        }
        return mapOf("wifiUnreadable" to unreadableReason())
    }

    private fun unreadableReason(): String {
        val granted = hasFineLocation(context)
        val locationOn = context.getSystemService(LocationManager::class.java)?.isLocationEnabled == true
        return when {
            !granted -> "permission"
            !locationOn -> "locationOff"
            else -> "unknown"
        }
    }

    /** WHY VPN zuerst: ein VPN-Netz trägt zusätzlich die Art des Netzes darunter. */
    private fun transportOf(capabilities: NetworkCapabilities): String = when {
        capabilities.hasTransport(NetworkCapabilities.TRANSPORT_VPN) -> "vpn"
        capabilities.hasTransport(NetworkCapabilities.TRANSPORT_WIFI) -> "wifi"
        capabilities.hasTransport(NetworkCapabilities.TRANSPORT_ETHERNET) -> "ethernet"
        capabilities.hasTransport(NetworkCapabilities.TRANSPORT_CELLULAR) -> "cellular"
        else -> "other"
    }
}
