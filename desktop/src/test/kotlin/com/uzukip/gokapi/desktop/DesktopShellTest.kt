package com.uzukip.gokapi.desktop

import com.uzukip.gokapi.desktop.platform.AppDirs
import com.uzukip.gokapi.desktop.platform.DesktopShell
import java.io.File
import kotlinx.coroutines.runBlocking
import org.junit.Assume.assumeTrue
import org.junit.Test

class DesktopShellTest {
    @Test
    fun windowsAcceptsExecutableOpen() {
        assumeTrue(AppDirs.isWindows)
        // Use a harmless inbox executable. AWT rejects even this path as unsupported URI content.
        val executable = File(System.getenv("SystemRoot"), "System32/whoami.exe")
        runBlocking { DesktopShell.open(executable) }
    }
}
