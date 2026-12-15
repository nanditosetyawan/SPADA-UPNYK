package com.webvault.app

import android.app.ActivityManager
import android.app.usage.UsageStatsManager
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.net.ConnectivityManager
import android.net.NetworkCapabilities
import android.net.TrafficStats
import android.os.BatteryManager
import android.os.Build
import android.os.Debug
import android.os.Handler
import android.os.Looper
import android.os.PowerManager
import android.os.Process
import android.os.SystemClock
import java.io.File
import java.util.Locale
import java.util.concurrent.Executors
import kotlin.math.roundToInt

/**
 * Pembaca metrik konsumsi CPU, trafik jaringan UID, memori, dan status baterai
 * perangkat memakai API resmi Android SDK tanpa izin root/sistem khusus.
 */
object PowerTelemetryReader {
    private val mainHandler = Handler(Looper.getMainLooper())

    // Executor latar berprioritas THREAD_PRIORITY_BACKGROUND (nice +10) agar
    // Linux Energy-Aware Scheduling (EAS) menjalankan pembacaan /proc, /sys,
    // BatteryManager, dan Debug.getMemoryInfo pada inti CPU LITTLE hemat daya
    // tanpa pernah memblokir Main UI Thread.
    private val littleCoreExecutor = Executors.newSingleThreadExecutor { runnable ->
        Thread({
            try {
                Process.setThreadPriority(Process.THREAD_PRIORITY_BACKGROUND)
            } catch (_: Throwable) {
            }
            runnable.run()
        }, "webvault-telemetry-bg").apply {
            isDaemon = true
        }
    }

    fun collectAsync(
        context: Context,
        onSuccess: (Map<String, Any?>) -> Unit,
        onError: (Throwable) -> Unit,
    ) {
        val appCtx = context.applicationContext
        littleCoreExecutor.execute {
            try {
                val snapshot = collect(appCtx)
                mainHandler.post { onSuccess(snapshot) }
            } catch (t: Throwable) {
                mainHandler.post { onError(t) }
            }
        }
    }

    fun collect(context: Context): Map<String, Any?> {
        val appCtx = context.applicationContext
        val uid = Process.myUid()
        val procCpuMs = Process.getElapsedCpuTime()
        val bootElapsedMs = SystemClock.elapsedRealtime()
        val uidRx = TrafficStats.getUidRxBytes(uid).let { if (it < 0L) 0L else it }
        val uidTx = TrafficStats.getUidTxBytes(uid).let { if (it < 0L) 0L else it }

        val memInfo = Debug.MemoryInfo()
        Debug.getMemoryInfo(memInfo)
        val pssKb = memInfo.totalPss

        val bm = appCtx.getSystemService(Context.BATTERY_SERVICE) as? BatteryManager
        val pm = appCtx.getSystemService(Context.POWER_SERVICE) as? PowerManager
        val cm = appCtx.getSystemService(Context.CONNECTIVITY_SERVICE) as? ConnectivityManager

        val batteryIntent =
            appCtx.registerReceiver(null, IntentFilter(Intent.ACTION_BATTERY_CHANGED))
        val level = batteryIntent?.getIntExtra(BatteryManager.EXTRA_LEVEL, -1) ?: -1
        val scale = batteryIntent?.getIntExtra(BatteryManager.EXTRA_SCALE, 100) ?: 100
        val batteryPct = if (level >= 0 && scale > 0) {
            (level * 100.0) / scale.toDouble()
        } else {
            -1.0
        }
        val status = batteryIntent?.getIntExtra(BatteryManager.EXTRA_STATUS, -1) ?: -1
        val isCharging = status == BatteryManager.BATTERY_STATUS_CHARGING ||
            status == BatteryManager.BATTERY_STATUS_FULL
        val tempTenths = batteryIntent?.getIntExtra(BatteryManager.EXTRA_TEMPERATURE, 0) ?: 0
        val voltageMv = batteryIntent?.getIntExtra(BatteryManager.EXTRA_VOLTAGE, 0) ?: 0

        var chargeCounterUah: Long? = null
        var currentNowUa: Long? = null
        if (bm != null) {
            val cc = bm.getLongProperty(BatteryManager.BATTERY_PROPERTY_CHARGE_COUNTER)
            if (cc != Long.MIN_VALUE && cc != Int.MIN_VALUE.toLong() && cc > 0L) {
                chargeCounterUah = cc
            }
            val cur = bm.getLongProperty(BatteryManager.BATTERY_PROPERTY_CURRENT_NOW)
            if (cur != Long.MIN_VALUE && cur != Int.MIN_VALUE.toLong() && cur != 0L) {
                currentNowUa = cur
            }
        }

        val inferredCapacityMah = if (chargeCounterUah != null && batteryPct >= 5.0) {
            val est = ((chargeCounterUah / 1000.0) / (batteryPct / 100.0)).roundToInt()
            if (est in 1500..15000) est else null
        } else {
            null
        }

        var networkType = "none"
        if (cm != null) {
            val net = cm.activeNetwork
            val caps = if (net != null) cm.getNetworkCapabilities(net) else null
            if (caps != null) {
                networkType = when {
                    caps.hasTransport(NetworkCapabilities.TRANSPORT_WIFI) -> "wifi"
                    caps.hasTransport(NetworkCapabilities.TRANSPORT_CELLULAR) -> "mobile"
                    caps.hasTransport(NetworkCapabilities.TRANSPORT_ETHERNET) -> "ethernet"
                    else -> "other"
                }
            }
        }

        val ignoringOpt = if (pm != null && Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) {
            pm.isIgnoringBatteryOptimizations(appCtx.packageName)
        } else {
            true
        }
        val powerSave = pm?.isPowerSaveMode ?: false
        val deviceIdle = if (pm != null && Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) {
            pm.isDeviceIdleMode
        } else {
            false
        }

        val standbyBucket = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
            val usm = appCtx.getSystemService(Context.USAGE_STATS_SERVICE) as? UsageStatsManager
            when (usm?.appStandbyBucket) {
                UsageStatsManager.STANDBY_BUCKET_ACTIVE -> "active"
                UsageStatsManager.STANDBY_BUCKET_WORKING_SET -> "working_set"
                UsageStatsManager.STANDBY_BUCKET_FREQUENT -> "frequent"
                UsageStatsManager.STANDBY_BUCKET_RARE -> "rare"
                UsageStatsManager.STANDBY_BUCKET_RESTRICTED -> "restricted"
                5 -> "exempted"
                else -> "unknown"
            }
        } else {
            "n/a"
        }

        val socInfo = readChipsetInfo(appCtx)

        return mapOf(
            "recordedAt" to System.currentTimeMillis(),
            "bootElapsedMs" to bootElapsedMs,
            "procCpuMs" to procCpuMs,
            "uidRxBytes" to uidRx,
            "uidTxBytes" to uidTx,
            "pssKb" to pssKb,
            "batteryPct" to batteryPct,
            "chargeCounterUah" to chargeCounterUah,
            "currentNowUa" to currentNowUa,
            "inferredCapacityMah" to inferredCapacityMah,
            "isCharging" to isCharging,
            "temperatureC" to (tempTenths / 10.0),
            "voltageMv" to voltageMv,
            "ignoringBatteryOpt" to ignoringOpt,
            "powerSaveMode" to powerSave,
            "deviceIdleMode" to deviceIdle,
            "standbyBucket" to standbyBucket,
            "networkType" to networkType,
            "chipsetName" to socInfo["chipsetName"],
            "chipsetManufacturer" to socInfo["chipsetManufacturer"],
            "chipsetModel" to socInfo["chipsetModel"],
            "boardPlatform" to socInfo["boardPlatform"],
            "deviceModel" to socInfo["deviceModel"],
            "cpuCores" to socInfo["cpuCores"],
            "abi" to socInfo["abi"],
            "totalRamMb" to socInfo["totalRamMb"],
        )
    }

    private fun cleanValue(raw: String?): String? {
        val v = raw?.trim() ?: return null
        if (v.isEmpty() || v.equals("unknown", ignoreCase = true)) return null
        return v
    }

    private fun readCpuInfoHardware(): String? {
        return try {
            File("/proc/cpuinfo").useLines { lines ->
                lines.firstOrNull {
                    it.startsWith("Hardware", ignoreCase = true) ||
                        it.startsWith("model name", ignoreCase = true)
                }?.substringAfter(':')?.trim()?.let(::cleanValue)
            }
        } catch (_: Throwable) {
            null
        }
    }

    private fun readChipsetInfo(context: Context): Map<String, Any?> {
        val rawSocManuf = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
            cleanValue(Build.SOC_MANUFACTURER)
        } else {
            null
        }
        val rawSocModel = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
            cleanValue(Build.SOC_MODEL)
        } else {
            null
        }
        val hardware = cleanValue(Build.HARDWARE)
        val board = cleanValue(Build.BOARD)
        val cpuInfoHw = readCpuInfoHardware()

        val chipsetModel = rawSocModel ?: hardware ?: cpuInfoHw ?: board
        val chipsetManufacturer = rawSocManuf ?: inferManufacturer(chipsetModel)
        val friendlyName = resolveChipsetName(
            manufacturer = chipsetManufacturer,
            model = chipsetModel,
            hardware = hardware,
            cpuInfoHw = cpuInfoHw,
        )

        val am = context.getSystemService(Context.ACTIVITY_SERVICE) as? ActivityManager
        val memInfo = ActivityManager.MemoryInfo()
        val totalRamMb = if (am != null) {
            am.getMemoryInfo(memInfo)
            (memInfo.totalMem / (1024L * 1024L)).toInt()
        } else {
            0
        }

        val manu = Build.MANUFACTURER.orEmpty().trim()
        val devModel = Build.MODEL.orEmpty().trim()
        val fullDeviceModel = if (manu.isNotEmpty() &&
            !devModel.lowercase(Locale.ROOT).startsWith(manu.lowercase(Locale.ROOT))
        ) {
            "$manu $devModel"
        } else {
            devModel.ifEmpty { "Android" }
        }

        return mapOf(
            "chipsetName" to friendlyName,
            "chipsetManufacturer" to (chipsetManufacturer ?: "-"),
            "chipsetModel" to (chipsetModel ?: "-"),
            "boardPlatform" to (board ?: hardware ?: "-"),
            "deviceModel" to fullDeviceModel,
            "cpuCores" to Runtime.getRuntime().availableProcessors(),
            "abi" to (Build.SUPPORTED_ABIS.firstOrNull() ?: "-"),
            "totalRamMb" to totalRamMb,
            "androidSdkInt" to Build.VERSION.SDK_INT,
        )
    }

    private fun inferManufacturer(model: String?): String? {
        val up = model?.uppercase(Locale.ROOT) ?: return null
        return when {
            up.startsWith("MT") || up.contains("MEDIATEK") || up.contains("DIMENSITY") || up.contains("HELIO") ->
                "MediaTek"
            up.startsWith("SM") || up.startsWith("SDM") || up.startsWith("MSM") || up.startsWith("QCM") || up.contains("QUALCOMM") || up.contains("SNAPDRAGON") ->
                "Qualcomm"
            up.startsWith("S5E") || up.startsWith("EXYNOS") ->
                "Samsung"
            up.startsWith("GS") || up.contains("TENSOR") ->
                "Google"
            up.startsWith("UMS") || up.startsWith("SC") || up.contains("UNISOC") ->
                "Unisoc"
            up.startsWith("KIRIN") || up.startsWith("HI") ->
                "HiSilicon"
            else -> null
        }
    }

    private fun resolveChipsetName(
        manufacturer: String?,
        model: String?,
        hardware: String?,
        cpuInfoHw: String?,
    ): String {
        val code = (model ?: hardware ?: cpuInfoHw ?: "").uppercase(Locale.ROOT)
        val known: String? = knownSocMap.entries.firstOrNull { (k, _) ->
            code.contains(k)
        }?.value
        if (known != null) {
            return if (model != null && !known.contains(model, ignoreCase = true)) {
                "$known ($model)"
            } else {
                known
            }
        }
        val manuClean = manufacturer?.trim()?.let {
            if (it.equals("QTI", ignoreCase = true)) "Qualcomm" else it
        }
        return listOfNotNull(manuClean, model ?: hardware ?: cpuInfoHw)
            .distinctBy { it.lowercase(Locale.ROOT) }
            .joinToString(" ")
            .ifBlank { "Tidak diketahui" }
    }

    private val knownSocMap = linkedMapOf(
        // MediaTek Dimensity & Helio
        "MT6991" to "MediaTek Dimensity 9400",
        "MT6989" to "MediaTek Dimensity 9300",
        "MT6985" to "MediaTek Dimensity 9200",
        "MT6983" to "MediaTek Dimensity 9000",
        "MT6897" to "MediaTek Dimensity 8300",
        "MT6895" to "MediaTek Dimensity 8100/8200",
        "MT6893" to "MediaTek Dimensity 1200/8050",
        "MT6889" to "MediaTek Dimensity 1000+",
        "MT6886" to "MediaTek Dimensity 7200",
        "MT6885" to "MediaTek Dimensity 1000",
        "MT6878" to "MediaTek Dimensity 7300",
        "MT6879" to "MediaTek Dimensity 7030",
        "MT6877" to "MediaTek Dimensity 900/1080/7050",
        "MT6873" to "MediaTek Dimensity 800",
        "MT6855" to "MediaTek Dimensity 930/7020",
        "MT6853" to "MediaTek Dimensity 720",
        "MT6835" to "MediaTek Dimensity 6100+/6300",
        "MT6833" to "MediaTek Dimensity 700/6020",
        "MT6789" to "MediaTek Helio G99",
        "MT6785" to "MediaTek Helio G90T/G95",
        "MT6781" to "MediaTek Helio G96",
        "MT6769" to "MediaTek Helio G70/G85/G88",
        "MT6768" to "MediaTek Helio G80/G85",
        "MT6765" to "MediaTek Helio P35/G35",
        // Qualcomm Snapdragon
        "SM8750" to "Qualcomm Snapdragon 8 Elite",
        "SM8650" to "Qualcomm Snapdragon 8 Gen 3",
        "SM8635" to "Qualcomm Snapdragon 8s Gen 3",
        "SM8550" to "Qualcomm Snapdragon 8 Gen 2",
        "SM8475" to "Qualcomm Snapdragon 8+ Gen 1",
        "SM8450" to "Qualcomm Snapdragon 8 Gen 1",
        "SM8350" to "Qualcomm Snapdragon 888",
        "SM7675" to "Qualcomm Snapdragon 7+ Gen 3",
        "SM7550" to "Qualcomm Snapdragon 7 Gen 3",
        "SM7475" to "Qualcomm Snapdragon 7+ Gen 2",
        "SM7435" to "Qualcomm Snapdragon 7s Gen 2",
        "SM7325" to "Qualcomm Snapdragon 778G",
        "SM6450" to "Qualcomm Snapdragon 6 Gen 1",
        "SM6375" to "Qualcomm Snapdragon 695",
        "SM6225" to "Qualcomm Snapdragon 680/685",
        // Samsung Exynos
        "S5E9945" to "Samsung Exynos 2400",
        "S5E9925" to "Samsung Exynos 2200",
        "S5E8845" to "Samsung Exynos 1480",
        "S5E8835" to "Samsung Exynos 1380",
        "S5E8825" to "Samsung Exynos 1280",
        // Google Tensor
        "GS301" to "Google Tensor G3",
        "GS201" to "Google Tensor G2",
        "GS101" to "Google Tensor G1",
        // Unisoc
        "UMS9230" to "Unisoc Tiger T606/T612",
        "UMS512" to "Unisoc Tiger T618",
    )
}
