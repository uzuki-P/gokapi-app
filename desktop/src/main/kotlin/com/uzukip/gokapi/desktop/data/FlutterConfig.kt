package com.uzukip.gokapi.desktop.data

import com.sun.jna.platform.win32.Crypt32Util
import com.uzukip.gokapi.data.server.RelayRoute
import com.uzukip.gokapi.data.server.ServerCredentials
import com.uzukip.gokapi.desktop.platform.AppDirs
import java.io.File
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.contentOrNull
import kotlinx.serialization.json.jsonObject

/** Read the most recent client's data in place. A subsequent Kotlin save takes precedence. */
internal object FlutterConfig {
    private fun JsonObject.value(key: String) = (get(key) as? JsonPrimitive)?.contentOrNull.orEmpty()

    private fun File.newerThan(properties: File) = isFile && lastModified() > properties.lastModified()

    private fun settingsJson(file: File): JsonObject? {
        val json = file.resolveSibling("settings.json")
        if (!json.newerThan(file)) return null
        return runCatching { Json.parseToJsonElement(json.readText()).jsonObject }.getOrNull()
    }

    fun settings(file: File, previous: Settings): Settings {
        val data = settingsJson(file) ?: return previous
        return previous.copy(
            themeMode = ThemeMode.entries.find { it.name.equals(data.value("themeMode"), true) } ?: previous.themeMode,
            colorSource = when (data.value("colorSource")) {
                "custom" -> ColorSource.USER
                "defaultSeed" -> ColorSource.DEFAULT
                else -> previous.colorSource
            },
            userSeed = data.value("userSeedHex").takeIf { it.matches(Regex("#[0-9A-Fa-f]{6}")) } ?: previous.userSeed,
            uploadExpiryDays = data.value("uploadExpiryDays").toIntOrNull()?.coerceAtLeast(0) ?: previous.uploadExpiryDays,
            uploadDownloads = data.value("uploadDownloads").toIntOrNull()?.coerceAtLeast(0) ?: previous.uploadDownloads,
            autoCopyLink = data.value("autoCopyLink").toBooleanStrictOrNull() ?: previous.autoCopyLink,
            notificationMode = when (data.value("notifyMode")) {
                "off" -> NotificationMode.OFF
                "instantNtfy" -> NotificationMode.INSTANT
                "poll5Min" -> NotificationMode.POLL
                else -> previous.notificationMode
            },
        )
    }

    fun seenIds(file: File): Set<String> {
        val json = file.resolveSibling("seen_files.json")
        if (!json.newerThan(file)) return emptySet()
        return runCatching { Json.decodeFromString<Set<String>>(json.readText()) }.getOrDefault(emptySet())
    }

    fun credentials(file: File): ServerCredentials? {
        if (file.name == "ntfy.properties") {
            val topic = settingsJson(file)?.value("ntfyUrl")?.takeIf { it.isNotBlank() } ?: return null
            return ServerCredentials(topic.trim().trimEnd('/'), "")
        }
        if (file.name != "credentials.properties") return null
        val encrypted = file.resolveSibling("credentials.dpapi")
        val plain = file.resolveSibling("credentials.json")
        if (AppDirs.isWindows && encrypted.newerThan(file)) {
            readCredentials { Crypt32Util.cryptUnprotectData(encrypted.readBytes()).decodeToString() }
                ?.let { return it }
        }
        return if (plain.newerThan(file)) readCredentials { plain.readText() } else null
    }

    // Incomplete writes and DPAPI blobs from another account must not block pairing.
    private fun readCredentials(read: () -> String): ServerCredentials? = try {
        val data = Json.parseToJsonElement(read()).jsonObject
        val relay = (data["relay"] as? JsonObject)?.let {
            RelayRoute(it.value("url"), it.value("id"), it.value("secret"))
                .takeIf { route -> route.url.isNotBlank() && route.id.isNotBlank() && route.secret.isNotBlank() }
        }
        ServerCredentials(data.value("serverUrl"), data.value("apiKey"), relay)
            .takeIf { it.serverUrl.isNotBlank() && it.apiKey.isNotBlank() }
    } catch (_: Exception) {
        null
    }
}
