package com.chapterreads.prologue

import android.app.Application
import android.content.Context

/**
 * Chapter's database library (gRPC) tries a server's addresses one after another, and
 * Firestore starts over every 15 seconds: on a network where the first address doesn't
 * answer (IPv6 offered but not working) it never gets to the one that does, so nothing
 * syncs although the phone is online. These have it try them 250 ms apart instead, as
 * browsers do. gRPC reads them once, when first used, so they are set before anything else.
 */
class PrologueApplication : Application() {
    companion object {
        init {
            System.setProperty("GRPC_EXPERIMENTAL_ENABLE_NEW_PICK_FIRST", "true")
            System.setProperty("GRPC_PF_USE_HAPPY_EYEBALLS", "true")
        }
    }

    override fun attachBaseContext(base: Context) {
        super.attachBaseContext(base)
        AccountConnections.install(this)
    }
}
