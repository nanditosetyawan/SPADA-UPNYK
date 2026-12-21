package com.webvault.app

import android.app.Activity
import android.app.UiModeManager
import android.content.ContentValues
import android.content.Context
import android.content.Intent
import android.content.res.Configuration
import android.graphics.Color
import android.graphics.drawable.ColorDrawable
import android.media.AudioAttributes
import android.media.MediaPlayer
import android.media.Ringtone
import android.media.RingtoneManager
import android.net.Uri
import android.os.Build
import android.os.Bundle
import android.os.Environment
import android.os.SystemClock
import android.os.VibrationEffect
import android.os.Vibrator
import android.os.VibratorManager
import android.provider.MediaStore
import android.provider.OpenableColumns
import android.speech.RecognitionListener
import android.speech.RecognizerIntent
import android.speech.SpeechRecognizer
import android.util.Log
import android.view.WindowManager
import androidx.core.content.FileProvider
import androidx.core.view.WindowCompat
import com.webvault.app.widgets.SpadaWidgetRenderer
import com.webvault.app.widgets.SpadaWidgetStore
import io.flutter.embedding.android.FlutterFragmentActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.io.FileOutputStream
import java.util.UUID

class MainActivity : FlutterFragmentActivity() {
    private var pendingSoundResult: MethodChannel.Result? = null
    private var pendingSpeechResult: MethodChannel.Result? = null
    private var soundChannel: MethodChannel? = null
    private var widgetChannel: MethodChannel? = null
    private var pendingWidgetAction: Map<String, Any?>? = null
    private var speechEventSink: EventChannel.EventSink? = null
    private var speechRecognizer: SpeechRecognizer? = null
    private var lastRmsEmitMs: Long = 0L
    private var speechSessionStartedMs: Long = 0L
    private var speechHasActivity: Boolean = false
    private var speechInitialTimeoutRetried: Boolean = false
    private var activeSpeechIntent: Intent? = null
    private var activeRingtone: Ringtone? = null
    private var activeMediaPlayer: MediaPlayer? = null
    private var lastAppliedNightMode: Boolean? = null

    override fun attachBaseContext(newBase: Context) {
        val isDark = newBase
            .getSharedPreferences(THEME_PREFS_NAME, Context.MODE_PRIVATE)
            .getBoolean(THEME_DARK_KEY, false)
        val config = Configuration(newBase.resources.configuration)
        val nightBit = if (isDark) {
            Configuration.UI_MODE_NIGHT_YES
        } else {
            Configuration.UI_MODE_NIGHT_NO
        }
        config.uiMode = (config.uiMode and Configuration.UI_MODE_NIGHT_MASK.inv()) or nightBit
        super.attachBaseContext(newBase.createConfigurationContext(config))
    }

    override fun onCreate(savedInstanceState: Bundle?) {
        val isDark = getSharedPreferences(THEME_PREFS_NAME, Context.MODE_PRIVATE)
            .getBoolean(THEME_DARK_KEY, false)
        super.onCreate(savedInstanceState)
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
            splashScreen.setOnExitAnimationListener { splashScreenView ->
                splashScreenView.remove()
            }
        }
        lastAppliedNightMode = isDark
        applyNativeWindowTheme(isDark)
        captureWidgetIntent(intent, dispatchNow = false)
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        setIntent(intent)
        captureWidgetIntent(intent, dispatchNow = true)
    }

    private fun captureWidgetIntent(intent: Intent?, dispatchNow: Boolean) {
        if (intent == null) return
        val action = intent.getStringExtra(SpadaWidgetStore.EXTRA_ACTION) ?: return
        val courseId = intent.getStringExtra(SpadaWidgetStore.EXTRA_COURSE_ID)
        intent.removeExtra(SpadaWidgetStore.EXTRA_ACTION)
        intent.removeExtra(SpadaWidgetStore.EXTRA_COURSE_ID)
        val payload = hashMapOf<String, Any?>(
            "action" to action,
            "courseId" to courseId,
        )
        val ch = widgetChannel
        if (dispatchNow && ch != null) {
            runOnUiThread {
                try {
                    ch.invokeMethod("onWidgetAction", payload)
                } catch (_: Throwable) {
                    pendingWidgetAction = payload
                }
            }
        } else {
            pendingWidgetAction = payload
        }
    }

    private fun applyNativeWindowTheme(isDark: Boolean) {
        val bgColor = Color.parseColor(if (isDark) "#0D1117" else "#F7F9FC")
        window.setBackgroundDrawable(ColorDrawable(bgColor))
        val controller = WindowCompat.getInsetsController(window, window.decorView)
        controller.isAppearanceLightStatusBars = !isDark
        controller.isAppearanceLightNavigationBars = !isDark
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        AppIconManager.reconcileIfNeeded(applicationContext)
        val messenger = flutterEngine.dartExecutor.binaryMessenger

        MethodChannel(messenger, CHANNEL)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "setSecure" -> {
                        val enable = call.argument<Boolean>("enable")
                        if (enable == null) {
                            result.error("ARG", "enable (Boolean) wajib diisi", null)
                        } else {
                            if (enable) {
                                window.addFlags(WindowManager.LayoutParams.FLAG_SECURE)
                            } else {
                                window.clearFlags(WindowManager.LayoutParams.FLAG_SECURE)
                            }
                            result.success(null)
                        }
                    }
                    else -> result.notImplemented()
                }
            }

        MethodChannel(messenger, THEME_CHANNEL)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "setThemeMode" -> {
                        val isDark = call.argument<Boolean>("isDark")
                        if (isDark == null) {
                            result.error("ARG", "isDark (Boolean) wajib diisi", null)
                        } else {
                            val prefs = getSharedPreferences(THEME_PREFS_NAME, Context.MODE_PRIVATE)
                            val prefMatches = prefs.contains(THEME_DARK_KEY) &&
                                prefs.getBoolean(THEME_DARK_KEY, false) == isDark
                            if (!prefMatches) {
                                prefs.edit()
                                    .putBoolean(THEME_DARK_KEY, isDark)
                                    .apply()
                            }
                            val shouldApply = lastAppliedNightMode != isDark || !prefMatches
                            Log.i("WebVaultTheme", "setThemeMode isDark=$isDark apply=$shouldApply")
                            if (shouldApply) {
                                lastAppliedNightMode = isDark
                                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
                                    try {
                                        val uiModeManager =
                                            getSystemService(Context.UI_MODE_SERVICE) as? UiModeManager
                                        uiModeManager?.setApplicationNightMode(
                                            if (isDark) {
                                                UiModeManager.MODE_NIGHT_YES
                                            } else {
                                                UiModeManager.MODE_NIGHT_NO
                                            },
                                        )
                                    } catch (_: Throwable) {
                                    }
                                } else {
                                    try {
                                        val cfg = Configuration(resources.configuration)
                                        val nightBit = if (isDark) {
                                            Configuration.UI_MODE_NIGHT_YES
                                        } else {
                                            Configuration.UI_MODE_NIGHT_NO
                                        }
                                        cfg.uiMode = (cfg.uiMode and Configuration.UI_MODE_NIGHT_MASK.inv()) or nightBit
                                        @Suppress("DEPRECATION")
                                        resources.updateConfiguration(cfg, resources.displayMetrics)
                                    } catch (_: Throwable) {
                                    }
                                }
                                runOnUiThread { applyNativeWindowTheme(isDark) }
                            }
                            try {
                                SpadaWidgetRenderer.refreshAll(applicationContext)
                            } catch (_: Throwable) {
                            }
                            result.success(null)
                        }
                    }
                    else -> result.notImplemented()
                }
            }

        val wChannel = MethodChannel(messenger, WIDGET_CHANNEL)
        widgetChannel = wChannel
        wChannel.setMethodCallHandler { call, result ->
            when (call.method) {
                "updateSnapshot" -> {
                    val rawJson = call.argument<String>("json")
                    if (rawJson != null) {
                        SpadaWidgetStore.saveSnapshotJson(applicationContext, rawJson)
                    }
                    SpadaWidgetRenderer.refreshAll(applicationContext)
                    result.success(true)
                }
                "refreshWidgets" -> {
                    SpadaWidgetRenderer.refreshAll(applicationContext)
                    result.success(true)
                }
                "getInitialAction" -> {
                    val next = pendingWidgetAction
                    pendingWidgetAction = null
                    result.success(next)
                }
                else -> result.notImplemented()
            }
        }

        val channel = MethodChannel(messenger, SOUND_CHANNEL)
        soundChannel = channel
        channel.setMethodCallHandler { call, result ->
                when (call.method) {
                    "pickAudioFile" -> {
                        if (pendingSoundResult != null) {
                            result.error("BUSY", "Pemilih suara masih terbuka.", null)
                            return@setMethodCallHandler
                        }
                        pendingSoundResult = result
                        val intent = Intent(Intent.ACTION_OPEN_DOCUMENT).apply {
                            addCategory(Intent.CATEGORY_OPENABLE)
                            type = "audio/*"
                            putExtra(
                                Intent.EXTRA_MIME_TYPES,
                                arrayOf(
                                    "audio/*",
                                    "application/ogg",
                                    "application/x-ogg"
                                )
                            )
                            addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
                        }
                        @Suppress("DEPRECATION")
                        startActivityForResult(intent, REQ_PICK_AUDIO)
                    }
                    "pickSystemRingtone" -> {
                        if (pendingSoundResult != null) {
                            result.error("BUSY", "Pemilih suara masih terbuka.", null)
                            return@setMethodCallHandler
                        }
                        pendingSoundResult = result
                        val existing = call.argument<String>("existingUri")
                        val intent = Intent(RingtoneManager.ACTION_RINGTONE_PICKER).apply {
                            putExtra(
                                RingtoneManager.EXTRA_RINGTONE_TYPE,
                                RingtoneManager.TYPE_NOTIFICATION
                            )
                            putExtra(
                                RingtoneManager.EXTRA_RINGTONE_TITLE,
                                "Pilih nada notifikasi"
                            )
                            putExtra(RingtoneManager.EXTRA_RINGTONE_SHOW_DEFAULT, true)
                            putExtra(RingtoneManager.EXTRA_RINGTONE_SHOW_SILENT, false)
                            if (!existing.isNullOrBlank()) {
                                putExtra(
                                    RingtoneManager.EXTRA_RINGTONE_EXISTING_URI,
                                    Uri.parse(existing)
                                )
                            }
                        }
                        @Suppress("DEPRECATION")
                        startActivityForResult(intent, REQ_PICK_RINGTONE)
                    }
                    "previewSound" -> {
                        val sound = call.argument<String>("sound")
                        if (sound.isNullOrBlank()) {
                            result.error("ARG", "sound wajib diisi", null)
                            return@setMethodCallHandler
                        }
                        playPreview(sound, result)
                    }
                    "stopPreview" -> {
                        stopActivePreview()
                        result.success(null)
                    }
                    "canOverrideUrgentVolume" -> {
                        result.success(UrgentVolumeManager.hasPolicyAccess(applicationContext))
                    }
                    "openUrgentVolumeSettings" -> {
                        result.success(UrgentVolumeManager.openPolicyAccessSettings(this))
                    }
                    "boostUrgentVolume" -> {
                        val allowDnd = call.argument<Boolean>("allowDndBypass") ?: true
                        result.success(
                            UrgentVolumeManager.boostForUrgentPlayback(
                                applicationContext,
                                allowDndBypass = allowDnd,
                            ),
                        )
                    }
                    else -> result.notImplemented()
                }
            }

        MethodChannel(messenger, POWER_CHANNEL)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "getSdkInt" -> result.success(Build.VERSION.SDK_INT)
                    "getSnapshot" -> {
                        PowerTelemetryReader.collectAsync(
                            this,
                            onSuccess = { snapshot ->
                                try {
                                    result.success(snapshot)
                                } catch (_: Throwable) {
                                }
                            },
                            onError = { t ->
                                try {
                                    result.error(
                                        "TELEMETRY_ERR",
                                        t.message ?: "Gagal membaca metrik daya.",
                                        null
                                    )
                                } catch (_: Throwable) {
                                }
                            },
                        )
                    }
                    else -> result.notImplemented()
                }
            }

        MethodChannel(messenger, SCHEDULER_CHANNEL)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "schedulePeriodic" -> {
                        val intervalMinutes = call.argument<Int>("intervalMinutes") ?: 30
                        val wifiOnly = call.argument<Boolean>("wifiOnly") ?: false
                        val batteryNotLow = call.argument<Boolean>("requireBatteryNotLow") ?: false
                        val ok = WebVaultScheduler.schedulePeriodic(
                            this,
                            intervalMinutes = intervalMinutes,
                            wifiOnly = wifiOnly,
                            requireBatteryNotLow = batteryNotLow,
                        )
                        result.success(ok)
                    }
                    "triggerImmediate" -> {
                        val force = call.argument<Boolean>("force") ?: false
                        result.success(WebVaultScheduler.triggerImmediate(this, force = force))
                    }
                    "recordNetworkSync" -> {
                        val timeMs = (call.argument<Number>("timeMs"))?.toLong()
                            ?: System.currentTimeMillis()
                        WebVaultScheduler.recordNetworkSyncAt(this, timeMs)
                        result.success(true)
                    }
                    "cancelPeriodic" -> {
                        WebVaultScheduler.cancel(this)
                        result.success(true)
                    }
                    "getStatus" -> {
                        result.success(WebVaultScheduler.getStatus(this))
                    }
                    else -> result.notImplemented()
                }
            }

        MethodChannel(messenger, HAPTICS_CHANNEL)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "tick" -> {
                        val strong = call.argument<Boolean>("strong") ?: false
                        result.success(triggerHapticTick(strong = strong))
                    }
                    else -> result.notImplemented()
                }
            }

        MethodChannel(messenger, APP_ICON_CHANNEL)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "getActiveIcon" -> {
                        result.success(AppIconManager.getActiveIcon(applicationContext))
                    }
                    "getNotificationIconPath" -> {
                        val requestedId = call.argument<String>("iconId")
                        result.success(
                            AppIconManager.getNotificationIconPath(
                                applicationContext,
                                requestedId,
                            ),
                        )
                    }
                    "setActiveIcon" -> {
                        val iconId = call.argument<String>("iconId")
                        if (iconId.isNullOrBlank() || !AppIconManager.isValidId(iconId)) {
                            result.error("ARG", "iconId tidak valid.", null)
                        } else {
                            val ok = AppIconManager.setActiveIcon(applicationContext, iconId)
                            if (ok) {
                                try {
                                    SpadaWidgetRenderer.refreshAll(applicationContext)
                                } catch (_: Throwable) {
                                }
                                result.success(iconId)
                            } else {
                                result.error(
                                    "ICON_SWITCH_FAILED",
                                    "Gagal mengganti ikon aplikasi.",
                                    null,
                                )
                            }
                        }
                    }
                    else -> result.notImplemented()
                }
            }

        EventChannel(messenger, SPEECH_EVENTS_CHANNEL)
            .setStreamHandler(object : EventChannel.StreamHandler {
                override fun onListen(arguments: Any?, events: EventChannel.EventSink?) {
                    speechEventSink = events
                }

                override fun onCancel(arguments: Any?) {
                    speechEventSink = null
                    runOnUiThread { destroySpeechRecognizer() }
                }
            })

        MethodChannel(messenger, SPEECH_CHANNEL)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "isAvailable" -> {
                        result.success(SpeechRecognizer.isRecognitionAvailable(this))
                    }
                    "startStream" -> {
                        val locale = call.argument<String>("locale") ?: "id-ID"
                        runOnUiThread {
                            val ok = startSpeechStream(locale)
                            result.success(ok)
                        }
                    }
                    "stopStream" -> {
                        runOnUiThread {
                            try {
                                speechRecognizer?.stopListening()
                            } catch (_: Throwable) {
                            }
                            result.success(true)
                        }
                    }
                    "cancelStream" -> {
                        runOnUiThread {
                            destroySpeechRecognizer()
                            result.success(true)
                        }
                    }
                    "listen" -> {
                        if (pendingSpeechResult != null) {
                            result.error("BUSY", "Input suara sedang aktif.", null)
                            return@setMethodCallHandler
                        }
                        val prompt = call.argument<String>("prompt")
                            ?: "Sebutkan nama mata kuliah atau tugas"
                        val locale = call.argument<String>("locale") ?: "id-ID"
                        val intent = Intent(RecognizerIntent.ACTION_RECOGNIZE_SPEECH).apply {
                            putExtra(
                                RecognizerIntent.EXTRA_LANGUAGE_MODEL,
                                RecognizerIntent.LANGUAGE_MODEL_FREE_FORM,
                            )
                            putExtra(RecognizerIntent.EXTRA_LANGUAGE, locale)
                            putExtra(RecognizerIntent.EXTRA_LANGUAGE_PREFERENCE, locale)
                            putExtra(RecognizerIntent.EXTRA_PROMPT, prompt)
                            putExtra(RecognizerIntent.EXTRA_MAX_RESULTS, 1)
                            putExtra(
                                RecognizerIntent.EXTRA_SPEECH_INPUT_COMPLETE_SILENCE_LENGTH_MILLIS,
                                5500L,
                            )
                            putExtra(
                                RecognizerIntent.EXTRA_SPEECH_INPUT_POSSIBLY_COMPLETE_SILENCE_LENGTH_MILLIS,
                                4000L,
                            )
                            putExtra(
                                RecognizerIntent.EXTRA_SPEECH_INPUT_MINIMUM_LENGTH_MILLIS,
                                12000L,
                            )
                        }
                        if (intent.resolveActivity(packageManager) == null) {
                            result.error(
                                "UNAVAILABLE",
                                "Layanan input suara tidak tersedia di perangkat ini.",
                                null,
                            )
                            return@setMethodCallHandler
                        }
                        pendingSpeechResult = result
                        try {
                            @Suppress("DEPRECATION")
                            startActivityForResult(intent, REQ_SPEECH_INPUT)
                        } catch (t: Throwable) {
                            pendingSpeechResult = null
                            result.error(
                                "UNAVAILABLE",
                                t.message ?: "Gagal membuka input suara.",
                                null,
                            )
                        }
                    }
                    else -> result.notImplemented()
                }
            }
    }

    private fun triggerHapticTick(strong: Boolean): Boolean {
        val vibrator = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
            val mgr = getSystemService(Context.VIBRATOR_MANAGER_SERVICE) as? VibratorManager
            mgr?.defaultVibrator
        } else {
            @Suppress("DEPRECATION")
            getSystemService(Context.VIBRATOR_SERVICE) as? Vibrator
        } ?: return false

        if (!vibrator.hasVibrator()) return false

        return try {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R &&
                vibrator.areAllPrimitivesSupported(
                    VibrationEffect.Composition.PRIMITIVE_CLICK
                )
            ) {
                val scale = if (strong) 0.75f else 0.52f
                val effect = VibrationEffect.startComposition()
                    .addPrimitive(VibrationEffect.Composition.PRIMITIVE_CLICK, scale)
                    .compose()
                vibrator.vibrate(effect)
                true
            } else if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                val durationMs = if (strong) 18L else 12L
                val amplitude = if (vibrator.hasAmplitudeControl()) {
                    if (strong) 170 else 120
                } else {
                    VibrationEffect.DEFAULT_AMPLITUDE
                }
                vibrator.vibrate(VibrationEffect.createOneShot(durationMs, amplitude))
                true
            } else {
                @Suppress("DEPRECATION")
                vibrator.vibrate(if (strong) 18L else 12L)
                true
            }
        } catch (_: Throwable) {
            false
        }
    }

    @Deprecated("Deprecated in Java")
    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        super.onActivityResult(requestCode, resultCode, data)
        if (requestCode == REQ_SPEECH_INPUT) {
            val pending = pendingSpeechResult ?: return
            pendingSpeechResult = null
            if (resultCode != Activity.RESULT_OK || data == null) {
                pending.success(null)
                return
            }
            val matches = data.getStringArrayListExtra(RecognizerIntent.EXTRA_RESULTS)
            val recognized = matches?.firstOrNull()?.trim()
            pending.success(if (recognized.isNullOrEmpty()) null else recognized)
            return
        }
        if (requestCode != REQ_PICK_AUDIO && requestCode != REQ_PICK_RINGTONE) {
            return
        }
        val pending = pendingSoundResult ?: return
        pendingSoundResult = null

        if (resultCode != Activity.RESULT_OK || data == null) {
            pending.success(null)
            return
        }

        if (requestCode == REQ_PICK_RINGTONE) {
            @Suppress("DEPRECATION")
            val uri: Uri? = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
                data.getParcelableExtra(
                    RingtoneManager.EXTRA_RINGTONE_PICKED_URI,
                    Uri::class.java
                )
            } else {
                data.getParcelableExtra(RingtoneManager.EXTRA_RINGTONE_PICKED_URI)
            }
            if (uri == null) {
                pending.success(null)
                return
            }
            val title = try {
                RingtoneManager.getRingtone(this, uri)?.getTitle(this)
                    ?: "Nada sistem"
            } catch (_: Throwable) {
                "Nada sistem"
            }
            pending.success(mapOf("uri" to uri.toString(), "title" to title))
            return
        }

        val sourceUri = data.data
        if (sourceUri == null) {
            pending.success(null)
            return
        }

        Thread {
            try {
                val imported = importAudioUri(sourceUri)
                runOnUiThread { pending.success(imported) }
            } catch (t: Throwable) {
                runOnUiThread {
                    pending.error(
                        "IMPORT_FAILED",
                        t.message ?: "Gagal mengimpor file audio.",
                        null
                    )
                }
            }
        }.start()
    }

    private fun importAudioUri(sourceUri: Uri): Map<String, String> {
        val meta = queryDisplayMeta(sourceUri)
        val rawName = meta.first
        val mime = resolveAudioMime(rawName, meta.second)
        val ext = resolveExtension(rawName, mime)
        val displayBase = rawName.substringBeforeLast('.').ifBlank { "Custom Notif" }
        val uniqueFileName =
            "${sanitizeFilename(displayBase)}_${System.currentTimeMillis() % 100000}.$ext"

        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            val values = ContentValues().apply {
                put(MediaStore.Audio.Media.DISPLAY_NAME, uniqueFileName)
                put(MediaStore.Audio.Media.TITLE, displayBase)
                put(MediaStore.Audio.Media.MIME_TYPE, mime)
                put(MediaStore.Audio.Media.IS_NOTIFICATION, 1)
                put(
                    MediaStore.Audio.Media.RELATIVE_PATH,
                    "${Environment.DIRECTORY_NOTIFICATIONS}/WebVault"
                )
                put(MediaStore.Audio.Media.IS_PENDING, 1)
            }
            val collection =
                MediaStore.Audio.Media.getContentUri(MediaStore.VOLUME_EXTERNAL_PRIMARY)
            val inserted = contentResolver.insert(collection, values)
                ?: throw IllegalStateException("MediaStore menolak pembuatan entri audio.")

            try {
                var totalBytes = 0L
                contentResolver.openInputStream(sourceUri)?.use { input ->
                    contentResolver.openOutputStream(inserted)?.use { output ->
                        val buf = ByteArray(16 * 1024)
                        while (true) {
                            val n = input.read(buf)
                            if (n <= 0) break
                            totalBytes += n
                            if (totalBytes > MAX_SOUND_BYTES) {
                                throw IllegalArgumentException(
                                    "Ukuran file audio maksimal 15 MB."
                                )
                            }
                            output.write(buf, 0, n)
                        }
                    } ?: throw IllegalStateException("Gagal menulis audio ke MediaStore.")
                } ?: throw IllegalStateException("Gagal membaca file audio terpilih.")

                if (totalBytes <= 0L) {
                    throw IllegalArgumentException("File audio kosong.")
                }

                val publish = ContentValues().apply {
                    put(MediaStore.Audio.Media.IS_PENDING, 0)
                }
                contentResolver.update(inserted, publish, null, null)
                return mapOf("uri" to inserted.toString(), "title" to displayBase)
            } catch (t: Throwable) {
                try {
                    contentResolver.delete(inserted, null, null)
                } catch (_: Throwable) {
                }
                throw t
            }
        }

        // Fallback API 26-28: salin ke files/custom_sounds via FileProvider.
        val dir = File(filesDir, "custom_sounds").apply { mkdirs() }
        val outFile = File(dir, "${UUID.randomUUID().toString().take(8)}_$uniqueFileName")
        var totalBytes = 0L
        contentResolver.openInputStream(sourceUri)?.use { input ->
            FileOutputStream(outFile).use { output ->
                val buf = ByteArray(16 * 1024)
                while (true) {
                    val n = input.read(buf)
                    if (n <= 0) break
                    totalBytes += n
                    if (totalBytes > MAX_SOUND_BYTES) {
                        outFile.delete()
                        throw IllegalArgumentException("Ukuran file audio maksimal 15 MB.")
                    }
                    output.write(buf, 0, n)
                }
            }
        } ?: throw IllegalStateException("Gagal membaca file audio.")

        if (totalBytes <= 0L) {
            outFile.delete()
            throw IllegalArgumentException("File audio kosong.")
        }

        val providerUri = FileProvider.getUriForFile(
            this,
            "${packageName}.fileprovider",
            outFile
        )
        grantUriPermission(
            "com.android.systemui",
            providerUri,
            Intent.FLAG_GRANT_READ_URI_PERMISSION
        )
        grantUriPermission(
            "android",
            providerUri,
            Intent.FLAG_GRANT_READ_URI_PERMISSION
        )
        return mapOf("uri" to providerUri.toString(), "title" to displayBase)
    }

    private fun queryDisplayMeta(uri: Uri): Pair<String, String?> {
        var name = "custom_notif"
        contentResolver.query(uri, arrayOf(OpenableColumns.DISPLAY_NAME), null, null, null)
            ?.use { c ->
                if (c.moveToFirst()) {
                    val idx = c.getColumnIndex(OpenableColumns.DISPLAY_NAME)
                    if (idx >= 0) {
                        val candidate = c.getString(idx)
                        if (!candidate.isNullOrBlank()) name = candidate
                    }
                }
            }
        val mime = contentResolver.getType(uri)
        return name to mime
    }

    private fun resolveAudioMime(fileName: String, detectedMime: String?): String {
        if (!detectedMime.isNullOrBlank() &&
            detectedMime.startsWith("audio/") &&
            detectedMime != "audio/*"
        ) {
            return detectedMime
        }
        return when (fileName.substringAfterLast('.', "").lowercase()) {
            "mp3" -> "audio/mpeg"
            "wav" -> "audio/wav"
            "ogg", "opus" -> "audio/ogg"
            "m4a", "mp4" -> "audio/mp4"
            "aac" -> "audio/aac"
            "flac" -> "audio/flac"
            "webm" -> "audio/webm"
            else -> "audio/mpeg"
        }
    }

    private fun resolveExtension(fileName: String, mime: String): String {
        val ext = fileName.substringAfterLast('.', "").lowercase()
        if (ext in setOf("mp3", "wav", "ogg", "opus", "m4a", "aac", "flac", "webm")) {
            return ext
        }
        return when {
            mime.contains("wav") -> "wav"
            mime.contains("ogg") -> "ogg"
            mime.contains("mp4") || mime.contains("m4a") -> "m4a"
            mime.contains("aac") -> "aac"
            mime.contains("flac") -> "flac"
            else -> "mp3"
        }
    }

    private fun sanitizeFilename(raw: String): String =
        raw.replace(Regex("[^A-Za-z0-9_\\-]+"), "_")
            .trim('_')
            .ifBlank { "sound" }
            .take(40)

    private fun playPreview(sound: String, result: MethodChannel.Result) {
        stopActivePreview()
        val attrs = AudioAttributes.Builder()
            .setUsage(AudioAttributes.USAGE_NOTIFICATION)
            .setContentType(AudioAttributes.CONTENT_TYPE_SONIFICATION)
            .build()

        // Utamakan MediaPlayer + openRawResourceFd untuk aset bawaan agar OS
        // tidak diam-diam fallback ke nada notifikasi standar HP.
        try {
            val mp = MediaPlayer().apply {
                setAudioAttributes(attrs)
                if (!sound.contains("://")) {
                    val resId = resources.getIdentifier(sound, "raw", packageName)
                    if (resId == 0) {
                        release()
                        throw IllegalArgumentException("Resource suara tidak ditemukan.")
                    }
                    resources.openRawResourceFd(resId).use { afd ->
                        setDataSource(afd.fileDescriptor, afd.startOffset, afd.length)
                    }
                } else {
                    setDataSource(applicationContext, Uri.parse(sound))
                }
                setOnCompletionListener { player ->
                    if (activeMediaPlayer === player) {
                        activeMediaPlayer = null
                    }
                    try {
                        player.release()
                    } catch (_: Throwable) {
                    }
                    runOnUiThread {
                        soundChannel?.invokeMethod("onPreviewCompleted", sound)
                    }
                }
                setOnErrorListener { player, _, _ ->
                    if (activeMediaPlayer === player) {
                        activeMediaPlayer = null
                    }
                    try {
                        player.release()
                    } catch (_: Throwable) {
                    }
                    runOnUiThread {
                        soundChannel?.invokeMethod("onPreviewCompleted", sound)
                    }
                    true
                }
                prepare()
                start()
            }
            activeMediaPlayer = mp
            result.success(true)
            return
        } catch (_: Throwable) {
            stopActivePreview()
        }

        // Fallback RingtoneManager untuk URI ringtone sistem tertentu.
        try {
            val uri = if (sound.contains("://")) {
                Uri.parse(sound)
            } else {
                Uri.parse("android.resource://$packageName/raw/$sound")
            }
            val ringtone = RingtoneManager.getRingtone(applicationContext, uri)
            if (ringtone == null) {
                result.error("UNPLAYABLE", "Suara tidak dapat diputar.", null)
                return
            }
            ringtone.audioAttributes = attrs
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
                ringtone.isLooping = false
            }
            activeRingtone = ringtone
            ringtone.play()
            result.success(true)
        } catch (t: Throwable) {
            result.error("PREVIEW_ERR", t.message ?: "Gagal memutar pratinjau.", null)
        }
    }

    private fun stopActivePreview() {
        try {
            activeMediaPlayer?.apply {
                if (isPlaying) stop()
                release()
            }
        } catch (_: Throwable) {
        }
        activeMediaPlayer = null
        try {
            activeRingtone?.stop()
        } catch (_: Throwable) {
        }
        activeRingtone = null
    }

    private fun emitSpeechEvent(payload: Map<String, Any?>) {
        runOnUiThread {
            try {
                speechEventSink?.success(payload)
            } catch (_: Throwable) {
            }
        }
    }

    private fun startSpeechStream(locale: String): Boolean {
        destroySpeechRecognizer()
        if (!SpeechRecognizer.isRecognitionAvailable(this)) {
            emitSpeechEvent(
                mapOf(
                    "type" to "error",
                    "code" to "UNAVAILABLE",
                    "message" to "Layanan pengenalan suara tidak tersedia di perangkat ini.",
                ),
            )
            return false
        }

        val recognizer = try {
            SpeechRecognizer.createSpeechRecognizer(this)
        } catch (t: Throwable) {
            emitSpeechEvent(
                mapOf(
                    "type" to "error",
                    "code" to "UNAVAILABLE",
                    "message" to (t.message ?: "Gagal menyiapkan layanan suara."),
                ),
            )
            return false
        }
        speechRecognizer = recognizer
        lastRmsEmitMs = 0L
        speechSessionStartedMs = SystemClock.elapsedRealtime()
        speechHasActivity = false
        speechInitialTimeoutRetried = false

        val intent = Intent(RecognizerIntent.ACTION_RECOGNIZE_SPEECH).apply {
            putExtra(
                RecognizerIntent.EXTRA_LANGUAGE_MODEL,
                RecognizerIntent.LANGUAGE_MODEL_FREE_FORM,
            )
            putExtra(RecognizerIntent.EXTRA_LANGUAGE, locale)
            putExtra(RecognizerIntent.EXTRA_LANGUAGE_PREFERENCE, locale)
            putExtra(RecognizerIntent.EXTRA_PARTIAL_RESULTS, true)
            putExtra(RecognizerIntent.EXTRA_MAX_RESULTS, 1)
            putExtra(RecognizerIntent.EXTRA_CALLING_PACKAGE, packageName)
            putExtra(
                RecognizerIntent.EXTRA_SPEECH_INPUT_COMPLETE_SILENCE_LENGTH_MILLIS,
                5500L,
            )
            putExtra(
                RecognizerIntent.EXTRA_SPEECH_INPUT_POSSIBLY_COMPLETE_SILENCE_LENGTH_MILLIS,
                4000L,
            )
            putExtra(
                RecognizerIntent.EXTRA_SPEECH_INPUT_MINIMUM_LENGTH_MILLIS,
                12000L,
            )
        }
        activeSpeechIntent = intent

        recognizer.setRecognitionListener(object : RecognitionListener {
            override fun onReadyForSpeech(params: Bundle?) {
                emitSpeechEvent(mapOf("type" to "ready"))
            }

            override fun onBeginningOfSpeech() {
                speechHasActivity = true
                emitSpeechEvent(mapOf("type" to "speechStart"))
            }

            override fun onRmsChanged(rmsdB: Float) {
                val now = SystemClock.elapsedRealtime()
                if (now - lastRmsEmitMs < 28L) return
                lastRmsEmitMs = now
                emitSpeechEvent(mapOf("type" to "rms", "db" to rmsdB.toDouble()))
            }

            override fun onBufferReceived(buffer: ByteArray?) {}

            override fun onEndOfSpeech() {
                emitSpeechEvent(mapOf("type" to "endOfSpeech"))
            }

            override fun onError(error: Int) {
                val elapsed = SystemClock.elapsedRealtime() - speechSessionStartedMs
                val retryIntent = activeSpeechIntent
                if (!speechHasActivity &&
                    !speechInitialTimeoutRetried &&
                    error == SpeechRecognizer.ERROR_SPEECH_TIMEOUT &&
                    elapsed < 7000L &&
                    retryIntent != null
                ) {
                    speechInitialTimeoutRetried = true
                    try {
                        recognizer.cancel()
                        recognizer.startListening(retryIntent)
                        return
                    } catch (_: Throwable) {
                    }
                }
                val (code, message) = mapSpeechError(error)
                destroySpeechRecognizer()
                emitSpeechEvent(
                    mapOf(
                        "type" to "error",
                        "code" to code,
                        "message" to message,
                    ),
                )
            }

            override fun onResults(results: Bundle?) {
                val matches = results?.getStringArrayList(SpeechRecognizer.RESULTS_RECOGNITION)
                val text = matches?.firstOrNull()?.trim().orEmpty()
                destroySpeechRecognizer()
                emitSpeechEvent(mapOf("type" to "result", "text" to text))
            }

            override fun onPartialResults(partialResults: Bundle?) {
                val matches =
                    partialResults?.getStringArrayList(SpeechRecognizer.RESULTS_RECOGNITION)
                val text = matches?.firstOrNull()?.trim().orEmpty()
                if (text.isNotEmpty()) {
                    speechHasActivity = true
                    emitSpeechEvent(mapOf("type" to "partial", "text" to text))
                }
            }

            override fun onEvent(eventType: Int, params: Bundle?) {}
        })

        return try {
            recognizer.startListening(intent)
            true
        } catch (t: Throwable) {
            destroySpeechRecognizer()
            emitSpeechEvent(
                mapOf(
                    "type" to "error",
                    "code" to "START_FAILED",
                    "message" to (t.message ?: "Gagal memulai mikrofon."),
                ),
            )
            false
        }
    }

    private fun destroySpeechRecognizer() {
        val current = speechRecognizer ?: return
        speechRecognizer = null
        activeSpeechIntent = null
        speechHasActivity = false
        speechInitialTimeoutRetried = false
        try {
            current.cancel()
        } catch (_: Throwable) {
        }
        try {
            current.destroy()
        } catch (_: Throwable) {
        }
    }

    private fun mapSpeechError(error: Int): Pair<String, String> = when (error) {
        SpeechRecognizer.ERROR_INSUFFICIENT_PERMISSIONS ->
            "PERMISSION" to "Izin mikrofon diperlukan untuk pencarian suara."
        SpeechRecognizer.ERROR_NO_MATCH ->
            "NO_MATCH" to "Suara belum terbaca. Coba ucapkan lebih jelas."
        SpeechRecognizer.ERROR_SPEECH_TIMEOUT ->
            "TIMEOUT" to "Tidak ada suara terdeteksi. Coba lagi."
        SpeechRecognizer.ERROR_NETWORK, SpeechRecognizer.ERROR_NETWORK_TIMEOUT ->
            "NETWORK" to "Koneksi internet dibutuhkan untuk pengenalan suara."
        SpeechRecognizer.ERROR_AUDIO ->
            "AUDIO" to "Mikrofon sedang dipakai aplikasi lain."
        SpeechRecognizer.ERROR_RECOGNIZER_BUSY ->
            "BUSY" to "Layanan suara sedang sibuk. Coba sesaat lagi."
        else ->
            "ERROR" to "Pengenalan suara gagal. Ketuk coba lagi."
    }

    override fun onStop() {
        // Lepas sumber daya khusus UI (mikrofon & pratinjau audio) segera saat
        // aplikasi masuk Recents / latar belakang; biarkan backend tetap berjalan.
        destroySpeechRecognizer()
        stopActivePreview()
        WebVaultScheduler.ensureScheduledIfActive(applicationContext)
        try {
            SpadaWidgetRenderer.refreshAll(applicationContext)
        } catch (_: Throwable) {
        }
        super.onStop()
    }

    override fun onDestroy() {
        destroySpeechRecognizer()
        stopActivePreview()
        WebVaultScheduler.ensureScheduledIfActive(applicationContext)
        super.onDestroy()
    }

    companion object {
        const val CHANNEL = "webvault/secure"
        const val THEME_CHANNEL = "webvault/theme"
        const val WIDGET_CHANNEL = "webvault/widget"
        const val SOUND_CHANNEL = "webvault/sounds"
        const val THEME_PREFS_NAME = "webvault_theme_prefs"
        const val THEME_DARK_KEY = "is_dark_mode"
        const val POWER_CHANNEL = "webvault/power"
        const val SCHEDULER_CHANNEL = "webvault/scheduler"
        const val HAPTICS_CHANNEL = "webvault/haptics"
        const val APP_ICON_CHANNEL = "webvault/app_icon"
        const val SPEECH_CHANNEL = "webvault/speech"
        const val SPEECH_EVENTS_CHANNEL = "webvault/speech_events"
        private const val REQ_PICK_AUDIO = 9401
        private const val REQ_PICK_RINGTONE = 9402
        private const val REQ_SPEECH_INPUT = 9403
        private const val MAX_SOUND_BYTES = 15L * 1024L * 1024L
    }
}
