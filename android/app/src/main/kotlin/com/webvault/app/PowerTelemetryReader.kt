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
        if (v.isEmpty() ||
            v.equals("unknown", ignoreCase = true) ||
            v.equals("default", ignoreCase = true) ||
            v.equals("none", ignoreCase = true) ||
            v.equals("null", ignoreCase = true) ||
            v.equals("n/a", ignoreCase = true)
        ) {
            return null
        }
        return v
    }

    private fun readSystemProp(key: String): String? {
        return try {
            val clazz = Class.forName("android.os.SystemProperties")
            val method = clazz.getMethod("get", String::class.java, String::class.java)
            cleanValue(method.invoke(null, key, "") as? String)
        } catch (_: Throwable) {
            null
        }
    }

    private fun readCpuInfoHardware(): String? {
        return try {
            var hardwareVal: String? = null
            var modelNameVal: String? = null
            File("/proc/cpuinfo").useLines { lines ->
                for (line in lines) {
                    if (line.startsWith("Hardware", ignoreCase = true)) {
                        val parsed = cleanValue(line.substringAfter(':', ""))
                        if (parsed != null) {
                            hardwareVal = parsed
                            break
                        }
                    } else if (modelNameVal == null &&
                        line.startsWith("model name", ignoreCase = true)
                    ) {
                        val parsed = cleanValue(line.substringAfter(':', ""))
                        if (parsed != null &&
                            !parsed.startsWith("ARMv", ignoreCase = true) &&
                            !parsed.startsWith("AArch64", ignoreCase = true)
                        ) {
                            modelNameVal = parsed
                        }
                    }
                }
            }
            hardwareVal ?: modelNameVal
        } catch (_: Throwable) {
            null
        }
    }

    private fun readTotalCpuCores(): Int {
        val sysPossible = try {
            val raw = File("/sys/devices/system/cpu/possible").readText().trim()
            if (raw.isEmpty()) {
                null
            } else {
                var total = 0
                for (part in raw.split(',')) {
                    val token = part.trim()
                    if (token.isEmpty()) continue
                    val dash = token.indexOf('-')
                    if (dash > 0) {
                        val start = token.substring(0, dash).trim().toIntOrNull()
                        val end = token.substring(dash + 1).trim().toIntOrNull()
                        if (start != null && end != null && end >= start) {
                            total += (end - start + 1)
                        }
                    } else if (token.toIntOrNull() != null) {
                        total += 1
                    }
                }
                if (total > 0) total else null
            }
        } catch (_: Throwable) {
            null
        }
        val runtimeCores = try {
            Runtime.getRuntime().availableProcessors()
        } catch (_: Throwable) {
            0
        }
        return maxOf(sysPossible ?: 0, runtimeCores, 1)
    }

    private fun readTotalRamMb(context: Context): Int {
        val fromAm = try {
            val am = context.getSystemService(Context.ACTIVITY_SERVICE) as? ActivityManager
            if (am != null) {
                val memInfo = ActivityManager.MemoryInfo()
                am.getMemoryInfo(memInfo)
                (memInfo.totalMem / (1024L * 1024L)).toInt()
            } else {
                0
            }
        } catch (_: Throwable) {
            0
        }
        if (fromAm > 0) return fromAm

        return try {
            File("/proc/meminfo").useLines { lines ->
                val memTotalLine = lines.firstOrNull {
                    it.startsWith("MemTotal:", ignoreCase = true)
                } ?: return@useLines 0
                val kb = Regex("""(\d+)""").find(memTotalLine)?.groupValues?.get(1)?.toLongOrNull()
                    ?: return@useLines 0
                (kb / 1024L).toInt().coerceAtLeast(0)
            }
        } catch (_: Throwable) {
            0
        }
    }

    private fun readChipsetInfo(context: Context): Map<String, Any?> {
        val rawSocManuf = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
            cleanValue(Build.SOC_MANUFACTURER)
        } else {
            null
        } ?: readSystemProp("ro.soc.manufacturer")
        val rawSocModel = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
            cleanValue(Build.SOC_MODEL)
        } else {
            null
        } ?: readSystemProp("ro.soc.model")
            ?: readSystemProp("ro.hardware.chipname")
            ?: readSystemProp("ro.mediatek.platform")
            ?: readSystemProp("ro.chipname")
        val boardPlatform = readSystemProp("ro.board.platform")
            ?: cleanValue(Build.BOARD)
            ?: readSystemProp("ro.product.board")
        val hardware = cleanValue(Build.HARDWARE)
        val cpuInfoHw = readCpuInfoHardware()

        val chipsetModel = rawSocModel ?: boardPlatform ?: cpuInfoHw ?: hardware
        val chipsetManufacturer = rawSocManuf
            ?: inferManufacturer(chipsetModel)
            ?: inferManufacturer(boardPlatform)
            ?: inferManufacturer(cpuInfoHw)
            ?: inferManufacturer(hardware)
        val friendlyName = resolveChipsetName(
            manufacturer = chipsetManufacturer,
            model = chipsetModel,
            boardPlatform = boardPlatform,
            hardware = hardware,
            cpuInfoHw = cpuInfoHw,
        )

        val totalRamMb = readTotalRamMb(context)
        val cpuCores = readTotalCpuCores()
        val abi = try {
            Build.SUPPORTED_ABIS?.firstOrNull()?.let(::cleanValue)
                ?: @Suppress("DEPRECATION") cleanValue(Build.CPU_ABI)
                ?: "-"
        } catch (_: Throwable) {
            "-"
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
            "boardPlatform" to (boardPlatform ?: hardware ?: "-"),
            "deviceModel" to fullDeviceModel,
            "cpuCores" to cpuCores,
            "abi" to abi,
            "totalRamMb" to totalRamMb,
            "androidSdkInt" to Build.VERSION.SDK_INT,
        )
    }

    private fun inferManufacturer(model: String?): String? {
        val up = model?.uppercase(Locale.ROOT) ?: return null
        return when {
            up.startsWith("MT") || up.contains("MEDIATEK") || up.contains("DIMENSITY") || up.contains("HELIO") ->
                "MediaTek"
            up.startsWith("SM") || up.startsWith("SDM") || up.startsWith("MSM") || up.startsWith("QCM") ||
                up.contains("QUALCOMM") || up.contains("SNAPDRAGON") || up == "QCOM" ||
                up == "KALAMA" || up == "PINEAPPLE" || up == "SUN" || up == "TARO" || up == "LAHAINA" ||
                up == "CROW" || up == "CLIFFS" || up == "GARNET" || up == "BENGAL" || up == "HOLI" ->
                "Qualcomm"
            up.startsWith("S5E") || up.contains("EXYNOS") || up.startsWith("ERD") ->
                "Samsung"
            up.startsWith("GS") || up.contains("TENSOR") || up == "ZUMA" || up == "ZUMAPRO" || up == "LAGUNA" ->
                "Google"
            up.startsWith("UMS") || up.startsWith("SC") || up.contains("UNISOC") || up.contains("SPREADTRUM") ->
                "Unisoc"
            up.startsWith("KIRIN") || up.startsWith("HI3") || up.startsWith("HI6") ->
                "HiSilicon"
            else -> null
        }
    }

    private fun resolveChipsetName(
        manufacturer: String?,
        model: String?,
        boardPlatform: String?,
        hardware: String?,
        cpuInfoHw: String?,
    ): String {
        val candidates = listOfNotNull(model, boardPlatform, cpuInfoHw, hardware)
        var known: String? = null
        for (candidate in candidates) {
            val code = candidate.uppercase(Locale.ROOT)
            val match = knownSocMap.entries.firstOrNull { (k, _) ->
                code.contains(k)
            }?.value ?: knownBoardCodenameMap[code]
            if (match != null) {
                known = match
                break
            }
        }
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
        return listOfNotNull(manuClean, model ?: boardPlatform ?: hardware ?: cpuInfoHw)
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
        "MT6899" to "MediaTek Dimensity 8400/8450",
        "MT6897" to "MediaTek Dimensity 8300/8350",
        "MT6895" to "MediaTek Dimensity 8100/8200",
        "MT6893" to "MediaTek Dimensity 1200/8050",
        "MT6889" to "MediaTek Dimensity 1000+",
        "MT6886" to "MediaTek Dimensity 7200",
        "MT6885" to "MediaTek Dimensity 1000",
        "MT6878" to "MediaTek Dimensity 7300/7400",
        "MT6879" to "MediaTek Dimensity 7030",
        "MT6877" to "MediaTek Dimensity 900/1080/7050",
        "MT6873" to "MediaTek Dimensity 800",
        "MT6855" to "MediaTek Dimensity 930/7020",
        "MT6853" to "MediaTek Dimensity 720",
        "MT6835" to "MediaTek Dimensity 6100+/6300",
        "MT6833" to "MediaTek Dimensity 700/6020",
        "MT6789" to "MediaTek Helio G99/G100",
        "MT6785" to "MediaTek Helio G90T/G95",
        "MT6781" to "MediaTek Helio G96",
        "MT6769" to "MediaTek Helio G70/G85/G88",
        "MT6768" to "MediaTek Helio G80/G85",
        "MT6765" to "MediaTek Helio P35/G35",
        // Qualcomm Snapdragon
        "SM8850" to "Qualcomm Snapdragon 8 Elite Gen 2",
        "SM8750" to "Qualcomm Snapdragon 8 Elite",
        "SM8735" to "Qualcomm Snapdragon 8s Gen 4",
        "SM8650" to "Qualcomm Snapdragon 8 Gen 3",
        "SM8635" to "Qualcomm Snapdragon 8s Gen 3",
        "SM8550" to "Qualcomm Snapdragon 8 Gen 2",
        "SM8475" to "Qualcomm Snapdragon 8+ Gen 1",
        "SM8450" to "Qualcomm Snapdragon 8 Gen 1",
        "SM8350" to "Qualcomm Snapdragon 888",
        "SM7750" to "Qualcomm Snapdragon 7 Gen 4",
        "SM7675" to "Qualcomm Snapdragon 7+ Gen 3",
        "SM7635" to "Qualcomm Snapdragon 7s Gen 3",
        "SM7550" to "Qualcomm Snapdragon 7 Gen 3",
        "SM7475" to "Qualcomm Snapdragon 7+ Gen 2",
        "SM7435" to "Qualcomm Snapdragon 7s Gen 2",
        "SM7325" to "Qualcomm Snapdragon 778G",
        "SM6475" to "Qualcomm Snapdragon 6 Gen 3",
        "SM6450" to "Qualcomm Snapdragon 6 Gen 1",
        "SM6375" to "Qualcomm Snapdragon 695",
        "SM6225" to "Qualcomm Snapdragon 680/685",
        "SM4635" to "Qualcomm Snapdragon 4s Gen 2",
        "SM4450" to "Qualcomm Snapdragon 4 Gen 2",
        "SM4375" to "Qualcomm Snapdragon 4 Gen 1",
        // Samsung Exynos
        "S5E9955" to "Samsung Exynos 2500",
        "S5E9945" to "Samsung Exynos 2400",
        "S5E9925" to "Samsung Exynos 2200",
        "S5E8855" to "Samsung Exynos 1580",
        "S5E8845" to "Samsung Exynos 1480",
        "S5E8835" to "Samsung Exynos 1380",
        "S5E8825" to "Samsung Exynos 1280",
        // Google Tensor
        "GS501" to "Google Tensor G5",
        "GS401" to "Google Tensor G4",
        "GS301" to "Google Tensor G3",
        "GS201" to "Google Tensor G2",
        "GS101" to "Google Tensor G1",
        // Unisoc
        "UMS9620" to "Unisoc Tiger T760/T820",
        "UMS9230" to "Unisoc Tiger T606/T612/T616",
        "UMS512" to "Unisoc Tiger T618",
        // HiSilicon Kirin
        "KIRIN 9020" to "HiSilicon Kirin 9020",
        "KIRIN 9010" to "HiSilicon Kirin 9010",
        "KIRIN 9000S" to "HiSilicon Kirin 9000S",
        "HI3690" to "HiSilicon Kirin 990",
    )

    // Codename board platform dicocokkan persis (exact match) agar kata pendek
    // seperti "SUN" tidak pernah salah cocok dengan substring "SAMSUNG".
    private val knownBoardCodenameMap = mapOf(
        "SUN" to "Qualcomm Snapdragon 8 Elite",
        "PINEAPPLE" to "Qualcomm Snapdragon 8 Gen 3",
        "CLIFFS" to "Qualcomm Snapdragon 8s Gen 3",
        "KALAMA" to "Qualcomm Snapdragon 8 Gen 2",
        "TARO" to "Qualcomm Snapdragon 8 Gen 1",
        "LAHAINA" to "Qualcomm Snapdragon 888",
        "CROW" to "Qualcomm Snapdragon 7 Gen 3",
        "GARNET" to "Qualcomm Snapdragon 7s Gen 2",
        "HOLI" to "Qualcomm Snapdragon 695",
        "BENGAL" to "Qualcomm Snapdragon 680/685",
        "LAGUNA" to "Google Tensor G5",
        "ZUMAPRO" to "Google Tensor G4",
        "ZUMA" to "Google Tensor G3",
    )
}
