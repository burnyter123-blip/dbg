package dev.gnm.rdbg_app

import android.annotation.SuppressLint
import android.app.UiModeManager
import android.content.ActivityNotFoundException
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.net.Uri
import android.os.Build
import android.provider.Settings
import android.system.Os
import android.view.WindowManager
import android.view.accessibility.AccessibilityManager
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel

/**
 * The one Flutter engine of the process, and what it needs from an activity.
 *
 * The engine outlives the activity: Android may destroy that while the operator
 * uses another app, and the connection must not end with it.
 */
@SuppressLint("StaticFieldLeak") // Holds the application context only.
object Host {
    var activity: MainActivity? = null

    private var engine: FlutterEngine? = null
    private var platform: MethodChannel? = null
    private val questions = mutableMapOf<Int, (Intent?) -> Unit>()
    private var nextQuestion = 1

    fun engine(context: Context): FlutterEngine = engine ?: create(context.applicationContext)

    private fun create(context: Context): FlutterEngine {
        if (BuildConfig.SIMULATOR) {
            // The simulated device runs its agent in this process.
            Os.setenv("HOME", context.filesDir.path, true)
            Os.setenv("TMPDIR", context.cacheDir.path, true)
        }
        val created = FlutterEngine(context)
        val messenger = created.dartExecutor.binaryMessenger
        val documents = Documents(context)
        platform = MethodChannel(messenger, "dev.gnm.rdbg/platform").apply {
            setMethodCallHandler { call, result ->
                if (!documents.handle(call, result)) handle(context, call, result)
            }
        }
        MethodChannel(messenger, "dev.gnm.rdbg/display").setMethodCallHandler { call, result ->
            if (call.method == "highContrast") result.success(wantsHighContrast(context)) else result.notImplemented()
        }
        val bluetooth = MethodChannel(messenger, "dev.gnm.rdbg/bluetooth")
        bluetooth.setMethodCallHandler(Bluetooth(context, bluetooth))
        engine = created
        return created
    }

    private fun handle(context: Context, call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "connectionStarted" -> ConnectionService.start(context, call.arguments as String) {
                result.success(it)
            }
            "connectionEnded" -> {
                ConnectionService.stop(context)
                result.success(null)
            }
            "openAppSettings" -> {
                val app = Uri.fromParts("package", context.packageName, null)
                val intent = Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS, app)
                context.startActivity(intent.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK))
                result.success(null)
            }
            "setSecret" -> {
                val secure = WindowManager.LayoutParams.FLAG_SECURE
                activity?.window?.setFlags(if (call.arguments as Boolean) secure else 0, secure)
                result.success(null)
            }
            "openUrl" -> {
                val intent = Intent(Intent.ACTION_VIEW, Uri.parse(call.arguments as String))
                try {
                    context.startActivity(intent.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK))
                    result.success(null)
                } catch (error: ActivityNotFoundException) {
                    result.error("no_browser", "No app can open this link.", null)
                }
            }
            else -> result.notImplemented()
        }
    }

    /** Whether the system is set to high contrast, or to outlined text. Flutter does not pass that on. */
    private fun wantsHighContrast(context: Context): Boolean {
        val contrast = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.UPSIDE_DOWN_CAKE) {
            context.getSystemService(UiModeManager::class.java).contrast
        } else {
            0f
        }
        val hasOutlinedText = Build.VERSION.SDK_INT >= Build.VERSION_CODES.BAKLAVA &&
            context.getSystemService(AccessibilityManager::class.java).isHighContrastTextEnabled
        return contrast >= 1f || hasOutlinedText
    }

    /** The operator ended the connection outside the app's window. */
    fun requestDisconnect() {
        platform?.invokeMethod("disconnect", null)
    }

    fun isGranted(context: Context, permission: String) =
        context.checkSelfPermission(permission) == PackageManager.PERMISSION_GRANTED

    /** Ask for what is missing of [permissions]. [done] gets whether all are granted now. */
    fun request(context: Context, permissions: List<String>, done: (Boolean) -> Unit) {
        val missing = permissions.filterNot { isGranted(context, it) }
        val activity = activity
        if (missing.isEmpty() || activity == null) return done(missing.isEmpty())
        val code = question { done(permissions.all { isGranted(context, it) }) }
        activity.requestPermissions(missing.toTypedArray(), code)
    }

    /** Open another app's screen. [done] gets its result, or null when it was cancelled. */
    fun open(intent: Intent, done: (Intent?) -> Unit) {
        val activity = activity ?: return done(null)
        val code = question(done)
        try {
            activity.startActivityForResult(intent, code)
        } catch (_: ActivityNotFoundException) {
            answered(code, null)
        }
    }

    private fun question(done: (Intent?) -> Unit): Int {
        val code = nextQuestion
        nextQuestion = nextQuestion % 0xffff + 1
        questions[code] = done
        return code
    }

    fun answered(code: Int, data: Intent?) {
        questions.remove(code)?.invoke(data)
    }

    val bluetoothPermissions: List<String> =
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
            listOf(android.Manifest.permission.BLUETOOTH_SCAN, android.Manifest.permission.BLUETOOTH_CONNECT)
        } else {
            listOf(android.Manifest.permission.ACCESS_FINE_LOCATION)
        }
}
