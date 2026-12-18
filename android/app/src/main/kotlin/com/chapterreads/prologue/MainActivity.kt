package com.chapterreads.prologue

import android.app.Activity
import android.content.Intent
import android.content.pm.PackageManager
import android.net.Uri
import android.os.Bundle
import com.ryanheise.audioservice.AudioServiceActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodChannel

class MainActivity : AudioServiceActivity() {

    companion object {
        private const val BRIDGE_CHANNEL = "com.chapterreads.prologue/bridge"
        private const val LINKS_CHANNEL = "com.chapterreads.prologue/links"
        private const val REQ_LINK_CHAPTER = 4101
        private val chapterPackages = listOf(
            "com.chapterreads.chapter",
            "com.chapterreads.chapter.dev",
            "com.chapterreads.chapter.staging",
        )
    }

    private var linksSink: EventChannel.EventSink? = null
    private var pendingAuthResult: MethodChannel.Result? = null
    private var initialLink: String? = null

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        captureDeepLink(intent, emit = false)
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        setIntent(intent)
        captureDeepLink(intent, emit = true)
    }

    private fun captureDeepLink(intent: Intent?, emit: Boolean) {
        val data = intent?.data ?: return
        if (data.scheme != "prologue") return
        val uriStr = data.toString()
        if (emit && linksSink != null) {
            linksSink?.success(uriStr)
        } else {
            initialLink = uriStr
        }
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)

        EventChannel(flutterEngine.dartExecutor.binaryMessenger, LINKS_CHANNEL)
            .setStreamHandler(object : EventChannel.StreamHandler {
                override fun onListen(arguments: Any?, events: EventChannel.EventSink?) {
                    linksSink = events
                }

                override fun onCancel(arguments: Any?) {
                    linksSink = null
                }
            })

        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, BRIDGE_CHANNEL)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "getInstalledChapterPackage" -> {
                        result.success(findInstalledChapterPackage())
                    }
                    "getInitialLink" -> {
                        val link = initialLink
                        initialLink = null
                        result.success(link)
                    }
                    "openInChapter" -> {
                        val workId = call.argument<String>("workId").orEmpty()
                        val targetPkg = findInstalledChapterPackage()
                        if (targetPkg == null || workId.isEmpty()) {
                            result.success(false)
                            return@setMethodCallHandler
                        }
                        val uri = Uri.parse("chapter://book/${Uri.encode(workId)}")
                        val launchIntent = Intent(Intent.ACTION_VIEW, uri).apply {
                            setPackage(targetPkg)
                            addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                        }
                        try {
                            startActivity(launchIntent)
                            result.success(true)
                        } catch (_: Exception) {
                            result.success(false)
                        }
                    }
                    "requestChapterAuth" -> {
                        val preferredPkg = call.argument<String>("packageName")
                            ?: findInstalledChapterPackage()
                        if (preferredPkg == null) {
                            result.success(mapOf("installed" to false, "approved" to false))
                            return@setMethodCallHandler
                        }
                        if (pendingAuthResult != null) {
                            result.error("BUSY", "Chapter link already in progress", null)
                            return@setMethodCallHandler
                        }
                        val linkIntent = Intent("com.chapterreads.chapter.ACTION_LINK_PROLOGUE").apply {
                            setPackage(preferredPkg)
                        }
                        try {
                            pendingAuthResult = result
                            @Suppress("DEPRECATION")
                            startActivityForResult(linkIntent, REQ_LINK_CHAPTER)
                        } catch (e: Exception) {
                            pendingAuthResult = null
                            result.success(
                                mapOf(
                                    "installed" to true,
                                    "approved" to false,
                                    "error" to (e.message ?: "Unable to launch Chapter")
                                )
                            )
                        }
                    }
                    "updateBridgeSnapshots" -> {
                        call.argument<String>("booksJson")?.let {
                            PrologueBridgeState.booksJson = it
                        }
                        call.argument<String>("nowPlayingJson")?.let {
                            PrologueBridgeState.nowPlayingJson = it
                        }
                        result.success(null)
                    }
                    else -> result.notImplemented()
                }
            }
    }

    private fun findInstalledChapterPackage(): String? {
        for (pkg in chapterPackages) {
            try {
                @Suppress("DEPRECATION")
                packageManager.getPackageInfo(pkg, 0)
                return pkg
            } catch (_: PackageManager.NameNotFoundException) {
                // Try next flavor.
            }
        }
        return null
    }

    @Deprecated("Deprecated in Java")
    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        if (requestCode == REQ_LINK_CHAPTER) {
            val res = pendingAuthResult
            pendingAuthResult = null
            if (res != null) {
                if (resultCode == Activity.RESULT_OK && data != null) {
                    res.success(
                        mapOf(
                            "installed" to true,
                            "approved" to data.getBooleanExtra("approved", false),
                            "uid" to data.getStringExtra("uid"),
                            "email" to data.getStringExtra("email"),
                            "displayName" to data.getStringExtra("displayName"),
                            "mode" to data.getStringExtra("mode"),
                        )
                    )
                } else {
                    res.success(mapOf("installed" to true, "approved" to false))
                }
            }
            return
        }
        @Suppress("DEPRECATION")
        super.onActivityResult(requestCode, resultCode, data)
    }
}
