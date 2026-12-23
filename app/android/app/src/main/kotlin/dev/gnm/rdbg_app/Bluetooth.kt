package dev.gnm.rdbg_app

import android.annotation.SuppressLint
import android.bluetooth.BluetoothAdapter
import android.bluetooth.BluetoothDevice
import android.bluetooth.BluetoothManager
import android.bluetooth.le.ScanCallback
import android.bluetooth.le.ScanFilter
import android.bluetooth.le.ScanResult
import android.bluetooth.le.ScanSettings
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.location.LocationManager
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.os.ParcelUuid
import android.os.SystemClock
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.util.UUID

/** UUIDs of ARCHITECTURE.md 6.1. */
object DeviceUuid {
    val service: UUID = of(1)
    val control: UUID = of(2)
    val dataIn: UUID = of(3)
    val dataOut: UUID = of(4)

    private fun of(number: Int) = UUID.fromString("7d1a000$number-5c3e-4b8a-9f21-64b7e0d5a310")
}

private const val NAME_PREFIX = "rdbg-"

/** Finds devices, manages their pairing, and holds the connection to one of them. */
@SuppressLint("MissingPermission") // Checked by ready().
class Bluetooth(private val context: Context, private val channel: MethodChannel) : MethodChannel.MethodCallHandler {
    private class Seen(val device: BluetoothDevice, val name: String?, val signal: Int, val time: Long)

    private val main = Handler(Looper.getMainLooper())
    private val adapter: BluetoothAdapter? = context.getSystemService(BluetoothManager::class.java)?.adapter
    private val seen = LinkedHashMap<String, Seen>()
    private var scan: ScanCallback? = null
    private var link: GattLink? = null

    init {
        val changes = object : BroadcastReceiver() {
            override fun onReceive(context: Context, intent: Intent) {
                if (adapter?.isEnabled == true) return
                if (scan != null) scanFailed(OFF)
                link?.end("Bluetooth was turned off.")
            }
        }
        context.registerForBluetooth(changes, BluetoothAdapter.ACTION_STATE_CHANGED)
    }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "startScan" -> ready(result) { startScan(result) }
            "stopScan" -> {
                stopScan()
                result.success(null)
            }
            "connect" -> ready(result) {
                connect(call.argument<Int>("link")!!, call.argument<String>("address")!!, result)
            }
            "forget" -> ready(result) { forget(call.arguments as String, result) }
            "writeControl" -> current(call, result)?.writeControl(call.argument<ByteArray>("bytes")!!, answer(result))
            "writeData" -> current(call, result)?.writeData(call.argument<ByteArray>("bytes")!!, answer(result))
            "startData" -> current(call, result)?.startData(answer(result))
            "disconnect" -> {
                link?.takeIf { it.id == call.argument<Int>("link") }?.disconnect()
                result.success(null)
            }
            else -> result.notImplemented()
        }
    }

    private fun current(call: MethodCall, result: MethodChannel.Result): GattLink? {
        val current = link?.takeIf { it.id == call.argument<Int>("link") }
        if (current == null) result.error("link", "The connection is closed.", null)
        return current
    }

    private fun answer(result: MethodChannel.Result): (String?) -> Unit = { problem ->
        if (problem == null) result.success(null) else result.error("link", problem, null)
    }

    /** Run [action] once the permissions are there and Bluetooth is on. */
    private fun ready(result: MethodChannel.Result, action: () -> Unit) {
        if (adapter == null) return result.error("link", "This device has no Bluetooth.", null)
        Host.request(context, Host.bluetoothPermissions) { granted ->
            when {
                !granted -> result.error("permission", NOT_ALLOWED, null)
                !adapter.isEnabled -> result.error("link", OFF, null)
                else -> action()
            }
        }
    }

    private fun startScan(result: MethodChannel.Result) {
        if (Build.VERSION.SDK_INT in Build.VERSION_CODES.P..Build.VERSION_CODES.R &&
            !context.getSystemService(LocationManager::class.java).isLocationEnabled
        ) {
            return result.error("link", "Turn on location: this version of Android finds no Bluetooth devices without it.", null)
        }
        stopScan()
        seen.clear()
        val callback = object : ScanCallback() {
            override fun onScanResult(callbackType: Int, found: ScanResult) {
                seen[found.device.address] =
                    Seen(found.device, found.scanRecord?.deviceName, found.rssi, SystemClock.elapsedRealtime())
            }

            override fun onScanFailed(code: Int) {
                scanFailed(
                    if (code == SCAN_FAILED_SCANNING_TOO_FREQUENTLY) {
                        "Android allows only a few scans in a row. Wait half a minute and scan again."
                    } else {
                        "Android could not start the scan (error $code). Turn Bluetooth off and on again."
                    },
                )
            }
        }
        val filter = ScanFilter.Builder().setServiceUuid(ParcelUuid(DeviceUuid.service)).build()
        val settings = ScanSettings.Builder().setScanMode(ScanSettings.SCAN_MODE_LOW_LATENCY).build()
        val scanner = adapter!!.bluetoothLeScanner ?: return result.error("link", OFF, null)
        scan = callback
        scanner.startScan(listOf(filter), settings, callback)
        result.success(null)
        report()
    }

    private fun stopScan() {
        main.removeCallbacks(reportAgain)
        scan?.let { if (adapter?.isEnabled == true) adapter.bluetoothLeScanner?.stopScan(it) }
        scan = null
    }

    private fun scanFailed(problem: String) {
        stopScan()
        channel.invokeMethod("scanFailed", problem)
    }

    private val reportAgain = Runnable { report() }

    /** The devices in range and the paired ones, once a second. */
    private fun report() {
        val now = SystemClock.elapsedRealtime()
        seen.values.removeAll { now - it.time > FORGET_AFTER_MS }
        val inRange = seen.values.map {
            describe(it.device, it.name ?: it.device.name ?: it.device.address, it.signal)
        }
        val paired = adapter!!.bondedDevices.orEmpty()
            .filter { it.address !in seen && it.name?.startsWith(NAME_PREFIX) == true }
            .map { describe(it, it.name, null) }
        channel.invokeMethod("found", inRange + paired)
        main.postDelayed(reportAgain, 1000)
    }

    private fun describe(device: BluetoothDevice, name: String, signal: Int?) = mapOf(
        "address" to device.address,
        "name" to name,
        "signal" to signal,
        "paired" to (device.bondState == BluetoothDevice.BOND_BONDED),
    )

    /** The scanned one knows its address type, which the address alone does not tell. */
    private fun device(address: String): BluetoothDevice =
        seen[address]?.device
            ?: adapter!!.bondedDevices.orEmpty().firstOrNull { it.address == address }
            ?: adapter!!.getRemoteDevice(address)

    private fun connect(id: Int, address: String, result: MethodChannel.Result) {
        // Scanning takes radio time from the connection.
        stopScan()
        link?.end("Another connection was opened.")
        val opened = GattLink(context, device(address), id, object : GattLink.Listener {
            override fun ready(payload: Int) = result.success(payload)
            override fun refused(problem: String) {
                link = null
                result.error("link", problem, null)
            }
            override fun control(bytes: ByteArray) =
                channel.invokeMethod("control", mapOf("link" to id, "bytes" to bytes))
            override fun data(bytes: ByteArray) =
                channel.invokeMethod("data", mapOf("link" to id, "bytes" to bytes))
            override fun closed() {
                link = null
                channel.invokeMethod("closed", mapOf("link" to id))
            }
        })
        link = opened
        opened.connect()
    }

    private fun forget(address: String, result: MethodChannel.Result) {
        val removed = try {
            // Not part of the public API, but there is no other way in an app.
            BluetoothDevice::class.java.getMethod("removeBond").invoke(device(address)) as Boolean
        } catch (_: ReflectiveOperationException) {
            false
        }
        if (removed) {
            result.success(null)
        } else {
            result.error("link", "Android did not remove the pairing. Remove it in the Bluetooth settings of the phone.", null)
        }
    }

    private companion object {
        const val FORGET_AFTER_MS = 20_000
        const val OFF = "Bluetooth is turned off. Turn it on and try again."
        val NOT_ALLOWED = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
            "rdbg may not use Bluetooth. Allow the permission \"Nearby devices\"."
        } else {
            "rdbg may not scan for Bluetooth devices. This version of Android asks for the location " +
                "permission for that; rdbg does not use your location."
        }
    }
}

/**
 * Bluetooth's broadcasts do not count as coming from the system, so the receiver
 * must be exported. Only the system may send these actions.
 */
fun Context.registerForBluetooth(receiver: BroadcastReceiver, action: String) {
    if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
        registerReceiver(receiver, IntentFilter(action), Context.RECEIVER_EXPORTED)
    } else {
        @SuppressLint("UnspecifiedRegisterReceiverFlag")
        registerReceiver(receiver, IntentFilter(action))
    }
}
