package dev.gnm.rdbg_app

import android.app.PendingIntent
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.hardware.usb.UsbConstants
import android.hardware.usb.UsbDevice
import android.hardware.usb.UsbDeviceConnection
import android.hardware.usb.UsbEndpoint
import android.hardware.usb.UsbInterface
import android.hardware.usb.UsbManager
import android.os.Build
import android.os.Handler
import android.os.Looper
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.util.concurrent.ExecutorService
import java.util.concurrent.Executors

class Usb(private val context: Context, private val channel: MethodChannel) : MethodChannel.MethodCallHandler {
    private class Port(
        val session: Int,
        val connection: UsbDeviceConnection,
        val claimed: List<UsbInterface>,
        val input: UsbEndpoint,
        val output: UsbEndpoint,
        val control: UsbInterface?,
    ) {
        val writer: ExecutorService = Executors.newSingleThreadExecutor()

        @Volatile
        var isOpen = true
    }

    private val manager = context.getSystemService(UsbManager::class.java)
    private val main = Handler(Looper.getMainLooper())
    private var port: Port? = null
    private var wasAttached = false

    fun attached() {
        wasAttached = true
        channel.invokeMethod("attached", null)
    }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "list" -> result.success(
                manager.deviceList.values.filter { it.vendorId == VENDOR }
                    .map { mapOf("id" to it.deviceName, "product" to it.productId) },
            )
            "takeAttached" -> {
                result.success(wasAttached)
                wasAttached = false
            }
            "open" -> open(call.argument<String>("id")!!, call.argument<Int>("session")!!, result)
            "write" -> write(call.argument<Int>("session")!!, call.argument<ByteArray>("bytes")!!, result)
            "close" -> {
                close(call.argument<Int>("session")!!)
                result.success(null)
            }
            else -> result.notImplemented()
        }
    }

    private fun open(id: String, session: Int, result: MethodChannel.Result) {
        val device = manager.deviceList[id]
            ?: return result.error("gone", "The dongle is not plugged in any more.", null)
        allowed(device) { granted ->
            if (!granted) {
                result.error("permission", "rdbg may not use the dongle. Plug it in again and allow it.", null)
                return@allowed
            }
            try {
                port?.let { close(it.session) }
                port = connect(device, session)
                result.success(null)
            } catch (problem: IllegalStateException) {
                result.error("failed", problem.message, null)
            }
        }
    }

    private fun allowed(device: UsbDevice, done: (Boolean) -> Unit) {
        if (manager.hasPermission(device)) return done(true)
        val receiver = object : BroadcastReceiver() {
            override fun onReceive(context: Context, intent: Intent) {
                context.unregisterReceiver(this)
                done(manager.hasPermission(device))
            }
        }
        val filter = IntentFilter(ALLOWED)
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            context.registerReceiver(receiver, filter, Context.RECEIVER_NOT_EXPORTED)
        } else {
            @Suppress("UnspecifiedRegisterReceiverFlag")
            context.registerReceiver(receiver, filter)
        }
        val mutable = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) PendingIntent.FLAG_MUTABLE else 0
        val answer = PendingIntent.getBroadcast(context, 0, Intent(ALLOWED).setPackage(context.packageName), mutable)
        manager.requestPermission(device, answer)
    }

    private fun connect(device: UsbDevice, session: Int): Port {
        val interfaces = (0 until device.interfaceCount).map(device::getInterface)
        val data = interfaces.firstOrNull { it.interfaceClass == UsbConstants.USB_CLASS_CDC_DATA }
            ?: error("The dongle has no serial port.")
        val endpoints = (0 until data.endpointCount).map(data::getEndpoint)
            .filter { it.type == UsbConstants.USB_ENDPOINT_XFER_BULK }
        val input = endpoints.firstOrNull { it.direction == UsbConstants.USB_DIR_IN }
        val output = endpoints.firstOrNull { it.direction == UsbConstants.USB_DIR_OUT }
        if (input == null || output == null) error("The dongle has no serial port.")
        val control = interfaces.firstOrNull { it.interfaceClass == UsbConstants.USB_CLASS_COMM }
        val connection = manager.openDevice(device) ?: error("Android could not open the dongle.")
        val claimed = listOfNotNull(control, data)
        if (!claimed.all { connection.claimInterface(it, true) }) {
            connection.close()
            error("Another app uses the dongle.")
        }
        if (control != null) {
            connection.controlTransfer(CLASS_OUT, SET_LINE_CODING, 0, control.id, LINE_CODING, LINE_CODING.size, TIME_MS)
        }
        val needsSignal = control != null && device.productId != FLASHING_PRODUCT
        if (needsSignal) {
            connection.controlTransfer(CLASS_OUT, SET_LINE_STATE, TERMINAL_READY, control!!.id, null, 0, TIME_MS)
        }
        val opened = Port(session, connection, claimed, input, output, control.takeIf { needsSignal })
        Thread({ read(opened) }, "rdbg-usb").start()
        return opened
    }

    private fun read(port: Port) {
        val buffer = ByteArray(BUFFER)
        while (port.isOpen) {
            val count = port.connection.bulkTransfer(port.input, buffer, buffer.size, 0)
            if (count < 0) break
            if (count == 0) continue
            val bytes = buffer.copyOf(count)
            main.post { if (port.isOpen) tell("data", port.session, bytes) }
        }
        main.post {
            if (port.isOpen) {
                close(port.session)
                tell("closed", port.session, null)
            }
        }
    }

    private fun write(session: Int, bytes: ByteArray, result: MethodChannel.Result) {
        val port = port?.takeIf { it.session == session && it.isOpen }
            ?: return result.error("closed", "The dongle is gone.", null)
        port.writer.execute {
            var sent = 0
            while (sent < bytes.size && port.isOpen) {
                val count = port.connection.bulkTransfer(port.output, bytes, sent, bytes.size - sent, TIME_MS)
                if (count <= 0) break
                sent += count
            }
            main.post {
                if (sent == bytes.size) result.success(null) else result.error("closed", "The dongle is gone.", null)
            }
        }
    }

    private fun close(session: Int) {
        val port = port?.takeIf { it.session == session } ?: return
        this.port = null
        port.isOpen = false
        port.writer.shutdown()
        port.control?.let { port.connection.controlTransfer(CLASS_OUT, SET_LINE_STATE, 0, it.id, null, 0, TIME_MS) }
        port.claimed.forEach { port.connection.releaseInterface(it) }
        port.connection.close()
    }

    private fun tell(event: String, session: Int, bytes: ByteArray?) {
        channel.invokeMethod(event, mapOf("session" to session, "bytes" to bytes))
    }

    private companion object {
        const val VENDOR = 0x303a
        const val ALLOWED = "dev.gnm.rdbg.USB_ALLOWED"
        const val BUFFER = 16 * 1024
        const val TIME_MS = 3000
        const val CLASS_OUT = 0x21
        const val SET_LINE_CODING = 0x20
        const val SET_LINE_STATE = 0x22
        const val TERMINAL_READY = 1
        const val FLASHING_PRODUCT = 0x1001
        val LINE_CODING = byteArrayOf(0x00, 0xc2.toByte(), 0x01, 0x00, 0, 0, 8)
    }
}
