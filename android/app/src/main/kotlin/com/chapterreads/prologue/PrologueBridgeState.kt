package com.chapterreads.prologue

/**
 * Shared in-process state bridging Prologue's Flutter engine with
 * [PrologueContentProvider] so Chapter receives instant live playback
 * snapshots when Prologue is running, and falls back to `audiobooks.json`
 * on disk when Prologue is closed.
 */
object PrologueBridgeState {
    @Volatile
    var booksJson: String? = null

    @Volatile
    var nowPlayingJson: String? = null
}
