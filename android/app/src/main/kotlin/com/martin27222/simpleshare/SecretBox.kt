// WHAT: Sicherer Speicher für die Identität (Geräteschlüssel, Gruppenschlüssel, App-Passwort).  Jeder Wert liegt als Datei im App-Ordner, verschlüsselt mit einem AES-256-GCM-Schlüssel, der den Android-Keystore nie verlässt.
// WHY: selbst statt `flutter_secure_storage`: das Paket zieht über seine Windows-Seite `path_provider` und damit weitere native Bauteile in die Android-App.
package com.martin27222.simpleshare

import android.content.Context
import android.security.keystore.KeyGenParameterSpec
import android.security.keystore.KeyProperties
import java.io.File
import java.security.KeyStore
import javax.crypto.Cipher
import javax.crypto.KeyGenerator
import javax.crypto.SecretKey
import javax.crypto.spec.GCMParameterSpec

private const val KEYSTORE = "AndroidKeyStore"
private const val KEY_ALIAS = "simpleshare.secrets.v1"
private const val TRANSFORMATION = "AES/GCM/NoPadding"
private const val IV_BYTES = 12
private const val TAG_BITS = 128
private val NAME = Regex("[a-z]{1,32}")

class SecretBox(context: Context) {
    private val dir = File(context.filesDir, "secrets")

    private fun file(name: String): File {
        require(NAME.matches(name)) { "Ungültiger Name" }
        return File(dir, name)
    }

    private fun key(): SecretKey {
        val store = KeyStore.getInstance(KEYSTORE).apply { load(null) }
        (store.getKey(KEY_ALIAS, null) as? SecretKey)?.let { return it }
        val spec = KeyGenParameterSpec.Builder(
            KEY_ALIAS,
            KeyProperties.PURPOSE_ENCRYPT or KeyProperties.PURPOSE_DECRYPT,
        )
            .setBlockModes(KeyProperties.BLOCK_MODE_GCM)
            .setEncryptionPaddings(KeyProperties.ENCRYPTION_PADDING_NONE)
            .setKeySize(256)
            .build()
        return KeyGenerator.getInstance(KeyProperties.KEY_ALGORITHM_AES, KEYSTORE).run {
            init(spec)
            generateKey()
        }
    }

    /** Gespeichert: iv(12) ‖ ciphertext ‖ tag.  Der Name ist mitgesichert (AAD): Dateien lassen sich nicht vertauschen. */
    fun write(name: String, value: String) {
        val target = file(name)
        val cipher = Cipher.getInstance(TRANSFORMATION).apply {
            init(Cipher.ENCRYPT_MODE, key())
            updateAAD(name.toByteArray())
        }
        val sealed = cipher.iv + cipher.doFinal(value.toByteArray())
        dir.mkdirs()
        // WHY tmp + rename: nie eine halbe Datei (wie im Dart-Kern).
        val tmp = File(dir, "$name.tmp")
        tmp.writeBytes(sealed)
        if (!tmp.renameTo(target)) {
            throw java.io.IOException("Geheimnis nicht speicherbar")
        }
    }

    fun read(name: String): String? {
        val source = file(name)
        if (!source.exists()) {
            return null
        }
        val sealed = source.readBytes()
        val cipher = Cipher.getInstance(TRANSFORMATION).apply {
            init(Cipher.DECRYPT_MODE, key(), GCMParameterSpec(TAG_BITS, sealed, 0, IV_BYTES))
            updateAAD(name.toByteArray())
        }
        return String(cipher.doFinal(sealed, IV_BYTES, sealed.size - IV_BYTES))
    }

    fun delete(name: String) {
        file(name).delete()
    }
}
