package com.chapterreads.prologue

import android.content.Context
import android.net.http.HttpEngine
import android.os.Build
import androidx.annotation.RequiresApi
import java.io.InputStream
import java.io.OutputStream
import java.net.HttpURLConnection
import java.net.Proxy
import java.net.URL
import java.net.URLConnection
import java.net.URLStreamHandler

/**
 * Renewing the sign-in and the app's security check, which the database waits for once an
 * hour, goes through Java's own connections. Those try a server's addresses one after
 * another: with eight IPv6 ones that never answer, that took many minutes, and nothing
 * synced. For these servers only, Android's [HttpEngine] is used, which tries IPv4 as well
 * after a moment. Everything else, such as streaming a book, connects as before.
 */
object AccountConnections {
    private val hosts = setOf(
        "securetoken.googleapis.com",
        "identitytoolkit.googleapis.com",
        "www.googleapis.com",
        "firebaseappcheck.googleapis.com",
        "firebaseinstallations.googleapis.com",
    )

    fun install(context: Context) {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.UPSIDE_DOWN_CAKE) return
        // Made before the change, so it keeps the handler Android comes with.
        val before = URL("https://chapter.invalid/")
        try {
            URL.setURLStreamHandlerFactory { protocol ->
                if (protocol == "https") Handler(context, before) else null
            }
        } catch (_: Error) {
            // Something else set one first: connect as before.
        }
    }

    @RequiresApi(Build.VERSION_CODES.UPSIDE_DOWN_CAKE)
    private class Handler(private val context: Context, private val before: URL) :
        URLStreamHandler() {
        private val engine by lazy {
            runCatching { HttpEngine.Builder(context).setEnableQuic(false).build() }.getOrNull()
        }

        override fun getDefaultPort() = 443

        override fun openConnection(url: URL): URLConnection {
            val quick = if (url.host in hosts) engine?.openConnection(url) else null
            return if (quick is HttpURLConnection) Connection(quick) else plain(url).openConnection()
        }

        override fun openConnection(url: URL, proxy: Proxy): URLConnection =
            plain(url).openConnection(proxy)

        private fun plain(url: URL) = URL(before, url.toExternalForm())
    }

    /** [to], except that a header without a value is left out, as Android's own does. */
    private class Connection(private val to: HttpURLConnection) : HttpURLConnection(to.url) {
        override fun setRequestProperty(key: String, value: String?) {
            if (value != null) to.setRequestProperty(key, value)
        }
        override fun addRequestProperty(key: String, value: String?) {
            if (value != null) to.addRequestProperty(key, value)
        }
        override fun getRequestProperty(key: String?): String? = to.getRequestProperty(key)
        override fun getRequestProperties(): Map<String, List<String>> = to.requestProperties

        override fun connect() = to.connect()
        override fun disconnect() = to.disconnect()
        override fun usingProxy() = to.usingProxy()
        override fun getURL(): URL = to.url

        override fun getInputStream(): InputStream = to.inputStream
        override fun getErrorStream(): InputStream? = to.errorStream
        override fun getOutputStream(): OutputStream = to.outputStream
        override fun getResponseCode() = to.responseCode
        override fun getResponseMessage(): String? = to.responseMessage
        override fun getHeaderField(name: String?): String? = to.getHeaderField(name)
        override fun getHeaderField(n: Int): String? = to.getHeaderField(n)
        override fun getHeaderFieldKey(n: Int): String? = to.getHeaderFieldKey(n)
        override fun getHeaderFields(): Map<String?, List<String>> = to.headerFields

        override fun setRequestMethod(method: String) { to.requestMethod = method }
        override fun getRequestMethod(): String = to.requestMethod
        override fun setDoInput(value: Boolean) { to.doInput = value }
        override fun getDoInput() = to.doInput
        override fun setDoOutput(value: Boolean) { to.doOutput = value }
        override fun getDoOutput() = to.doOutput
        override fun setUseCaches(value: Boolean) { to.useCaches = value }
        override fun getUseCaches() = to.useCaches
        override fun setConnectTimeout(ms: Int) { to.connectTimeout = ms }
        override fun getConnectTimeout() = to.connectTimeout
        override fun setReadTimeout(ms: Int) { to.readTimeout = ms }
        override fun getReadTimeout() = to.readTimeout
        override fun setInstanceFollowRedirects(value: Boolean) { to.instanceFollowRedirects = value }
        override fun getInstanceFollowRedirects() = to.instanceFollowRedirects
        override fun setFixedLengthStreamingMode(length: Int) = to.setFixedLengthStreamingMode(length)
        override fun setFixedLengthStreamingMode(length: Long) = to.setFixedLengthStreamingMode(length)
        override fun setChunkedStreamingMode(length: Int) = to.setChunkedStreamingMode(length)
    }
}
