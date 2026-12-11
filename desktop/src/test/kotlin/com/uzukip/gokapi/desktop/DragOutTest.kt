package com.uzukip.gokapi.desktop

import com.uzukip.gokapi.data.server.GokapiClient
import com.uzukip.gokapi.data.server.GokapiFile
import com.uzukip.gokapi.data.server.ServerCredentials
import com.uzukip.gokapi.desktop.platform.AppDirs
import com.uzukip.gokapi.desktop.ui.FilesModel
import java.awt.datatransfer.DataFlavor
import java.io.File
import java.io.IOException
import java.nio.file.Files
import java.util.concurrent.TimeUnit
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.cancel
import kotlinx.coroutines.runBlocking
import okhttp3.mockwebserver.MockResponse
import okhttp3.mockwebserver.MockWebServer
import okio.Buffer
import org.junit.After
import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Test

class DragOutTest {
    private val root = Files.createTempDirectory("gokapi-drag-test").toFile().apply { deleteOnExit() }
    private val server = MockWebServer()
    private val scope = CoroutineScope(SupervisorJob())
    private lateinit var model: FilesModel
    private val body = ByteArray(200_000) { (it % 251).toByte() }

    @Before
    fun setUp() {
        server.start()
        val dirs = AppDirs(env = { name -> mapOf("XDG_CONFIG_HOME" to "$root/config", "XDG_CACHE_HOME" to "$root/cache")[name] }, home = File(root, "home"))
        val container = DesktopContainer(dirs, GokapiClient())
        runBlocking { container.credentials.save(ServerCredentials(server.url("/").toString().trimEnd('/'), "key")) }
        model = FilesModel(container, scope)
    }

    @After
    fun tearDown() { scope.cancel(); server.shutdown() }

    private fun file(id: String, size: Long, encrypted: Boolean = false) =
        GokapiFile(id, "photo-$id.png", size, "", "image/png", 0, 0, true, 0, true, "", encrypted)

    @Test
    fun smallFileDownloadsForTheDrop() {
        server.enqueue(MockResponse().setBody(Buffer().write(body)).throttleBody(50_000, 100, TimeUnit.MILLISECONDS))
        val transferable = model.dragTransferable(listOf(file("s1", body.size.toLong())))
        assertTrue(transferable.isDataFlavorSupported(DataFlavor.javaFileListFlavor))
        assertFalse("a file drag carries no text for browsers to prefer", transferable.isDataFlavorSupported(DataFlavor.stringFlavor))
        // The drop waits for the download the drag started.
        val dropped = (transferable.getTransferData(DataFlavor.javaFileListFlavor) as List<*>).single() as File
        assertEquals("photo-s1.png", dropped.name)
        assertArrayEquals(body, dropped.readBytes())
        model.dragEnded(dropped = true)

        // A second drag reuses the cached copy without asking the server again.
        val again = model.dragTransferable(listOf(file("s1", body.size.toLong())))
        assertEquals(dropped, (again.getTransferData(DataFlavor.javaFileListFlavor) as List<*>).single())
        assertEquals(1, server.requestCount)
    }

    @Test
    fun largeOrEncryptedFilesDragTheirLinks() {
        listOf(file("big", 40L * 1024 * 1024), file("enc", 10, encrypted = true)).forEach { f ->
            val transferable = model.dragTransferable(listOf(f))
            assertFalse(transferable.isDataFlavorSupported(DataFlavor.javaFileListFlavor))
            assertTrue((transferable.getTransferData(DataFlavor.stringFlavor) as String).endsWith("/d?id=${f.id}"))
        }
        assertEquals("nothing downloads for a link drag", 0, server.requestCount)
    }

    @Test
    fun cancelledDragStopsItsDownload() {
        server.enqueue(MockResponse().setBody(Buffer().write(body)).throttleBody(10_000, 1, TimeUnit.SECONDS))
        val transferable = model.dragTransferable(listOf(file("c1", body.size.toLong())))
        model.dragEnded(dropped = false)
        try {
            transferable.getTransferData(DataFlavor.javaFileListFlavor)
            throw AssertionError("a cancelled drag should not deliver files")
        } catch (e: IOException) { /* expected */ }
    }
}
