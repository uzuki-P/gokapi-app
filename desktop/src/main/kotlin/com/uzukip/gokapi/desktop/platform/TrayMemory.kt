package com.uzukip.gokapi.desktop.platform

import com.sun.jna.NativeLibrary
import com.uzukip.gokapi.ui.components.PreviewSource
import com.sun.jna.platform.win32.Kernel32
import kotlinx.coroutines.flow.StateFlow

/** One idle collection per hide. Native trimming is optional on unsupported runtimes. */
internal fun trimTrayMemory(visible: StateFlow<Boolean>, previews: PreviewSource?) {
    if (visible.value) return
    previews?.clearMemory()
    System.gc()
    if (visible.value) return
    runCatching {
        if (AppDirs.isWindows) {
            NativeLibrary.getInstance("psapi").getFunction("EmptyWorkingSet")
                .invokeInt(arrayOf(Kernel32.INSTANCE.GetCurrentProcess()))
        } else {
            NativeLibrary.getInstance("c").getFunction("malloc_trim").invokeInt(arrayOf(0L))
        }
    }
}
