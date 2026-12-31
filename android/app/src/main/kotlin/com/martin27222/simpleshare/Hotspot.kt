// WHAT: Eigener WLAN-Hotspot ohne Internet für „Mit Person in der Nähe teilen" (PLAN D42 Weg 2, H1).
// WHY: Local-only-Hotspot: braucht keine Sonderrechte, Netzname und Passwort wählt das System je Start neu; die App liefert nur Name + Passwort an Dart (Entscheidungen fallen dort).
package com.martin27222.simpleshare

import android.content.Context
import android.net.wifi.SoftApConfiguration
import android.net.wifi.WifiManager
import android.os.Handler

class Hotspot(context: Context, private val main: Handler, private val network: NetworkWatch) {
    private val wifi = context.applicationContext.getSystemService(WifiManager::class.java)
    private var reservation: WifiManager.LocalOnlyHotspotReservation? = null

    /** Startet den Hotspot; [reply] bekommt genau einmal `{ssid, passphrase}` oder `{error}`. */
    fun start(reply: (Map<String, String>) -> Unit) {
        stop()
        var answered = false
        fun once(value: Map<String, String>) {
            if (!answered) {
                answered = true
                reply(value)
            }
        }
        val callback = object : WifiManager.LocalOnlyHotspotCallback() {
            override fun onStarted(started: WifiManager.LocalOnlyHotspotReservation) {
                reservation = started
                val config = started.softApConfiguration
                val credentials = credentials(config)
                if (credentials == null) {
                    // WHY ablehnen: ohne Passwort wäre das Netz offen (B5 verlangt WPA).
                    stop()
                    once(mapOf("error" to "generic"))
                } else {
                    once(credentials)
                }
            }

            override fun onStopped() {
                reservation = null
                network.endAppHotspot()
            }

            override fun onFailed(reason: Int) {
                network.endAppHotspot()
                once(mapOf("error" to errorName(reason)))
            }
        }
        network.beginAppHotspot()
        try {
            wifi.startLocalOnlyHotspot(callback, main)
        } catch (e: SecurityException) {
            network.endAppHotspot()
            once(mapOf("error" to "permissionDenied"))
        } catch (e: IllegalStateException) {
            network.endAppHotspot()
            once(mapOf("error" to "generic"))
        }
    }

    fun stop() {
        reservation?.close()
        reservation = null
        network.endAppHotspot()
    }

    private fun credentials(config: SoftApConfiguration): Map<String, String>? {
        @Suppress("DEPRECATION") // WHY: `wifiSsid` liefert Text in Anführungszeichen oder Hex.
        val ssid = config.ssid
        val passphrase = config.passphrase
        val secured = config.securityType != SoftApConfiguration.SECURITY_TYPE_OPEN
        return if (ssid == null || passphrase == null || !secured) {
            null
        } else {
            mapOf("ssid" to ssid, "passphrase" to passphrase)
        }
    }

    /** Namen wie `HotspotError` in Dart. */
    private fun errorName(reason: Int): String = when (reason) {
        WifiManager.LocalOnlyHotspotCallback.ERROR_NO_CHANNEL -> "noChannel"
        WifiManager.LocalOnlyHotspotCallback.ERROR_INCOMPATIBLE_MODE -> "incompatibleMode"
        WifiManager.LocalOnlyHotspotCallback.ERROR_TETHERING_DISALLOWED -> "tetheringDisallowed"
        else -> "generic"
    }
}
