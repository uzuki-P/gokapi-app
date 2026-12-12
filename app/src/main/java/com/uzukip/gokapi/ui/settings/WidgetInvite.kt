package com.uzukip.gokapi.ui.settings

import com.uzukip.gokapi.BuildConfig
import com.uzukip.gokapi.data.server.PairingLink
import com.uzukip.gokapi.data.server.parsePairingLink
import java.util.concurrent.TimeUnit
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import okhttp3.OkHttpClient
import okhttp3.Request
import okhttp3.RequestBody.Companion.toRequestBody

// The scanner never chooses a network destination. Use the app's configured files host.
internal class WidgetInvite private constructor(val name: String, private val ticket: String) {
    companion object {
        private val format = Regex("gokapi-pair:v2:([a-z0-9][a-z0-9-]{0,31}):([A-Za-z0-9_-]{43})")

        fun parse(text: String): WidgetInvite? = format.matchEntire(text)?.let {
            WidgetInvite(it.groupValues[1], it.groupValues[2])
        }

        private val http by lazy {
            OkHttpClient.Builder().followRedirects(false).retryOnConnectionFailure(false)
                .callTimeout(90, TimeUnit.SECONDS).build()
        }
    }

    suspend fun redeem(): PairingLink = withContext(Dispatchers.IO) {
        val host = BuildConfig.FILES_HOST
        check(host.startsWith("files."))
        val request = Request.Builder()
            .url("https://files-pair." + host.removePrefix("files.") + "/redeem")
            .post("$name:$ticket".toRequestBody())
            .build()
        http.newCall(request).execute().use { response ->
            check(response.isSuccessful)
            val pair = parsePairingLink(checkNotNull(response.body).string())
            check(pair.device == name && pair.credentials.serverUrl.trimEnd('/') == "https://$host")
            pair
        }
    }
}
