package com.uzukip.gokapi.desktop.ui

import com.uzukip.gokapi.ui.components.LocalPreviewSource
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.animation.AnimatedContent
import androidx.compose.animation.fadeIn
import androidx.compose.animation.fadeOut
import androidx.compose.animation.scaleOut
import androidx.compose.animation.slideInHorizontally
import androidx.compose.animation.slideOutHorizontally
import androidx.compose.animation.togetherWith
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.material3.MaterialTheme
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.SideEffect
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.unit.IntOffset
import com.uzukip.gokapi.desktop.DesktopContainer
import java.io.File
import kotlinx.coroutines.flow.Flow

internal class SettingsDrafts {
    var server = false
    var pairing = false
    var notifications = false
    var downloadLimit = false
    val pending get() = server || pairing || notifications || downloadLimit
}

internal enum class Screen { HOME, SETTINGS }

/**
 * Home and Settings with the Android app's shared-axis X motion: the incoming screen slides
 * a quarter width and fades in, the covered one drifts back. Back plays it in reverse.
 */
@Composable
internal fun DesktopApp(
    container: DesktopContainer,
    files: FilesModel,
    browser: BrowserState,
    keys: KeyActions,
    trayAvailable: Boolean,
    uploadRequests: Flow<Unit>,
    incomingUploads: Flow<List<File>>,
    onPickFiles: () -> List<File>,
) {
    var screen by browser.screen
    var serverChanged by browser.serverChanged
    // The tray's Upload files… goes back to the file list, which then opens the picker.
    var uploadPending by remember { mutableStateOf(false) }
    // Files from Explorer's Upload to Gokapi, gathered until the file list takes them.
    var launchUploads by remember { mutableStateOf<List<File>>(emptyList()) }
    LaunchedEffect(incomingUploads) {
        incomingUploads.collect { added ->
            screen = Screen.HOME
            launchUploads = launchUploads + added
        }
    }
    LaunchedEffect(uploadRequests) {
        uploadRequests.collect {
            screen = Screen.HOME
            uploadPending = true
        }
    }
    SideEffect {
        browser.keepWindow = launchUploads.isNotEmpty() || uploadPending
    }
    val motion = MaterialTheme.motionScheme
    AnimatedContent(
        targetState = screen,
        modifier = Modifier.fillMaxSize().background(MaterialTheme.colorScheme.surface),
        transitionSpec = {
            val spatial = motion.defaultSpatialSpec<IntOffset>()
            if (targetState == Screen.SETTINGS) {
                (slideInHorizontally(spatial) { it / 4 } + fadeIn(motion.defaultEffectsSpec()))
                    .togetherWith(slideOutHorizontally(spatial) { -it / 10 } + fadeOut(motion.fastEffectsSpec()))
            } else {
                (slideInHorizontally(spatial) { -it / 10 } + fadeIn(motion.defaultEffectsSpec()))
                    .togetherWith(slideOutHorizontally(spatial) { it / 4 } + scaleOut(motion.defaultSpatialSpec(), targetScale = 0.94f) + fadeOut(motion.fastEffectsSpec()))
            }
        },
        label = "screen",
    ) { target ->
        when (target) {
            Screen.HOME -> {
                val previews by container.previewSource.collectAsState()
                CompositionLocalProvider(LocalPreviewSource provides previews) {
                    FilesScreen(
                        files, browser, keys, onPickFiles, uploadPending,
                        onUploadHandled = { uploadPending = false },
                        launchUploads = launchUploads,
                        onLaunchUploadsHandled = { launchUploads = emptyList() },
                        onOpenSettings = { screen = Screen.SETTINGS },
                    )
                }
            }
            Screen.SETTINGS -> SettingsScreen(
                container,
                keys,
                trayAvailable,
                drafts = browser.drafts,
                onServerSaved = { serverChanged = true },
                onBack = {
                    screen = Screen.HOME
                    if (serverChanged) { serverChanged = false; files.refresh() }
                },
            )
        }
    }
}
