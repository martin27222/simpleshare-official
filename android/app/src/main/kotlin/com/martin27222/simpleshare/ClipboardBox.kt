// WHAT: Zwischenablage lesen, schreiben und leeren (PLAN D12, D14, D28, D29, R10) samt dem kleinen Anbieter, über den andere Apps ein kopiertes Bild lesen.
// WHY: eigene Kopie des Bildes: die App löscht ihre Empfangskopie sofort; die Zwischenablage braucht das Bild, bis es geleert wird.
package com.martin27222.simpleshare

import android.content.ClipData
import android.content.ClipDescription
import android.content.ClipboardManager
import android.content.ContentProvider
import android.content.ContentValues
import android.content.Context
import android.database.Cursor
import android.database.MatrixCursor
import android.net.Uri
import android.os.ParcelFileDescriptor
import android.os.PersistableBundle
import android.provider.OpenableColumns
import android.webkit.MimeTypeMap
import java.io.File
import java.io.FileNotFoundException
import java.util.UUID

private const val CLIP_AUTHORITY = "com.martin27222.simpleshare.clip"

// WHY als Text statt Konstante: `ClipDescription.EXTRA_IS_SENSITIVE` gibt es erst ab API 33;
// der Schlüssel wirkt laut Android-Doku auch davor.
private const val EXTRA_IS_SENSITIVE = "android.content.extra.IS_SENSITIVE"

private fun clipDir(context: Context) = File(context.cacheDir, "clip")

class ClipboardBox(private val context: Context, private val storage: Storage) {
    private val manager get() = context.getSystemService(ClipboardManager::class.java)

    /** Als „sensibel" markiert: das System zeigt keine Vorschau des Inhalts (PLAN D5). */
    private fun sensitive(clip: ClipData): ClipData = clip.apply {
        description.extras = PersistableBundle().apply { putBoolean(EXTRA_IS_SENSITIVE, true) }
    }

    fun setText(text: String) {
        manager.setPrimaryClip(sensitive(ClipData.newPlainText("", text)))
    }

    fun setImage(path: String, mime: String) {
        val dir = clipDir(context).apply {
            deleteRecursively()
            mkdirs()
        }
        val extension = MimeTypeMap.getSingleton().getExtensionFromMimeType(mime) ?: "bin"
        val copy = File(dir, "${UUID.randomUUID()}.$extension")
        File(path).copyTo(copy)
        val uri = Uri.Builder().scheme("content").authority(CLIP_AUTHORITY).appendPath(copy.name).build()
        manager.setPrimaryClip(sensitive(ClipData(ClipDescription("", arrayOf(mime)), ClipData.Item(uri))))
    }

    /**
     * Inhalt der Zwischenablage: `{text}` oder `{files}` (ein Bild, hereinkopiert) oder `null` (leer).
     * Nur mit Fokus aufrufen (stellt die Brücke sicher).
     */
    fun read(): Map<String, Any>? {
        val clip = manager.primaryClip ?: return null
        if (clip.itemCount == 0) {
            return null
        }
        val item = clip.getItemAt(0)
        val uri = item.uri
        if (uri != null && context.contentResolver.getType(uri)?.startsWith("image/") == true) {
            return storage.copyIn(uri)?.let { mapOf("files" to listOf(it)) }
        }
        val text = item.coerceToText(context)?.toString()
        return if (text.isNullOrEmpty()) null else mapOf("text" to text)
    }

    companion object {
        /** Leert die Zwischenablage ohne Prüfung (PLAN D29: im Hintergrund darf Android nicht lesen). */
        fun clear(context: Context) {
            context.getSystemService(ClipboardManager::class.java).clearPrimaryClip()
            clipDir(context).deleteRecursively()
        }
    }
}

/**
 * Gibt genau die Dateien aus dem Ordner `clip` zum Lesen heraus – nichts sonst.
 * Nicht exportiert; Zugriff bekommt nur, wem das System ihn beim Einfügen gewährt.
 */
class ClipProvider : ContentProvider() {
    override fun onCreate(): Boolean = true

    private fun fileFor(uri: Uri): File {
        val dir = clipDir(context ?: throw FileNotFoundException())
        val name = uri.lastPathSegment ?: throw FileNotFoundException()
        val file = File(dir, name)
        // WHY: der Name darf nie aus dem Ordner herausführen.
        if (uri.pathSegments.size != 1 || file.canonicalFile.parentFile != dir.canonicalFile || !file.isFile) {
            throw FileNotFoundException()
        }
        return file
    }

    override fun openFile(uri: Uri, mode: String): ParcelFileDescriptor {
        if (mode != "r") {
            throw FileNotFoundException("Nur lesen")
        }
        return ParcelFileDescriptor.open(fileFor(uri), ParcelFileDescriptor.MODE_READ_ONLY)
    }

    override fun getType(uri: Uri): String =
        MimeTypeMap.getSingleton().getMimeTypeFromExtension(fileFor(uri).extension)
            ?: "application/octet-stream"

    override fun query(
        uri: Uri,
        projection: Array<out String>?,
        selection: String?,
        selectionArgs: Array<out String>?,
        sortOrder: String?,
    ): Cursor {
        val file = fileFor(uri)
        return MatrixCursor(arrayOf(OpenableColumns.DISPLAY_NAME, OpenableColumns.SIZE)).apply {
            addRow(arrayOf<Any>(file.name, file.length()))
        }
    }

    override fun insert(uri: Uri, values: ContentValues?): Uri? = null

    override fun delete(uri: Uri, selection: String?, selectionArgs: Array<out String>?): Int = 0

    override fun update(
        uri: Uri,
        values: ContentValues?,
        selection: String?,
        selectionArgs: Array<out String>?,
    ): Int = 0
}
