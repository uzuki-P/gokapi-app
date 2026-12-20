package com.uzukip.gokapi.desktop

import com.uzukip.gokapi.data.server.RelayRoute
import com.uzukip.gokapi.data.server.ServerCredentials
import com.uzukip.gokapi.desktop.data.CredentialStore
import com.uzukip.gokapi.desktop.data.PlainCipher
import com.uzukip.gokapi.desktop.data.SettingsStore
import com.uzukip.gokapi.desktop.data.ThemeMode
import com.uzukip.gokapi.desktop.platform.AppDirs
import com.uzukip.gokapi.desktop.ui.existingCopy
import com.uzukip.gokapi.desktop.ui.safeFilename
import com.uzukip.gokapi.desktop.ui.uniqueTarget
import java.io.File
import java.nio.file.Files
import java.nio.file.attribute.PosixFilePermission
import kotlinx.coroutines.runBlocking
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Test

class DesktopStorageTest {
    private val root = Files.createTempDirectory("gokapi-desktop-test").toFile().apply { deleteOnExit() }

    @Test
    fun flutterSettingsAndCredentialsYieldToLaterKotlinSaves() = runBlocking {
        val settings = SettingsStore(File(root, "settings.properties"))
        settings.update { it.copy(closeToTray = false) }
        val json = File(root, "settings.json")
        json.writeText("""{"themeMode":"dark","notifyMode":"off","uploadDownloads":3,"autoCopyLink":true}""")
        File(root, "settings.properties").setLastModified(1000)
        val migrated = SettingsStore(File(root, "settings.properties"))
        assertEquals(ThemeMode.DARK, migrated.settings.value.themeMode)
        assertEquals(3, migrated.settings.value.uploadDownloads)
        assertFalse(migrated.settings.value.closeToTray)
        assertEquals(true, migrated.settings.value.autoCopyLink)
        json.setLastModified(2000)
        migrated.update { it.copy(uploadDownloads = 5) }
        assertEquals(5, SettingsStore(File(root, "settings.properties")).settings.value.uploadDownloads)

        val store = CredentialStore(File(root, "credentials.properties"), PlainCipher)
        File(root, "credentials.json").apply {
            writeText("""{"serverUrl":"https://example.org","apiKey":"old","relay":{"url":"https://relay.example.org","id":"a","secret":"b"}}""")
            setLastModified(1000)
        }
        assertEquals("b", store.load().relay?.secret)
        store.save(ServerCredentials("https://example.org", "new"))
        assertEquals("new", store.load().apiKey)
    }

    @Test
    fun truncatedFlutterCredentialsDoNotBlockSetupOrExistingPairing() = runBlocking {
        val properties = File(root, "credentials.properties")
        val store = CredentialStore(properties, PlainCipher)
        File(root, "credentials.json").writeText("{")
        assertEquals("", store.load().apiKey)
        store.save(ServerCredentials("https://example.org", "saved"))
        properties.setLastModified(1000)
        assertEquals("saved", store.load().apiKey)
    }

    @Test
    fun settingsSurviveRestart() = runBlocking {
        val file = File(root, "settings.properties")
        SettingsStore(file).update { it.copy(themeMode = ThemeMode.DARK, userSeed = "#123ABC", uploadDownloads = 4, autoCopyLink = true) }
        val reloaded = SettingsStore(file).settings.value
        assertEquals(ThemeMode.DARK, reloaded.themeMode)
        assertEquals("#123ABC", reloaded.userSeed)
        assertEquals(4, reloaded.uploadDownloads)
        assertEquals(true, reloaded.autoCopyLink)
        assertEquals("closing to the tray is on by default", true, reloaded.closeToTray)
    }

    @Test
    fun credentialsRoundTripInAnOwnerOnlyFile() = runBlocking {
        val file = File(root, "config/credentials.properties")
        CredentialStore(file, PlainCipher).save(ServerCredentials("https://files.example.com", "secret-key"))
        val loaded = CredentialStore(file, PlainCipher).load()
        assertEquals("https://files.example.com", loaded.serverUrl)
        assertEquals("secret-key", loaded.apiKey)
        if (!AppDirs.isWindows) {
            assertEquals(setOf(PosixFilePermission.OWNER_READ, PosixFilePermission.OWNER_WRITE), Files.getPosixFilePermissions(file.toPath()))
        }
    }

    @Test
    fun relayRouteRoundTripsAndClears() = runBlocking {
        val file = File(root, "config/credentials.properties")
        val store = CredentialStore(file, PlainCipher)
        store.save(ServerCredentials("https://files.example.com", "key", RelayRoute("https://files-api.example.org", "pixel-1a2b3c4d", "secret")))
        val relay = store.load().relay!!
        assertEquals("https://files-api.example.org", relay.url)
        assertEquals("pixel-1a2b3c4d", relay.id)
        assertEquals("secret", relay.secret)
        store.save(ServerCredentials("https://files.example.com", "key"))
        assertEquals(null, store.load().relay)
    }

    @Test
    fun missingCredentialsAreBlank() = runBlocking {
        val loaded = CredentialStore(File(root, "none.properties"), PlainCipher).load()
        assertEquals("", loaded.serverUrl)
        assertEquals("", loaded.apiKey)
    }

    @Test
    fun appDirsFollowXdgAndWindowsConventions() {
        val home = File("/home/me")
        val linux = AppDirs(env = { if (it == "XDG_CONFIG_HOME") "/tmp/cfg" else null }, home = home, windows = false)
        assertEquals(File("/tmp/cfg/gokapi-desktop"), linux.configDir)
        assertEquals(File("/home/me/.cache/gokapi-desktop"), linux.cacheDir)
        val windows = AppDirs(env = { if (it == "LOCALAPPDATA") "/c/Local" else null }, home = home, windows = true)
        assertEquals(File("/c/Local/GokapiDesktop/config"), windows.configDir)
        assertEquals(File("/home/me/Downloads/Gokapi"), windows.downloadsDir)
    }

    @Test
    fun downloadsUseSafeUniqueNames() {
        assertEquals("a_b_c.txt", safeFilename("a/b:c.txt"))
        assertEquals("file", safeFilename(" . "))
        val dir = File(root, "downloads").apply { mkdirs() }
        File(dir, "report.pdf").writeText("x")
        File(dir, "report (2).pdf").writeText("x")
        assertEquals("report (3).pdf", uniqueTarget(dir, "report.pdf").name)
        assertEquals("notes", uniqueTarget(dir, "notes").name)
        assertFalse(File(dir, "notes").exists())
    }

    @Test
    fun existingCopyMatchesNameAndSize() {
        val dir = File(root, "saved").apply { mkdirs() }
        File(dir, "report.pdf").writeText("edited")
        File(dir, "report (2).pdf").writeText("abc")
        assertEquals("report (2).pdf", existingCopy(dir, "report.pdf", 3)?.name)
        assertEquals(null, existingCopy(dir, "report.pdf", 4))
        assertEquals(null, existingCopy(dir, "other.pdf", 3))
    }
}
