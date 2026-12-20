package com.uzukip.gokapi.desktop

import com.uzukip.gokapi.data.server.ServerCredentials
import com.uzukip.gokapi.desktop.data.ColorSource
import com.uzukip.gokapi.desktop.data.CredentialStore
import com.uzukip.gokapi.desktop.data.PlainCipher
import com.uzukip.gokapi.desktop.data.SeenFiles
import com.uzukip.gokapi.desktop.data.SettingsStore
import com.uzukip.gokapi.desktop.notify.NtfySubscriber
import java.io.File
import kotlinx.coroutines.runBlocking
import okhttp3.mockwebserver.MockResponse
import okhttp3.mockwebserver.MockWebServer
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Rule
import org.junit.Test
import org.junit.rules.TemporaryFolder

class FlutterMigrationTest {
    @get:Rule val dir = TemporaryFolder()
    private fun file(name: String) = File(dir.root, name)

    @Test
    fun ntfySecretOnlyFollowsTheSameTopic() = runBlocking {
        val store = CredentialStore(file("ntfy.properties"), PlainCipher)
        store.save(ServerCredentials("https://example.org/topic", "test-secret"))
        file("ntfy.properties").setLastModified(1000)
        file("settings.json").writeText("""{"ntfyUrl":"https://example.org/topic/"}""")
        assertEquals("test-secret", store.load().apiKey)
        file("settings.json").writeText("""{"ntfyUrl":"https://other.example.org/topic"}""")
        assertEquals("", store.load().apiKey)
    }

    @Test
    fun publicTopicOmitsAuthorization() = runBlocking {
        MockWebServer().use { server ->
            server.enqueue(MockResponse().setBody(""))
            NtfySubscriber().stream(server.url("/topic").toString(), "", {}, {})
            assertNull(server.takeRequest().getHeader("Authorization"))
        }
    }

    @Test
    fun missingThemeFieldsKeepCustomColor() = runBlocking {
        val path = file("settings.properties")
        SettingsStore(path).update { it.copy(colorSource = ColorSource.USER, userSeed = "#123ABC") }
        path.setLastModified(1000)
        file("settings.json").writeText("""{"themeMode":"dark"}""")
        val settings = SettingsStore(path).settings.value
        assertEquals(ColorSource.USER, settings.colorSource)
        assertEquals("#123ABC", settings.userSeed)
    }

    @Test
    fun incompleteRelayIsIgnored() = runBlocking {
        file("credentials.json").writeText("""{"serverUrl":"https://example.org","apiKey":"key","relay":{"url":"","id":"","secret":""}}""")
        assertNull(CredentialStore(file("credentials.properties"), PlainCipher).load().relay)
    }

    @Test
    fun flutterSeenFilesPreventDuplicateAlerts() = runBlocking {
        val path = file("seen-files.properties")
        val seen = SeenFiles(path)
        seen.update("https://example.org", setOf("old"))
        path.setLastModified(1000)
        file("seen_files.json").writeText("""["old","seen"]""")
        assertEquals(setOf("new"), seen.update("https://example.org", setOf("old", "seen", "new")))
    }
}
