package com.chapterreads.prologue

import android.content.ContentProvider
import android.content.ContentValues
import android.database.Cursor
import android.net.Uri
import android.os.Bundle
import android.os.ParcelFileDescriptor
import org.json.JSONArray
import org.json.JSONObject
import java.io.File

/**
 * Exports Prologue's local audiobook index and live playback snapshot to the
 * companion Chapter app on-device without requiring network connectivity.
 */
class PrologueContentProvider : ContentProvider() {

    companion object {
        private val allowedCallers = setOf(
            "com.chapterreads.chapter",
            "com.chapterreads.chapter.dev",
            "com.chapterreads.chapter.staging",
            "com.chapterreads.prologue",
        )
    }

    override fun onCreate(): Boolean = true

    override fun call(method: String, arg: String?, extras: Bundle?): Bundle {
        enforceAllowedCaller()
        return when (method) {
            "getBooks" -> Bundle().apply {
                putString("booksJson", loadBooksJson())
            }
            "getNowPlaying" -> Bundle().apply {
                putString("nowPlayingJson", PrologueBridgeState.nowPlayingJson ?: "{}")
            }
            "findBook" -> {
                val workId = extras?.getString("workId")?.trim().orEmpty()
                val title = extras?.getString("title")?.trim().orEmpty()
                val authors = extras?.getStringArrayList("authors") ?: arrayListOf()
                val matched = findMatchingBook(workId, title, authors)
                Bundle().apply {
                    putBoolean("found", matched != null)
                    if (matched != null) {
                        putString("bookJson", matched.toString())
                    }
                }
            }
            else -> Bundle()
        }
    }

    override fun openFile(uri: Uri, mode: String): ParcelFileDescriptor? {
        enforceAllowedCaller()
        if (mode != "r") {
            throw SecurityException("Read-only provider")
        }
        val segments = uri.pathSegments
        if (segments.size == 2 && segments[0] == "cover") {
            val bookId = segments[1].replace(Regex("[^a-zA-Z0-9_-]"), "")
            val ctx = context ?: return null
            val coversDir = File(ctx.filesDir, "covers")
            for (ext in listOf(".jpg", ".png", ".webp")) {
                val f = File(coversDir, "$bookId$ext")
                if (f.exists() && f.isFile) {
                    return ParcelFileDescriptor.open(f, ParcelFileDescriptor.MODE_READ_ONLY)
                }
            }
        }
        return null
    }

    private fun enforceAllowedCaller() {
        // A caller Android can't name is refused too: the index and covers
        // are the reader's own library.
        val caller = callingPackage
        if (caller == null || !allowedCallers.contains(caller)) {
            throw SecurityException("Caller ${caller ?: "(unknown)"} is not authorized")
        }
    }

    private fun loadBooksJson(): String {
        PrologueBridgeState.booksJson?.let { return it }
        val ctx = context ?: return "[]"
        val file = File(ctx.filesDir, "audiobooks.json")
        if (!file.exists()) return "[]"
        return try {
            file.readText()
        } catch (_: Exception) {
            "[]"
        }
    }

    private fun findMatchingBook(
        workId: String,
        title: String,
        authors: List<String>,
    ): JSONObject? {
        val books = parseBooks() ?: return null
        val match = findByWorkId(books, workId) ?: findByTitle(books, title, authors)
        return match?.let { toSummaryJson(it) }
    }

    private fun parseBooks(): List<JSONObject>? {
        val arr = try {
            JSONArray(loadBooksJson())
        } catch (_: Exception) {
            return null
        }
        return (0 until arr.length()).mapNotNull { arr.optJSONObject(it) }
    }

    /** 1. A book already linked to this Chapter work. */
    private fun findByWorkId(books: List<JSONObject>, workId: String): JSONObject? {
        if (workId.isEmpty()) return null
        return books.firstOrNull {
            it.optJSONObject("chapterMatch")?.optString("workId") == workId
        }
    }

    /**
     * 2. A book with the same title, preferring one whose author matches too.
     * A book with no author to compare is used only if none matches by author.
     */
    private fun findByTitle(
        books: List<JSONObject>,
        title: String,
        authors: List<String>,
    ): JSONObject? {
        val targetTitle = normalizeText(title)
        if (targetTitle.isEmpty()) return null
        val targetAuthors = authors.map { normalizeText(it) }.filter { it.isNotEmpty() }

        var titleOnlyCandidate: JSONObject? = null
        for (obj in books) {
            if (!titlesMatch(normalizeText(bookTitleOf(obj)), targetTitle)) continue
            val bookAuthor = normalizeText(obj.optString("author"))
            if (targetAuthors.isEmpty() || bookAuthor.isEmpty()) {
                titleOnlyCandidate = titleOnlyCandidate ?: obj
            } else if (authorsMatch(bookAuthor, targetAuthors)) {
                return obj
            }
        }
        return titleOnlyCandidate
    }

    private fun bookTitleOf(obj: JSONObject): String =
        obj.optJSONObject("chapterMatch")?.optString("title")?.takeIf { it.isNotBlank() }
            ?: obj.optString("title")

    private fun titlesMatch(bookTitle: String, targetTitle: String): Boolean {
        if (bookTitle.isEmpty()) return false
        if (bookTitle == targetTitle) return true
        val longEnough = bookTitle.length >= 6 && targetTitle.length >= 6
        return longEnough && (bookTitle.contains(targetTitle) || targetTitle.contains(bookTitle))
    }

    private fun authorsMatch(bookAuthor: String, targetAuthors: List<String>): Boolean =
        targetAuthors.any { bookAuthor.contains(it) || it.contains(bookAuthor) }

    private fun toSummaryJson(obj: JSONObject): JSONObject {
        val chapters = obj.optJSONArray("chapters") ?: JSONArray()
        val completed = obj.optJSONArray("completedChapters") ?: JSONArray()
        val match = obj.optJSONObject("chapterMatch")
        return JSONObject().apply {
            put("id", obj.optString("id"))
            put("workId", match?.optString("workId") ?: "")
            put("title", match?.optString("title")?.takeIf { it.isNotBlank() } ?: obj.optString("title"))
            put("author", obj.optString("author"))
            put("durationMs", obj.optLong("durationMs", 0L))
            put("positionMs", obj.optLong("positionMs", 0L))
            put("playbackSpeed", obj.optDouble("playbackSpeed", 1.0))
            put("isCompleted", obj.optBoolean("isCompleted", false))
            put("chapterCount", chapters.length())
            put("completedChapterCount", completed.length())
            put("chapters", chapters)
            put("hasCover", obj.optString("coverPath").isNotBlank())
        }
    }

    private fun normalizeText(input: String): String =
        input.lowercase()
            .replace(Regex("[^a-z0-9\\s]"), " ")
            .replace(Regex("\\s+"), " ")
            .trim()

    override fun query(
        uri: Uri,
        projection: Array<out String>?,
        selection: String?,
        selectionArgs: Array<out String>?,
        sortOrder: String?
    ): Cursor? = null

    override fun getType(uri: Uri): String? = null
    override fun insert(uri: Uri, values: ContentValues?): Uri? = null
    override fun delete(uri: Uri, selection: String?, selectionArgs: Array<out String>?): Int = 0
    override fun update(
        uri: Uri,
        values: ContentValues?,
        selection: String?,
        selectionArgs: Array<out String>?
    ): Int = 0
}
