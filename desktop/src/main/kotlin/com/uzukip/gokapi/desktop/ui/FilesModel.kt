package com.uzukip.gokapi.desktop.ui

import com.uzukip.gokapi.data.server.GokapiFile
import com.uzukip.gokapi.data.server.ServerCredentials
import com.uzukip.gokapi.data.server.UploadOptions
import com.uzukip.gokapi.desktop.DesktopContainer
import com.uzukip.gokapi.desktop.platform.DesktopShell
import java.awt.datatransfer.DataFlavor
import java.awt.datatransfer.StringSelection
import java.awt.datatransfer.Transferable
import java.awt.datatransfer.UnsupportedFlavorException
import java.io.File
import java.io.IOException
import java.nio.file.Files
import java.util.UUID
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Deferred
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.awaitAll
import kotlinx.coroutines.channels.Channel
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.flow.receiveAsFlow
import kotlinx.coroutines.flow.update
import kotlinx.coroutines.launch
import kotlinx.coroutines.runBlocking
import kotlinx.coroutines.withTimeoutOrNull

internal data class FilesState(
    val files: List<GokapiFile> = emptyList(), val loading: Boolean = false, val needsSetup: Boolean = false,
    val server: String = "", val error: String? = null, val transferring: String? = null,
    val bytes: Long = 0, val total: Long = 0,
    /** IDs ticked in selection mode; selection mode is on while this is non-empty. */
    val checked: Set<String> = emptySet(),
    /** Position in a multi-file download, 1-based, and its size; 0 when idle. */
    val batchIndex: Int = 0, val batchSize: Int = 0,
    val uploads: List<UploadJob> = emptyList(),
    /** A file the default click just downloaded, waiting for Open, Show in folder, or Close. */
    val openPrompt: SavedFile? = null,
) {
    val selecting get() = checked.isNotEmpty()
    val checkedFiles get() = files.filter { it.id in checked }
}

internal class SavedFile(val metadata: GokapiFile, val location: File)

internal data class UploadJob(val id: String, val name: String, val size: Long, val sent: Long = 0)

/** A snackbar message, with an optional folder the snackbar can open. */
internal class Notice(val text: String, val folder: File? = null)

/**
 * The files screen's state and actions: the Android app's FilesViewModel, with uploads run
 * in-process instead of WorkManager, and Open and Save going to the desktop's apps and folders.
 */
internal class FilesModel(private val container: DesktopContainer, private val scope: CoroutineScope) {
    private val mutableState = MutableStateFlow(FilesState())
    val state = mutableState.asStateFlow()
    private val noticeChannel = Channel<Notice>(Channel.BUFFERED)
    val notices = noticeChannel.receiveAsFlow()
    private var transfer: Job? = null
    private var refreshJob: Job? = null
    private val uploadJobs = mutableMapOf<String, Job>()
    private var uploadQueue: Job? = null
    private val dragFetches = mutableMapOf<String, Deferred<File>>()

    /** True while files are dragged out of the window, so its own drop target ignores them. */
    var draggingOut = false

    val settings get() = container.settings.settings

    fun report(text: String, folder: File? = null) { noticeChannel.trySend(Notice(text, folder)) }
    fun toggle(file: GokapiFile) = mutableState.update { it.copy(checked = if (file.id in it.checked) it.checked - file.id else it.checked + file.id) }
    fun checkAll(files: List<GokapiFile>) = mutableState.update { it.copy(checked = it.checked + files.map(GokapiFile::id)) }
    fun clearChecked() = mutableState.update { it.copy(checked = emptySet()) }
    /** Drops ticks on files that left the list or the current search, so bulk actions only touch visible files. */
    fun retainChecked(ids: Set<String>) = mutableState.update { if (it.checked.all(ids::contains)) it else it.copy(checked = it.checked intersect ids) }

    private suspend fun credentials(): ServerCredentials {
        val saved = container.credentials.load()
        if (saved.apiKey.isBlank() || saved.serverUrl.isBlank()) throw IllegalArgumentException("Connect your server in Settings first.")
        return saved
    }

    fun refresh() {
        if (refreshJob?.isActive == true) return
        refreshJob = scope.launch {
            mutableState.update { it.copy(loading = true, error = null) }
            try {
                val c = credentials()
                if (state.value.server.isNotBlank() && state.value.server != c.serverUrl) mutableState.update { it.copy(files = emptyList(), server = c.serverUrl) }
                container.usePreviews(c)
                val files = container.client.list(c)
                val ids = files.mapTo(HashSet(), GokapiFile::id)
                container.previews.retain(ids)
                mutableState.update { it.copy(files = files, server = c.serverUrl, needsSetup = false, loading = false, checked = it.checked intersect ids) }
            } catch (e: CancellationException) { throw e }
            catch (e: Exception) {
                mutableState.update {
                    it.copy(loading = false, needsSetup = e is IllegalArgumentException,
                        error = e.message ?: "Couldn't load files. Check Tailscale and try again.")
                }
            }
        }
    }

    /** Downloads [file] to the cache, or reuses the cached copy, and opens it in its default app. */
    fun open(file: GokapiFile) = single(file) { c ->
        val cached = cachedFile(file)
        DesktopShell.open(cached.takeIf { it.isFile && it.length() == file.sizeBytes } ?: fetch(c, file, cached))
    }

    private fun cachedFile(file: GokapiFile) = File(container.dirs.cacheDir, "files/${file.id}/${safeFilename(file.name)}")

    /** A complete copy of [file] on this computer: in Downloads/Gokapi, or in the cache Open uses. */
    private fun localCopy(file: GokapiFile): File? =
        savedCopy(file) ?: cachedFile(file).takeIf { it.isFile && it.length() == file.sizeBytes }

    /**
     * What dragging [files] out of the window carries. Files on this computer go as files. The
     * rest download into the cache as the drag starts, and a drop waits for them, unless they
     * are encrypted or larger than [DragDownloadLimit] together: then the drag carries the links.
     */
    fun dragTransferable(files: List<GokapiFile>): Transferable {
        val local = files.associateWith(::localCopy)
        val missing = files.filter { local[it] == null }
        if (missing.any(GokapiFile::encrypted) || missing.sumOf(GokapiFile::sizeBytes) > DragDownloadLimit) {
            report(if (files.size == 1) "Dragging the link. Save the file first to drag the file itself." else "Dragging the links. Save the files first to drag the files themselves.")
            return StringSelection(files.joinToString("\n") { it.link(state.value.server) })
        }
        return FileListTransferable(files.map { file -> local[file]?.let { CompletableDeferred(it) } ?: dragFetch(file) })
    }

    /** Ends a drag out of the window; a cancelled drag stops the downloads it started. */
    fun dragEnded(dropped: Boolean) {
        draggingOut = false
        if (!dropped) dragFetches.values.forEach { it.cancel() }
        dragFetches.clear()
    }

    /**
     * Downloads [file] into the cache for a drag. It runs off the UI thread, because a drop waits
     * for it there. The row shows its progress unless another download is running.
     */
    private fun dragFetch(file: GokapiFile): Deferred<File> {
        dragFetches[file.id]?.takeIf { it.isActive }?.let { return it }
        val result = CompletableDeferred<File>()
        val tracked = transfer?.isActive != true
        if (tracked) mutableState.update { it.copy(transferring = file.id, bytes = 0, total = file.sizeBytes) }
        val job = scope.launch(Dispatchers.IO) {
            try { result.complete(fetch(credentials(), file, cachedFile(file), tracked)) }
            catch (e: CancellationException) { result.cancel(e); throw e }
            catch (e: Exception) { result.completeExceptionally(e); report(e.message ?: "Couldn't download ${file.name}.") }
            finally { if (tracked) mutableState.update { if (it.transferring == file.id) it.copy(transferring = null) else it } }
        }
        result.invokeOnCompletion { if (it != null) job.cancel() }
        if (tracked) transfer = job
        dragFetches[file.id] = result
        return result
    }

    /** Downloads [file] into Downloads/Gokapi, unless a copy is already there. */
    fun save(file: GokapiFile) {
        val existing = savedCopy(file)
        if (existing != null) { report("${existing.name} is already in Downloads/Gokapi", existing.parentFile); return }
        single(file) { c ->
            val target = fetch(c, file, uniqueTarget(container.dirs.downloadsDir, file.name))
            report("Saved ${target.name} to Downloads/Gokapi", target.parentFile)
        }
    }

    /** Shows [file] in its folder, saving it to Downloads/Gokapi first when no copy is there yet. */
    fun showInFolder(file: GokapiFile) {
        val existing = savedCopy(file)
        if (existing != null) { reveal(existing); return }
        single(file) { c -> DesktopShell.reveal(fetch(c, file, uniqueTarget(container.dirs.downloadsDir, file.name))) }
    }

    /** Shows [location] selected in the file manager. */
    fun reveal(location: File) {
        scope.launch {
            try { DesktopShell.reveal(location) }
            catch (e: CancellationException) { throw e }
            catch (e: Exception) { report(e.message ?: "Couldn't open the folder.") }
        }
    }

    /** The default click: saves [file] to Downloads/Gokapi, or reuses a copy already there, then asks to open it. */
    fun download(file: GokapiFile) {
        val existing = savedCopy(file)
        if (existing != null) {
            mutableState.update { it.copy(openPrompt = SavedFile(file, existing)) }
            return
        }
        single(file) { c ->
            val target = fetch(c, file, uniqueTarget(container.dirs.downloadsDir, file.name))
            mutableState.update { it.copy(openPrompt = SavedFile(file, target)) }
        }
    }

    private fun savedCopy(file: GokapiFile) = existingCopy(container.dirs.downloadsDir, file.name, file.sizeBytes)

    fun dismissPrompt() = mutableState.update { it.copy(openPrompt = null) }

    private fun single(file: GokapiFile, action: suspend (ServerCredentials) -> Unit) {
        if (transfer?.isActive == true) return
        mutableState.update { it.copy(transferring = file.id, bytes = 0, total = file.sizeBytes) }
        transfer = scope.launch {
            try { action(credentials()) }
            catch (e: CancellationException) { throw e }
            catch (e: Exception) { report(e.message ?: "Couldn't download this file.") }
            finally { mutableState.update { it.copy(transferring = null) } }
        }
    }

    /** Saves the ticked files one at a time into Downloads/Gokapi. */
    fun saveChecked() {
        val files = state.value.checkedFiles
        if (transfer?.isActive == true || files.isEmpty()) return
        transfer = scope.launch {
            try {
                val c = credentials()
                files.forEachIndexed { index, file ->
                    if (savedCopy(file) != null) return@forEachIndexed
                    mutableState.update { it.copy(transferring = file.id, bytes = 0, total = file.sizeBytes, batchIndex = index + 1, batchSize = files.size) }
                    fetch(c, file, uniqueTarget(container.dirs.downloadsDir, file.name))
                }
                mutableState.update { it.copy(checked = emptySet()) }
                report(if (files.size == 1) "Saved to Downloads/Gokapi" else "Saved ${files.size} files to Downloads/Gokapi", container.dirs.downloadsDir)
            } catch (e: CancellationException) { throw e }
            catch (e: Exception) { report(e.message ?: "Couldn't download these files.") }
            finally { mutableState.update { it.copy(transferring = null, batchIndex = 0, batchSize = 0) } }
        }
    }

    private suspend fun fetch(c: ServerCredentials, file: GokapiFile, target: File, showProgress: Boolean = true): File {
        require(state.value.server.isBlank() || c.serverUrl == state.value.server) { "The server changed. Refresh the files before downloading." }
        var lastUpdate = 0L
        container.client.download(c, file, target) { bytes, total ->
            val now = System.currentTimeMillis()
            if (showProgress && (now - lastUpdate >= 100 || bytes == total)) {
                lastUpdate = now
                mutableState.update { it.copy(bytes = bytes, total = total) }
            }
        }
        return target
    }

    fun cancelDownload() { transfer?.cancel(); mutableState.update { it.copy(transferring = null, batchIndex = 0, batchSize = 0) } }

    fun copyLinks(files: List<GokapiFile>) {
        DesktopShell.copy(files.joinToString("\n") { it.link(state.value.server) })
        report(if (files.size == 1) "Link copied" else "Copied ${files.size} links")
    }

    fun delete(file: GokapiFile) {
        scope.launch {
            try { container.client.delete(credentials(), file.id); refresh(); report("Deleted ${file.name}") }
            catch (e: CancellationException) { throw e }
            catch (e: Exception) { report(e.message ?: "Couldn't delete this file.") }
        }
    }

    /** Deletes every ticked file, carrying on past failures, and reports how many were deleted. */
    fun deleteChecked() {
        val files = state.value.checkedFiles
        if (files.isEmpty()) return
        scope.launch {
            try {
                val c = credentials()
                var failure: String? = null
                val failed = files.filterNot { file ->
                    try { container.client.delete(c, file.id); true }
                    catch (e: CancellationException) { throw e }
                    catch (e: Exception) { failure = e.message; false }
                }
                val deleted = files.size - failed.size
                // Files that failed stay ticked so the user can retry them
                mutableState.update { it.copy(checked = failed.mapTo(HashSet(), GokapiFile::id)) }
                refresh()
                report(when {
                    deleted == files.size -> "Deleted ${files.size} ${if (files.size == 1) "file" else "files"}"
                    deleted == 0 -> failure ?: "Couldn't delete these files."
                    else -> "Deleted $deleted of ${files.size} files. ${failure ?: ""}".trim()
                })
            } catch (e: CancellationException) { throw e }
            catch (e: Exception) { report(e.message ?: "Couldn't delete these files.") }
        }
    }

    /** Queues [files] for upload; they upload one at a time, in order, after any earlier queue. */
    fun upload(files: List<File>, options: UploadOptions) {
        val jobs = files.map { UploadJob(UUID.randomUUID().toString(), it.name, it.length()) }
        mutableState.update { it.copy(uploads = it.uploads + jobs) }
        val previous = uploadQueue
        uploadQueue = scope.launch {
            previous?.join()
            files.zip(jobs).forEach { (file, job) ->
                if (state.value.uploads.none { it.id == job.id }) return@forEach
                val work = launch { uploadOne(file, job, options) }
                uploadJobs[job.id] = work
                work.join()
                uploadJobs.remove(job.id)
                mutableState.update { s -> s.copy(uploads = s.uploads.filterNot { it.id == job.id }) }
            }
        }
    }

    private suspend fun uploadOne(file: File, job: UploadJob, options: UploadOptions) {
        try {
            val c = credentials()
            val limits = container.client.uploadLimits(c)
            val type = runCatching { Files.probeContentType(file.toPath()) }.getOrNull() ?: "application/octet-stream"
            var lastUpdate = 0L
            val uploaded = file.inputStream().buffered().use { input ->
                container.client.upload(c, file.name, type, job.size, input, options, limits) { sent, _ ->
                    val now = System.currentTimeMillis()
                    if (now - lastUpdate >= 100 || sent == job.size) {
                        lastUpdate = now
                        mutableState.update { s -> s.copy(uploads = s.uploads.map { if (it.id == job.id) it.copy(sent = sent) else it }) }
                    }
                }
            }
            // Your own upload is not news: keep it out of the new-file notifications.
            container.seenFiles.add(c.serverUrl, uploaded.id)
            refresh()
            if (container.settings.settings.value.autoCopyLink) {
                DesktopShell.copy(uploaded.link(c.serverUrl))
                report("Uploaded ${uploaded.name}. Link copied")
            } else report("Uploaded ${uploaded.name}")
        } catch (e: CancellationException) { throw e }
        catch (e: Exception) { report(e.message ?: "Couldn't upload ${file.name}.") }
    }

    fun cancelUpload(id: String) {
        uploadJobs[id]?.cancel()
        mutableState.update { s -> s.copy(uploads = s.uploads.filterNot { it.id == id }) }
    }
}

/** Largest total a drag downloads before the drop; larger drags carry the links. */
private const val DragDownloadLimit = 32L * 1024 * 1024

/** How long a drop waits for the files a drag is still downloading. */
private const val DropWaitMillis = 60_000L

/**
 * Files for a drag out of the window, as the file list Explorer, file managers, and browsers
 * accept (Linux gets it as text/uri-list). A drop asks for the data on the UI thread, which
 * waits there for downloads still running.
 */
private class FileListTransferable(private val copies: List<Deferred<File>>) : Transferable {
    override fun getTransferDataFlavors(): Array<DataFlavor> = arrayOf(DataFlavor.javaFileListFlavor)
    override fun isDataFlavorSupported(flavor: DataFlavor) = flavor == DataFlavor.javaFileListFlavor
    override fun getTransferData(flavor: DataFlavor): Any {
        if (!isDataFlavorSupported(flavor)) throw UnsupportedFlavorException(flavor)
        return try {
            runBlocking { withTimeoutOrNull(DropWaitMillis) { copies.awaitAll() } }
                ?: throw IOException("The download took too long. Save the file first, then drag it.")
        } catch (e: IOException) { throw e }
        catch (e: Exception) { throw IOException(e.message ?: "Couldn't download the file.", e) }
    }
}

/** A name safe on Windows and Linux, keeping the extension. */
internal fun safeFilename(name: String): String {
    val cleaned = name.replace(Regex("[\\\\/:*?\"<>|\\p{Cntrl}]"), "_").trim().trimEnd('.', ' ')
    return cleaned.ifBlank { "file" }.take(200)
}

/** [name] in [directory], with " (2)", " (3)" … before the extension when it already exists. */
internal fun uniqueTarget(directory: File, name: String): File = numberedNames(directory, name).first { !it.exists() }

/**
 * An earlier download of [name] in [directory]: the file itself or one of its " (n)" copies,
 * with [size] bytes. A copy edited since then has another size, so it downloads again.
 */
internal fun existingCopy(directory: File, name: String, size: Long): File? =
    numberedNames(directory, name).takeWhile { it.exists() }.firstOrNull { it.isFile && it.length() == size }

private fun numberedNames(directory: File, name: String): Sequence<File> {
    val safe = safeFilename(name)
    val base = safe.substringBeforeLast('.', safe)
    val extension = safe.substringAfterLast('.', "").let { if (it.isEmpty() || it == safe) "" else ".$it" }
    return sequenceOf(File(directory, safe)) + generateSequence(2) { it + 1 }.map { File(directory, "$base ($it)$extension") }
}
