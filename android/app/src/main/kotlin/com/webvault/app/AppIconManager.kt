package com.webvault.app

import android.content.ComponentName
import android.content.Context
import android.content.pm.PackageManager
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.graphics.Canvas
import android.graphics.Paint
import android.graphics.Path
import android.graphics.Rect
import android.graphics.RectF
import android.graphics.drawable.AdaptiveIconDrawable
import android.os.Build
import androidx.core.content.ContextCompat
import java.io.File
import java.io.FileOutputStream

/**
 * Mengelola pergantian ikon peluncur Android secara dinamis melalui
 * `<activity-alias>` secara aman dan persisten.
 *
 * Urutan pembaruan selalu:
 * 1. Simpan pilihan ke `SharedPreferences` secara sinkron (`commit()`).
 * 2. Aktifkan alias target terlebih dahulu (`DONT_KILL_APP`).
 * 3. Nonaktifkan alias lain yang masih aktif (`DONT_KILL_APP`).
 *
 * Dengan urutan ini tidak pernah ada kondisi nol peluncur aktif dan pilihan
 * pengguna tidak akan kembali ke `default` sendiri setelah restart / update.
 */
object AppIconManager {
    private const val PREFS_NAME = "webvault_app_icon"
    private const val KEY_ACTIVE_ICON = "active_icon_id"

    const val DEFAULT_ICON_ID = "default"

    data class AliasEntry(
        val id: String,
        val className: String,
        val enabledByDefault: Boolean = false,
    )

    val aliases: List<AliasEntry> = listOf(
        AliasEntry(
            id = "default",
            className = "com.webvault.app.LauncherDefault",
            enabledByDefault = true,
        ),
        AliasEntry(
            id = "dark",
            className = "com.webvault.app.LauncherDark",
        ),
        AliasEntry(
            id = "lebaran",
            className = "com.webvault.app.LauncherLebaran",
        ),
        AliasEntry(
            id = "lebaran_dark",
            className = "com.webvault.app.LauncherLebaranDark",
        ),
        AliasEntry(
            id = "christmas",
            className = "com.webvault.app.LauncherChristmas",
        ),
        AliasEntry(
            id = "christmas_dark",
            className = "com.webvault.app.LauncherChristmasDark",
        ),
        AliasEntry(
            id = "imlek",
            className = "com.webvault.app.LauncherImlek",
        ),
        AliasEntry(
            id = "imlek_dark",
            className = "com.webvault.app.LauncherImlekDark",
        ),
    )

    private val aliasById: Map<String, AliasEntry> = aliases.associateBy { it.id }

    @Volatile
    private var cachedWidgetIconKey: String? = null
    @Volatile
    private var cachedWidgetIconBitmap: Bitmap? = null

    fun isValidId(iconId: String?): Boolean =
        iconId != null && aliasById.containsKey(iconId)

    /**
     * Membaca ikon aktif saat ini dari `PackageManager` dan `SharedPreferences`.
     * Tidak pernah menimpa pilihan non-default milik pengguna ke `default`.
     */
    fun getActiveIcon(context: Context): String {
        val appCtx = context.applicationContext
        val pm = appCtx.packageManager
        val pkg = appCtx.packageName
        val prefs = appCtx.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
        val saved = prefs.getString(KEY_ACTIVE_ICON, null)?.takeIf { isValidId(it) }

        val explicitlyEnabled = aliases.firstOrNull { entry ->
            pm.getComponentEnabledSetting(ComponentName(pkg, entry.className)) ==
                PackageManager.COMPONENT_ENABLED_STATE_ENABLED
        }
        if (explicitlyEnabled != null) {
            if (saved != explicitlyEnabled.id) {
                prefs.edit().putString(KEY_ACTIVE_ICON, explicitlyEnabled.id).apply()
            }
            return explicitlyEnabled.id
        }

        if (saved != null && saved != DEFAULT_ICON_ID) {
            // Pulihkan bila pembaruan OEM sempat mengembalikan flag manifest ke default.
            applyAliasStates(appCtx, saved)
            return saved
        }

        return saved ?: DEFAULT_ICON_ID
    }

    /**
     * Memastikan status `<activity-alias>` cocok dengan pilihan tersimpan bila
     * pengguna pernah memilih ikon selain `default`. Tanpa operasi bila sudah cocok.
     */
    fun reconcileIfNeeded(context: Context) {
        val appCtx = context.applicationContext
        val prefs = appCtx.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
        val saved = prefs.getString(KEY_ACTIVE_ICON, null)?.takeIf { isValidId(it) } ?: return
        val target = aliasById[saved] ?: return
        val pm = appCtx.packageManager
        val pkg = appCtx.packageName
        val targetState = pm.getComponentEnabledSetting(ComponentName(pkg, target.className))
        val targetIsActive = targetState == PackageManager.COMPONENT_ENABLED_STATE_ENABLED ||
            (target.enabledByDefault && targetState == PackageManager.COMPONENT_ENABLED_STATE_DEFAULT)
        if (!targetIsActive) {
            applyAliasStates(appCtx, saved)
        }
    }

    /**
     * Mengganti ikon aplikasi secara atomik & persisten, lalu membersihkan
     * direktori cache sementara aplikasi secara senyap di latar belakang
     * (tanpa pop-up dan tanpa menyentuh database SQLite maupun kredensial/cookie).
     * Mengembalikan `true` bila berhasil atau sudah pada ikon yang sama.
     */
    fun clearWidgetHeaderCache() {
        cachedWidgetIconKey = null
        cachedWidgetIconBitmap = null
    }

    fun setActiveIcon(context: Context, iconId: String): Boolean {
        val target = aliasById[iconId] ?: return false
        val appCtx = context.applicationContext
        val prefs = appCtx.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
        prefs.edit().putString(KEY_ACTIVE_ICON, target.id).commit()
        clearWidgetHeaderCache()
        val ok = applyAliasStates(appCtx, target.id)
        if (ok) {
            clearAppCacheSilently(appCtx)
        }
        return ok
    }

    /**
     * Membersihkan cache sementara aplikasi (`cacheDir`, `externalCacheDir`,
     * serta folder usang `filesDir/notif_icons`) secara senyap di thread latar.
     *
     * Aman 100% terhadap seluruh data SPADA:
     * - TIDAK menyentuh `databases/` (SQLite matkul, tugas, materi, presensi).
     * - TIDAK menyentuh `shared_prefs/` (`FlutterSecureStorage`, cookie, pengaturan).
     * - TIDAK menyentuh `app_flutter/` atau berkas persisten lainnya.
     */
    fun clearAppCacheSilently(context: Context) {
        val appCtx = context.applicationContext
        Thread(
            {
                clearChildrenSafely(appCtx.cacheDir)
                appCtx.externalCacheDir?.let { clearChildrenSafely(it) }
                runCatching {
                    appCtx.externalCacheDirs?.forEach { dir ->
                        if (dir != null) clearChildrenSafely(dir)
                    }
                }
                runCatching {
                    val legacyNotifIcons = File(appCtx.filesDir, "notif_icons")
                    if (legacyNotifIcons.exists()) {
                        legacyNotifIcons.deleteRecursively()
                    }
                }
            },
            "spada-icon-cache-clean",
        ).apply {
            isDaemon = true
            start()
        }
    }

    private fun clearChildrenSafely(dir: File?) {
        if (dir == null || !dir.exists() || !dir.isDirectory) return
        val children = runCatching { dir.listFiles() }.getOrNull() ?: return
        for (child in children) {
            runCatching {
                if (child.isDirectory) {
                    child.deleteRecursively()
                } else {
                    child.delete()
                }
            }
        }
    }

    private fun mipmapResFor(iconId: String): Int = when (iconId) {
        "dark" -> R.mipmap.ic_launcher_dark
        "lebaran" -> R.mipmap.ic_launcher_lebaran
        "lebaran_dark" -> R.mipmap.ic_launcher_lebaran_dark
        "christmas" -> R.mipmap.ic_launcher_christmas
        "christmas_dark" -> R.mipmap.ic_launcher_christmas_dark
        "imlek" -> R.mipmap.ic_launcher_imlek
        "imlek_dark" -> R.mipmap.ic_launcher_imlek_dark
        else -> R.mipmap.ic_launcher
    }

    /**
     * Merender ikon aplikasi aktif dalam bentuk squircle halus untuk header
     * Android Homescreen Widget (mengikuti pilihan ikon pengguna secara dinamis).
     */
    fun getWidgetHeaderBitmap(
        context: Context,
        isDarkCard: Boolean,
        sizePx: Int = 72,
    ): Bitmap? {
        val appCtx = context.applicationContext
        val resolvedId = getActiveIcon(appCtx)
        val cacheKey = "${resolvedId}_${if (isDarkCard) 1 else 0}_$sizePx"
        val existing = cachedWidgetIconBitmap
        if (cacheKey == cachedWidgetIconKey && existing != null && !existing.isRecycled) {
            return existing
        }

        val out = try {
            val bmp = Bitmap.createBitmap(sizePx, sizePx, Bitmap.Config.ARGB_8888)
            val canvas = Canvas(bmp)
            val rect = RectF(1f, 1f, sizePx - 1f, sizePx - 1f)
            val clip = Path().apply {
                addRoundRect(
                    rect,
                    sizePx * 0.28f,
                    sizePx * 0.28f,
                    Path.Direction.CW,
                )
            }
            val saveCount = canvas.save()
            canvas.clipPath(clip)

            var drew = false
            val assetPath = "flutter_assets/assets/images/app_icons/app_icon_${resolvedId}.png"
            try {
                val boundsOpts = BitmapFactory.Options().apply { inJustDecodeBounds = true }
                appCtx.assets.open(assetPath).use { stream ->
                    BitmapFactory.decodeStream(stream, null, boundsOpts)
                }
                var sample = 1
                if (boundsOpts.outWidth > 0 && boundsOpts.outHeight > 0) {
                    val targetMin = (sizePx * 2).coerceAtLeast(128)
                    while ((boundsOpts.outWidth / (sample * 2)) >= targetMin &&
                        (boundsOpts.outHeight / (sample * 2)) >= targetMin
                    ) {
                        sample *= 2
                    }
                }
                appCtx.assets.open(assetPath).use { stream ->
                    val opts = BitmapFactory.Options().apply {
                        inSampleSize = sample
                        inPreferredConfig = Bitmap.Config.ARGB_8888
                    }
                    val decoded = BitmapFactory.decodeStream(stream, null, opts)
                    if (decoded != null) {
                        val src = Rect(0, 0, decoded.width, decoded.height)
                        val dst = RectF(0f, 0f, sizePx.toFloat(), sizePx.toFloat())
                        val paint = Paint(Paint.ANTI_ALIAS_FLAG or Paint.FILTER_BITMAP_FLAG)
                        canvas.drawBitmap(decoded, src, dst, paint)
                        decoded.recycle()
                        drew = true
                    }
                }
            } catch (_: Throwable) {
            }

            if (!drew) {
                val drawable = ContextCompat.getDrawable(appCtx, mipmapResFor(resolvedId))
                if (drawable != null) {
                    if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O &&
                        drawable is AdaptiveIconDrawable
                    ) {
                        val half = sizePx / 2f
                        canvas.scale(1.30f, 1.30f, half, half)
                    }
                    drawable.setBounds(0, 0, sizePx, sizePx)
                    drawable.draw(canvas)
                    drew = true
                }
            }

            canvas.restoreToCount(saveCount)
            if (!drew) {
                bmp.recycle()
                null
            } else {
                val borderPaint = Paint(Paint.ANTI_ALIAS_FLAG).apply {
                    style = Paint.Style.STROKE
                    strokeWidth = 1.5f
                    color = if (isDarkCard) 0x33FFFFFF else 0x1F0F172A
                }
                canvas.drawRoundRect(rect, sizePx * 0.28f, sizePx * 0.28f, borderPaint)
                bmp
            }
        } catch (_: Throwable) {
            null
        }

        if (out != null) {
            cachedWidgetIconBitmap = out
            cachedWidgetIconKey = cacheKey
        }
        return out
    }

    /**
     * Merender ikon peluncur adaptif (latar + artwork penuh) ke berkas PNG
     * lokal 192x192 berujung squircle halus agar seluruh notifikasi Android
     * menampilkan logo aplikasi sesuai pilihan aktif pengguna.
     */
    fun getNotificationIconPath(context: Context, iconId: String? = null): String? {
        val appCtx = context.applicationContext
        val resolvedId = iconId?.takeIf { isValidId(it) } ?: getActiveIcon(appCtx)
        return try {
            val dir = File(appCtx.filesDir, "notif_icons").apply { mkdirs() }
            val outFile = File(dir, "icon_${resolvedId}_v2.png")
            if (outFile.exists() && outFile.length() > 100L) {
                return outFile.absolutePath
            }
            val drawable = ContextCompat.getDrawable(appCtx, mipmapResFor(resolvedId))
                ?: return null
            val size = 192
            val bmp = Bitmap.createBitmap(size, size, Bitmap.Config.ARGB_8888)
            val canvas = Canvas(bmp)
            val clip = Path().apply {
                addRoundRect(
                    RectF(0f, 0f, size.toFloat(), size.toFloat()),
                    44f,
                    44f,
                    Path.Direction.CW,
                )
            }
            canvas.clipPath(clip)
            drawable.setBounds(0, 0, size, size)
            drawable.draw(canvas)
            val tmpFile = File(dir, "icon_${resolvedId}_v2.tmp")
            FileOutputStream(tmpFile).use { fos ->
                bmp.compress(Bitmap.CompressFormat.PNG, 100, fos)
            }
            bmp.recycle()
            if (tmpFile.renameTo(outFile) || outFile.exists()) {
                outFile.absolutePath
            } else {
                tmpFile.absolutePath
            }
        } catch (_: Throwable) {
            null
        }
    }

    private fun applyAliasStates(appCtx: Context, targetId: String): Boolean {
        val target = aliasById[targetId] ?: return false
        val pm = appCtx.packageManager
        val pkg = appCtx.packageName

        return try {
            val targetCn = ComponentName(pkg, target.className)
            val targetState = pm.getComponentEnabledSetting(targetCn)
            val targetAlreadyEnabled =
                targetState == PackageManager.COMPONENT_ENABLED_STATE_ENABLED ||
                    (target.enabledByDefault &&
                        targetState == PackageManager.COMPONENT_ENABLED_STATE_DEFAULT)
            if (!targetAlreadyEnabled) {
                pm.setComponentEnabledSetting(
                    targetCn,
                    PackageManager.COMPONENT_ENABLED_STATE_ENABLED,
                    PackageManager.DONT_KILL_APP,
                )
            }

            for (entry in aliases) {
                if (entry.id == target.id) continue
                val cn = ComponentName(pkg, entry.className)
                val state = pm.getComponentEnabledSetting(cn)
                val currentlyEnabled =
                    state == PackageManager.COMPONENT_ENABLED_STATE_ENABLED ||
                        (entry.enabledByDefault &&
                            state == PackageManager.COMPONENT_ENABLED_STATE_DEFAULT)
                if (currentlyEnabled) {
                    pm.setComponentEnabledSetting(
                        cn,
                        PackageManager.COMPONENT_ENABLED_STATE_DISABLED,
                        PackageManager.DONT_KILL_APP,
                    )
                }
            }
            true
        } catch (_: Throwable) {
            false
        }
    }
}
