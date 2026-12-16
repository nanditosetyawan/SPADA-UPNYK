package com.webvault.app

import android.content.ComponentName
import android.content.Context
import android.content.pm.PackageManager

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
     * Mengganti ikon aplikasi secara atomik & persisten.
     * Mengembalikan `true` bila berhasil atau sudah pada ikon yang sama.
     */
    fun setActiveIcon(context: Context, iconId: String): Boolean {
        val target = aliasById[iconId] ?: return false
        val appCtx = context.applicationContext
        val prefs = appCtx.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
        prefs.edit().putString(KEY_ACTIVE_ICON, target.id).commit()
        return applyAliasStates(appCtx, target.id)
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
