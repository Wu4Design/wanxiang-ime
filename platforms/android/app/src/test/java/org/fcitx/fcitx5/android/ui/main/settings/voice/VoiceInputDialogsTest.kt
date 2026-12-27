/* SPDX-License-Identifier: LGPL-2.1-or-later */
package org.fcitx.fcitx5.android.ui.main.settings.voice

import android.content.ContextWrapper
import android.os.UserManager
import kotlinx.coroutines.runBlocking
import org.fcitx.fcitx5.android.FcitxApplication
import org.fcitx.fcitx5.android.input.voice.OfflineVoiceMode
import org.fcitx.fcitx5.android.input.voice.OfflineVoiceModel
import org.fcitx.fcitx5.android.ui.common.SettingsUiActivity
import org.fcitx.fcitx5.android.ui.main.settings.behavior.editor.EditorApplicationShadow
import org.junit.After
import org.junit.Assert.*
import org.junit.Before
import org.junit.Rule
import org.junit.Test
import org.junit.rules.TemporaryFolder
import org.junit.runner.RunWith
import org.robolectric.Robolectric
import org.robolectric.RobolectricTestRunner
import org.robolectric.Shadows.shadowOf
import org.robolectric.android.controller.ActivityController
import org.robolectric.annotation.Config
import java.io.File
import java.io.RandomAccessFile

@RunWith(RobolectricTestRunner::class)
@Config(sdk = [Config.OLDEST_SDK], application = FcitxApplication::class, shadows = [EditorApplicationShadow::class])
class VoiceInputDialogsTest {
    private class HostActivity : SettingsUiActivity()
    private lateinit var controller: ActivityController<HostActivity>
    @get:Rule val temporary = TemporaryFolder()

    @Before fun setUp() {
        controller = Robolectric.buildActivity(HostActivity::class.java).setup()
    }
    @After fun tearDown() {
        controller.pause().stop().destroy()
    }

    @Test fun modelRemovalRequiresReleaseAndKeepsOtherFiles() = runBlocking {
        val noBackup = temporary.newFolder()
        val context = object : ContextWrapper(controller.get()) {
            override fun getNoBackupFilesDir() = noBackup
        }
        shadowOf(context.getSystemService(UserManager::class.java)).setUserUnlocked(true)
        val root = File(noBackup, "offline-voice")
        val mode = OfflineVoiceMode.STREAMING
        val otherMode = OfflineVoiceMode.UTTERANCE
        val model = installedFixture(root, mode)
        val other = installedFixture(root, otherMode)

        assertEquals(model, OfflineVoiceModel.installed(context, mode))
        assertEquals(other, OfflineVoiceModel.installed(context, otherMode))
        assertFalse(OfflineVoiceModel.remove(context, mode) { false })
        assertEquals(model, OfflineVoiceModel.installed(context, mode))
        assertTrue(OfflineVoiceModel.remove(context, mode) {
            assertTrue(model.isDirectory)
            true
        })
        assertNull(OfflineVoiceModel.installed(context, mode))
        assertEquals(other, OfflineVoiceModel.installed(context, otherMode))
    }

    private fun installedFixture(root: File, mode: OfflineVoiceMode): File {
        val model = File(root, mode.directoryName).apply { mkdirs() }
        for ((name, bytes) in mode.files) {
            RandomAccessFile(File(model, name), "rw").use { it.setLength(bytes) }
        }
        return model
    }
}
