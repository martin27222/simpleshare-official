// WHAT: Dateien zwischen Android und dem App-Ordner bewegen: Geteiltes hereinkopieren, Empfangenes in Downloads, Galerie oder einen gewählten Ordner schreiben (PLAN D11, D31, R6).
// WHY: MediaStore/Dokument-Schnittstelle: beides kommt ohne Speicher-Berechtigung aus.
package com.martin27222.simpleshare

import android.content.ContentValues
import android.content.Context
import android.content.Intent
import android.net.Uri
import android.provider.DocumentsContract
import android.provider.MediaStore
import android.provider.OpenableColumns
import java.io.File
import java.io.IOException
import java.util.UUID

class Storage(private val context: Context) {
    private val resolver get() = context.contentResolver
    private val incoming = File(context.cacheDir, "incoming")

    /** Reste eines früheren Laufs (Kopien, die Dart nie abgeholt hat). */
    fun clearIncoming() {
        incoming.deleteRecursively()
    }

    /**
     * Kopiert den Inhalt hinter [uri] in den Zwischenordner.  `null`, wenn er nicht lesbar ist.
     * WHY nur `content:`: eine fremde App dürfte sonst per `file:`-Adresse auf Dateien dieser
     * App zeigen und sie so versenden lassen.
     */
    fun copyIn(uri: Uri): Map<String, String?>? {
        if (uri.scheme != "content") {
            return null
        }
        incoming.mkdirs()
        val target = File(incoming, UUID.randomUUID().toString())
        try {
            val input = resolver.openInputStream(uri) ?: return null
            input.use { source -> target.outputStream().use { source.copyTo(it) } }
        } catch (e: IOException) {
            target.delete()
            return null
        } catch (e: SecurityException) {
            target.delete()
            return null
        }
        return mapOf("path" to target.path, "name" to displayName(uri), "mime" to resolver.getType(uri))
    }

    private fun displayName(uri: Uri): String =
        resolver.query(uri, arrayOf(OpenableColumns.DISPLAY_NAME), null, null, null)?.use { cursor ->
            if (cursor.moveToFirst() && !cursor.isNull(0)) cursor.getString(0) else null
        } ?: ""

    /** [target]: `downloads`, `gallery` oder `folder` (dann mit [folder]).  Wirft, wenn es scheitert. */
    fun save(path: String, name: String, mime: String, target: String, folder: String?) {
        val destination = when (target) {
            "downloads" -> insert(MediaStore.Downloads.EXTERNAL_CONTENT_URI, name, mime, "Download")
            "gallery" -> insertMedia(name, mime)
            "folder" -> createInFolder(Uri.parse(folder ?: throw IOException("Ordner fehlt")), name, mime)
            else -> throw IllegalArgumentException("Unbekanntes Ziel $target")
        }
        try {
            val output = resolver.openOutputStream(destination) ?: throw IOException("Ziel nicht schreibbar")
            output.use { sink -> File(path).inputStream().use { it.copyTo(sink) } }
            if (target != "folder") {
                // Erst jetzt für andere Apps sichtbar: nie eine halbe Datei.
                val done = ContentValues().apply { put(MediaStore.MediaColumns.IS_PENDING, 0) }
                resolver.update(destination, done, null, null)
            }
        } catch (e: Exception) {
            remove(destination, target)
            throw e
        }
    }

    private fun insertMedia(name: String, mime: String): Uri = when {
        mime.startsWith("image/") ->
            insert(MediaStore.Images.Media.EXTERNAL_CONTENT_URI, name, mime, "Pictures/SimpleShare")
        mime.startsWith("video/") ->
            insert(MediaStore.Video.Media.EXTERNAL_CONTENT_URI, name, mime, "Movies/SimpleShare")
        else -> throw IllegalArgumentException("Kein Bild oder Video: $mime")
    }

    private fun insert(collection: Uri, name: String, mime: String, relativePath: String): Uri {
        val values = ContentValues().apply {
            put(MediaStore.MediaColumns.DISPLAY_NAME, name)
            put(MediaStore.MediaColumns.MIME_TYPE, mime)
            put(MediaStore.MediaColumns.RELATIVE_PATH, relativePath)
            put(MediaStore.MediaColumns.IS_PENDING, 1)
        }
        return resolver.insert(collection, values) ?: throw IOException("Eintrag nicht anlegbar")
    }

    private fun createInFolder(tree: Uri, name: String, mime: String): Uri {
        val parent = DocumentsContract.buildDocumentUriUsingTree(tree, DocumentsContract.getTreeDocumentId(tree))
        return DocumentsContract.createDocument(resolver, parent, mime, name)
            ?: throw IOException("Datei im Ordner nicht anlegbar")
    }

    private fun remove(destination: Uri, target: String) {
        try {
            if (target == "folder") {
                DocumentsContract.deleteDocument(resolver, destination)
            } else {
                resolver.delete(destination, null, null)
            }
        } catch (e: Exception) {
            // Der eigentliche Fehler wird gemeldet; der Rest bleibt als leere Datei zurück.
        }
    }

    /** Merkt die Freigabe für einen gewählten Zielordner dauerhaft und liefert Kennung + Namen. */
    fun adoptFolder(tree: Uri): Map<String, String> {
        resolver.takePersistableUriPermission(
            tree,
            Intent.FLAG_GRANT_READ_URI_PERMISSION or Intent.FLAG_GRANT_WRITE_URI_PERMISSION,
        )
        val document = DocumentsContract.buildDocumentUriUsingTree(tree, DocumentsContract.getTreeDocumentId(tree))
        val label = resolver.query(
            document,
            arrayOf(DocumentsContract.Document.COLUMN_DISPLAY_NAME),
            null,
            null,
            null,
        )?.use { cursor -> if (cursor.moveToFirst() && !cursor.isNull(0)) cursor.getString(0) else null }
        return mapOf("folder" to tree.toString(), "label" to (label ?: ""))
    }
}
