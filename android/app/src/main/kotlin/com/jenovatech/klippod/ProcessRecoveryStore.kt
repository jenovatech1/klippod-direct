package com.jenovatech.klippod

import android.app.ActivityManager
import android.app.ApplicationExitInfo
import android.content.Context
import android.os.Build
import android.os.Process
import android.os.SystemClock
import android.util.Log
import java.util.UUID

/** Local, bounded breadcrumbs; never stores media paths, transcript text or keys. */
class ProcessRecoveryStore(context: Context) {
    private val appContext = context.applicationContext
    private val preferences by lazy {
        appContext.getSharedPreferences("process_recovery_v1", Context.MODE_PRIVATE)
    }
    private val sessions by lazy {
        appContext.getSharedPreferences("process_recovery_session_v1", Context.MODE_PRIVATE)
    }

    init {
        safely(Unit) { rememberProcessSession() }
    }

    @Synchronized
    fun beginOperation(arguments: Map<*, *>?): Boolean = safely(false) {
        val id = boundedText(arguments?.get("id"), 160) ?: return@safely false
        val operation = boundedText(arguments?.get("operation"), 80) ?: return@safely false
        val phase = boundedText(arguments?.get("phase"), 160) ?: operation
        val now = System.currentTimeMillis()
        val requestedStart = (arguments?.get("startedAtMillis") as? Number)?.toLong()
        val startedAt = requestedStart?.takeIf {
            it >= processStartedAtMillis - CLOCK_TOLERANCE_MILLIS && it <= now
        } ?: now
        preferences.edit()
            .putString("id", id)
            .putString("sessionId", processSessionId)
            .putString("processName", appContext.packageName)
            .putInt("pid", Process.myPid())
            .putLong("processStartedAtMillis", processStartedAtMillis)
            .putLong("startedAtMillis", startedAt)
            .putLong("updatedAtMillis", now)
            .putString("operation", operation)
            .putString("phase", phase)
            .putBoolean("autofocus", arguments?.get("autofocus") == true)
            .putBoolean("subtitles", arguments?.get("subtitles") == true)
            .commit()
    }

    @Synchronized
    fun updatePhase(arguments: Map<*, *>?): Boolean = safely(false) {
        val id = boundedText(arguments?.get("id"), 160) ?: return@safely false
        val phase = boundedText(arguments?.get("phase"), 160) ?: return@safely false
        if (!isCurrentOperation(id)) return@safely false
        preferences.edit()
            .putString("phase", phase)
            .putLong("updatedAtMillis", System.currentTimeMillis())
            .commit()
    }

    @Synchronized
    fun finishOperation(arguments: Map<*, *>?): Boolean = safely(false) {
        val id = boundedText(arguments?.get("id"), 160) ?: return@safely false
        if (!isCurrentOperation(id)) return@safely false
        preferences.edit().clear().commit()
    }

    /**
     * Called on launch, before starting work. A live process marker is never
     * consumed, including after Android recreates its Activity/Flutter engine.
     */
    @Synchronized
    fun consumeRecoveryNotice(): Map<String, Any?>? = safely(null) {
        val markerId = preferences.getString("id", null)
        if (preferences.getString("sessionId", null) == processSessionId) {
            return@safely null
        }
        val previousId = sessions.getString("previousId", null)
        val id = markerId ?: previousId ?: return@safely null
        val tracked = markerId != null
        val pid = if (tracked) preferences.getInt("pid", -1) else sessions.getInt("previousPid", -1)
        val startedAt = if (tracked) preferences.getLong("startedAtMillis", 0L)
            else sessions.getLong("previousStartedAtMillis", 0L)
        val updatedAt = if (tracked) preferences.getLong("updatedAtMillis", startedAt) else startedAt
        if (pid <= 0 || startedAt <= 0L) {
            preferences.edit().clear().commit()
            clearPreviousSession()
            return@safely null
        }

        val notice = mutableMapOf<String, Any?>(
            "interrupted" to true,
            "id" to id,
            "operation" to if (tracked) preferences.getString("operation", "Memproses video") else "Menjalankan Klippod",
            "phase" to if (tracked) preferences.getString("phase", "Menyiapkan video") else "Menjalankan aplikasi",
            "autofocus" to (tracked && preferences.getBoolean("autofocus", false)),
            "subtitles" to (tracked && preferences.getBoolean("subtitles", false)),
            "operationTracked" to tracked,
            "pid" to pid,
            "startedAtMillis" to startedAt,
            "updatedAtMillis" to updatedAt,
            "reason" to "unknown",
        )
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
            // Query may be unavailable on an OEM build. Still report an
            // interrupted operation, without inventing a crash/RAM diagnosis.
            safely(Unit) {
                val manager = appContext.getSystemService(Context.ACTIVITY_SERVICE) as ActivityManager
                val processName = if (tracked) preferences.getString("processName", appContext.packageName)
                    else sessions.getString("previousProcessName", appContext.packageName)
                val exit = manager.getHistoricalProcessExitReasons(appContext.packageName, pid, 8)
                    .filter {
                        it.pid == pid && it.processName == processName &&
                            it.timestamp >= startedAt &&
                            it.timestamp <= processStartedAtMillis + CLOCK_TOLERANCE_MILLIS
                    }
                    .maxByOrNull { it.timestamp }
                if (exit != null) {
                    notice["reason"] = reasonName(exit.reason)
                    notice["reasonCode"] = exit.reason
                    notice["exitTimestampMillis"] = exit.timestamp
                    notice["importance"] = exit.importance
                    if (exit.reason == ApplicationExitInfo.REASON_SIGNALED) {
                        notice["signal"] = exit.status
                    }
                }
            }
        }
        // This preference file belongs only to recovery diagnostics. A notice
        // is delivered once; no project preferences or media are changed.
        if (!preferences.edit().clear().commit()) return@safely null
        if (!clearPreviousSession()) return@safely null
        // A marker proves work was unfinished, even on older Android versions.
        // Without one, only an abnormal system exit is evidence of a problem.
        if (!tracked && notice["reason"] !in abnormalReasons) return@safely null
        val importance = notice["importance"] as? Int
        if (!tracked && importance != null && importance > ActivityManager.RunningAppProcessInfo.IMPORTANCE_VISIBLE &&
            notice["reason"] in setOf("lowMemory", "signal")) {
            // Reclaiming an idle/background process is normal Android behavior.
            // Some OEMs expose a memory kill only as SIGKILL, rather than LMK.
            return@safely null
        }
        notice
    }

    private fun rememberProcessSession() {
        if (sessions.getString("currentId", null) == processSessionId) return
        val editor = sessions.edit()
        val previousId = sessions.getString("currentId", null)
        if (previousId != null) {
            editor.putString("previousId", previousId)
                .putInt("previousPid", sessions.getInt("currentPid", -1))
                .putLong("previousStartedAtMillis", sessions.getLong("currentStartedAtMillis", 0L))
                .putString("previousProcessName", sessions.getString("currentProcessName", appContext.packageName))
        }
        editor.putString("currentId", processSessionId)
            .putInt("currentPid", Process.myPid())
            .putLong("currentStartedAtMillis", processStartedAtMillis)
            .putString("currentProcessName", appContext.packageName)
            .commit()
    }

    private fun clearPreviousSession(): Boolean = sessions.edit()
        .remove("previousId")
        .remove("previousPid")
        .remove("previousStartedAtMillis")
        .remove("previousProcessName")
        .commit()

    private fun isCurrentOperation(id: String): Boolean =
        preferences.getString("id", null) == id &&
            preferences.getString("sessionId", null) == processSessionId

    private fun boundedText(value: Any?, maxLength: Int): String? =
        (value as? String)?.trim()?.takeIf { it.isNotEmpty() }?.take(maxLength)

    private inline fun <T> safely(defaultValue: T, block: () -> T): T = try {
        block()
    } catch (error: Throwable) {
        Log.w("KlippodRecovery", "Local recovery diagnostics unavailable", error)
        defaultValue
    }

    private fun reasonName(reason: Int): String = when (reason) {
        ApplicationExitInfo.REASON_LOW_MEMORY -> "lowMemory"
        ApplicationExitInfo.REASON_CRASH_NATIVE -> "nativeCrash"
        ApplicationExitInfo.REASON_CRASH -> "crash"
        ApplicationExitInfo.REASON_ANR -> "anr"
        ApplicationExitInfo.REASON_SIGNALED -> "signal"
        ApplicationExitInfo.REASON_USER_REQUESTED,
        ApplicationExitInfo.REASON_USER_STOPPED -> "userStopped"
        ApplicationExitInfo.REASON_PACKAGE_UPDATED,
        ApplicationExitInfo.REASON_PACKAGE_STATE_CHANGE -> "updated"
        ApplicationExitInfo.REASON_PERMISSION_CHANGE -> "permissionChanged"
        ApplicationExitInfo.REASON_EXCESSIVE_RESOURCE_USAGE -> "resourceLimit"
        ApplicationExitInfo.REASON_DEPENDENCY_DIED -> "dependencyDied"
        ApplicationExitInfo.REASON_EXIT_SELF -> "selfExit"
        ApplicationExitInfo.REASON_INITIALIZATION_FAILURE -> "initializationFailure"
        ApplicationExitInfo.REASON_OTHER -> "other"
        else -> "unknown"
    }

    companion object {
        private const val CLOCK_TOLERANCE_MILLIS = 5_000L
        private val abnormalReasons = setOf(
            "lowMemory", "nativeCrash", "crash", "anr", "signal",
            "resourceLimit", "dependencyDied", "initializationFailure"
        )
        private val processSessionId = UUID.randomUUID().toString()
        private val processStartedAtMillis = System.currentTimeMillis() -
            (SystemClock.elapsedRealtime() - Process.getStartElapsedRealtime())
    }
}
