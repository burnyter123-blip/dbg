package dev.gnm.rdbg_app

import android.annotation.SuppressLint
import android.bluetooth.BluetoothDevice
import android.bluetooth.BluetoothGatt
import android.bluetooth.BluetoothGattCallback
import android.bluetooth.BluetoothGattCharacteristic
import android.bluetooth.BluetoothGattDescriptor
import android.bluetooth.BluetoothProfile
import android.bluetooth.BluetoothStatusCodes
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.os.Build
import android.os.Handler
import android.os.Looper
import java.util.UUID
import kotlin.math.min

/**
 * One connection to a device, from connecting to closed.
 *
 * Everything runs on the main thread. Android calls back on threads of its own,
 * always one call at a time, and those calls are passed on in their order.
 *
 * Android allows one GATT operation at a time and drops a second one, so all of
 * them go through [queue].
 */
@SuppressLint("MissingPermission") // The caller has checked it.
@Suppress("DEPRECATION") // The calls before Android 13.
class GattLink(
    private val context: Context,
    private val device: BluetoothDevice,
    val id: Int,
    private val listener: Listener,
) {
    interface Listener {
        /** Connected, paired and subscribed to *control*. */
        fun ready(payload: Int)

        /** The end, if it was never ready. */
        fun refused(problem: String)
        fun control(bytes: ByteArray)
        fun data(bytes: ByteArray)

        /** The end after it was ready. */
        fun closed()
    }

    /** [start] returns whether Android took it. [done] gets null or a problem. */
    private class Operation(val start: () -> Boolean, val done: (String?) -> Unit)

    private enum class State { CONNECTING, PAIRING, PREPARING, READY, CLOSING, ENDED }

    private val main = Handler(Looper.getMainLooper())
    private val queue = ArrayDeque<Operation>()
    private var running: Operation? = null
    private var state = State.CONNECTING
    private var gatt: BluetoothGatt? = null
    private var attempt = 0
    private var mtu = DEFAULT_MTU
    private var payload = 0
    private var control: BluetoothGattCharacteristic? = null
    private var dataIn: BluetoothGattCharacteristic? = null
    private var dataOut: BluetoothGattCharacteristic? = null
    private var dataSubscribed = false

    private val bondChanges = object : BroadcastReceiver() {
        override fun onReceive(context: Context, intent: Intent) {
            val changed = intent.getParcelableExtra<BluetoothDevice>(BluetoothDevice.EXTRA_DEVICE)
            if (changed?.address != device.address || state != State.PAIRING) return
            when (intent.getIntExtra(BluetoothDevice.EXTRA_BOND_STATE, BluetoothDevice.ERROR)) {
                BluetoothDevice.BOND_BONDED -> open()
                BluetoothDevice.BOND_NONE -> end(bondProblem(intent.getIntExtra(EXTRA_REASON, 0)))
            }
        }
    }

    fun connect() {
        context.registerForBluetooth(bondChanges, BluetoothDevice.ACTION_BOND_STATE_CHANGED)
        if (device.bondState == BluetoothDevice.BOND_BONDED) open() else pair()
    }

    /**
     * Pairs before connecting. The device asks for pairing on every new
     * connection, and Android treats that as a stranger's request: it first asks
     * whether to pair at all, in a notification.
     */
    private fun pair() {
        state = State.PAIRING
        within(PAIR_MS, "The dongle was not paired in time.")
        if (!device.createBond() && device.bondState != BluetoothDevice.BOND_BONDING) {
            end("Android could not start pairing.")
        }
    }

    private fun open() {
        state = State.CONNECTING
        attempt++
        within(CONNECT_MS, "The device does not answer. Is it plugged in and close enough?")
        gatt = device.connectGatt(context, false, Callback(), BluetoothDevice.TRANSPORT_LE)
        if (gatt == null) end("Android could not open a connection.")
    }

    private val timeout = Runnable { end(timeoutProblem) }
    private var timeoutProblem = ""

    private fun within(milliseconds: Long, problem: String) {
        main.removeCallbacks(timeout)
        timeoutProblem = problem
        main.postDelayed(timeout, milliseconds)
    }

    private fun prepare() {
        state = State.PREPARING
        within(PREPARE_MS, "The device did not answer in time.")
        // Without a larger MTU it still works, only slowly.
        run({ gatt!!.requestMtu(PREFERRED_MTU) }) {
            payload = min(mtu - 3, MAX_WRITE)
            run({ gatt!!.discoverServices() }) { problem ->
                if (problem != null) end("The device did not list its services: $problem") else subscribeControl()
            }
        }
    }

    private fun subscribeControl() {
        val service = gatt!!.getService(DeviceUuid.service)
            ?: return end("The device does not offer the rdbg service.")
        control = service.getCharacteristic(DeviceUuid.control)
        dataIn = service.getCharacteristic(DeviceUuid.dataIn)
        dataOut = service.getCharacteristic(DeviceUuid.dataOut)
        if (control == null || dataIn == null || dataOut == null) {
            return end("The rdbg service of the device is incomplete.")
        }
        subscribe(control!!, true) { problem ->
            if (problem != null) return@subscribe end("Cannot subscribe to the device: $problem")
            main.removeCallbacks(timeout)
            state = State.READY
            listener.ready(payload)
        }
    }

    private fun run(start: () -> Boolean, done: (String?) -> Unit) {
        if (state == State.ENDED || state == State.CLOSING) return done(CLOSED)
        queue.addLast(Operation(start, done))
        next()
    }

    private fun next() {
        if (running != null) return
        val operation = queue.removeFirstOrNull() ?: return
        running = operation
        if (!operation.start()) finished("Android refused the operation.")
    }

    private fun finished(problem: String?) {
        val operation = running ?: return
        running = null
        operation.done(problem)
        next()
    }

    private fun finished(status: Int) = finished(if (status == BluetoothGatt.GATT_SUCCESS) null else gattProblem(status))

    private fun subscribe(characteristic: BluetoothGattCharacteristic, on: Boolean, done: (String?) -> Unit) {
        val switch = characteristic.getDescriptor(CLIENT_CONFIGURATION)
            ?: return done("notifications are missing.")
        val value = if (on) {
            BluetoothGattDescriptor.ENABLE_NOTIFICATION_VALUE
        } else {
            BluetoothGattDescriptor.DISABLE_NOTIFICATION_VALUE
        }
        val start = {
            // Android stays registered while unsubscribed: the device decides
            // what it sends, and it stops before it answers.
            gatt!!.setCharacteristicNotification(characteristic, true)
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
                gatt!!.writeDescriptor(switch, value) == BluetoothStatusCodes.SUCCESS
            } else {
                switch.value = value
                gatt!!.writeDescriptor(switch)
            }
        }
        run(start, done)
    }

    fun startData(done: (String?) -> Unit) {
        val dataOut = dataOut ?: return done(CLOSED)
        val subscribeAgain = {
            subscribe(dataOut, true) { problem ->
                dataSubscribed = problem == null
                done(problem?.let { "Cannot subscribe to the agent: $it" })
            }
        }
        if (!dataSubscribed) return subscribeAgain()
        subscribe(dataOut, false) { problem ->
            if (problem == null) subscribeAgain() else done("Cannot unsubscribe from the agent: $problem")
        }
    }

    fun writeControl(bytes: ByteArray, done: (String?) -> Unit) =
        write(control, bytes, BluetoothGattCharacteristic.WRITE_TYPE_DEFAULT, done)

    /** Without a response from the device: [done] once Android has taken it. */
    fun writeData(bytes: ByteArray, done: (String?) -> Unit) =
        write(dataIn, bytes, BluetoothGattCharacteristic.WRITE_TYPE_NO_RESPONSE, done)

    private fun write(
        characteristic: BluetoothGattCharacteristic?,
        bytes: ByteArray,
        type: Int,
        done: (String?) -> Unit,
    ) {
        if (characteristic == null) return done(CLOSED)
        // Android would turn it into a long write, which the device refuses.
        if (bytes.size > payload) return done("A write of ${bytes.size} bytes is longer than $payload.")
        val start = {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
                gatt!!.writeCharacteristic(characteristic, bytes, type) == BluetoothStatusCodes.SUCCESS
            } else {
                characteristic.writeType = type
                characteristic.value = bytes
                gatt!!.writeCharacteristic(characteristic)
            }
        }
        run(start) { problem -> done(problem?.let { "Cannot write to the device: $it" }) }
    }

    fun disconnect() {
        if (state == State.ENDED || state == State.CLOSING) return
        val wasReady = state == State.READY
        if (!wasReady) return end(CLOSED)
        state = State.CLOSING
        within(CLOSE_MS, CLOSED)
        gatt?.disconnect()
    }

    private fun disconnected(status: Int) {
        val isEarly = state == State.CONNECTING
        // Often the first attempt fails for no reason and the next one works.
        if (isEarly && attempt < ATTEMPTS) {
            gatt?.close()
            return open()
        }
        end(
            when {
                isEarly -> "Cannot connect to the device (error $status). Is it plugged in and close enough?"
                else ->
                    "The device ended the connection. If it was set up again since it was paired, " +
                        "unpair it and pair again."
            },
        )
    }

    /** Close and tell the listener. [problem] matters only before it was ready. */
    fun end(problem: String) {
        if (state == State.ENDED) return
        val wasReady = state == State.READY || state == State.CLOSING
        state = State.ENDED
        main.removeCallbacks(timeout)
        context.unregisterReceiver(bondChanges)
        gatt?.disconnect()
        gatt?.close()
        val unfinished = listOfNotNull(running) + queue
        running = null
        queue.clear()
        if (wasReady) {
            unfinished.forEach { it.done(CLOSED) }
            listener.closed()
        } else {
            listener.refused(problem)
        }
    }

    private inner class Callback : BluetoothGattCallback() {
        /** Drops what still comes from an attempt that was given up. */
        private fun pass(from: BluetoothGatt, action: () -> Unit) {
            main.post { if (from === gatt && state != State.ENDED) action() }
        }

        override fun onConnectionStateChange(from: BluetoothGatt, status: Int, newState: Int) = pass(from) {
            if (newState == BluetoothProfile.STATE_DISCONNECTED) {
                disconnected(status)
            } else if (newState == BluetoothProfile.STATE_CONNECTED && state == State.CONNECTING) {
                prepare()
            }
        }

        override fun onMtuChanged(from: BluetoothGatt, size: Int, status: Int) = pass(from) {
            // The device may also start this.
            if (status == BluetoothGatt.GATT_SUCCESS) mtu = size
            if (state == State.PREPARING && payload == 0) finished(status)
        }

        override fun onServicesDiscovered(from: BluetoothGatt, status: Int) = pass(from) { finished(status) }

        override fun onDescriptorWrite(from: BluetoothGatt, descriptor: BluetoothGattDescriptor, status: Int) =
            pass(from) { finished(status) }

        override fun onCharacteristicWrite(from: BluetoothGatt, written: BluetoothGattCharacteristic, status: Int) =
            pass(from) { finished(status) }

        override fun onCharacteristicChanged(from: BluetoothGatt, changed: BluetoothGattCharacteristic, value: ByteArray) =
            received(from, changed.uuid, value)

        // Before Android 13. The next notification overwrites the value, so it is copied here.
        @Deprecated("Deprecated in Java")
        override fun onCharacteristicChanged(from: BluetoothGatt, changed: BluetoothGattCharacteristic) {
            if (Build.VERSION.SDK_INT < Build.VERSION_CODES.TIRAMISU) received(from, changed.uuid, changed.value.copyOf())
        }

        private fun received(from: BluetoothGatt, characteristic: UUID, value: ByteArray) = pass(from) {
            when (characteristic) {
                DeviceUuid.control -> listener.control(value)
                DeviceUuid.dataOut -> listener.data(value)
            }
        }
    }

    private companion object {
        const val ATTEMPTS = 3
        const val CONNECT_MS = 20_000L
        /** The device gives up after 60 seconds. */
        const val PAIR_MS = 70_000L
        const val PREPARE_MS = 20_000L
        const val CLOSE_MS = 2_000L
        const val DEFAULT_MTU = 23
        const val PREFERRED_MTU = 517

        /** Fills two radio packets. */
        const val MAX_WRITE = 495
        const val CLOSED = "The connection is closed."
        val CLIENT_CONFIGURATION: UUID = UUID.fromString("00002902-0000-1000-8000-00805f9b34fb")

        /** Hidden in BluetoothDevice, but part of the broadcast in all versions. */
        const val EXTRA_REASON = "android.bluetooth.device.extra.REASON"

        fun bondProblem(reason: Int) = when (reason) {
            // Refused by the device, or cancelled: Android does not tell them apart.
            1, 2, 3, 8 -> "The dongle did not pair. If it was paired before, press the button on it " +
                "and try again within a minute."
            4 -> "Pairing failed: the device is out of range."
            6 -> "Pairing failed: the dongle did not answer in time."
            else -> "Pairing failed (reason $reason)."
        }

        fun gattProblem(status: Int) = when (status) {
            BluetoothGatt.GATT_INSUFFICIENT_AUTHENTICATION,
            BluetoothGatt.GATT_INSUFFICIENT_AUTHORIZATION,
            BluetoothGatt.GATT_INSUFFICIENT_ENCRYPTION,
            -> "the device refused; unpair it and pair again."
            else -> "error $status."
        }
    }
}
