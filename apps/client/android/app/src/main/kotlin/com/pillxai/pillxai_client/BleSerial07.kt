package com.pillxai.pillxai_client

import android.bluetooth.*
import android.content.Context
import java.io.IOException
import java.util.UUID
import java.util.concurrent.CountDownLatch
import java.util.concurrent.TimeUnit

/** Paired HC-06 LE 07. Only the observed FFE0/FFE1 UART profile is accepted. */
@Suppress("MissingPermission", "DEPRECATION")
internal class BleSerial07(
    private val receive: (BleSerial07, ByteArray) -> Boolean,
    private val disconnected: (BleSerial07) -> Unit,
) : BluetoothGattCallback() {
    companion object {
        fun matches(device: BluetoothDevice) = device.type == BluetoothDevice.DEVICE_TYPE_LE &&
            device.name?.trim().equals("Pillxa Dispenser 07", ignoreCase = true)
        private fun uuid(short: String) = UUID.fromString("0000$short-0000-1000-8000-00805f9b34fb")
        private val service = uuid("ffe0")
        private val uart = uuid("ffe1")
        private val ccc = uuid("2902")
    }

    private val ready = CountDownLatch(1)
    @Volatile private var closed = false
    @Volatile private var client: BluetoothGatt? = null
    @Volatile private var channel: BluetoothGattCharacteristic? = null
    @Volatile private var pending: CountDownLatch? = null

    fun open(context: Context, device: BluetoothDevice) {
        synchronized(this) {
            check(!closed)
            client = device.connectGatt(context.applicationContext, false, this, BluetoothDevice.TRANSPORT_LE)
                ?: throw IOException("BLE unavailable")
        }
        if (!ready.await(9, TimeUnit.SECONDS) || closed) throw IOException("BLE setup failed")
    }

    private fun step(gatt: BluetoothGatt, action: () -> Boolean) {
        synchronized(this) { if (closed || client !== gatt) return }
        if (!runCatching(action).getOrDefault(false)) fail()
    }

    override fun onConnectionStateChange(g: BluetoothGatt, status: Int, state: Int) = step(g) {
        status == 0 && state == BluetoothProfile.STATE_CONNECTED && g.discoverServices()
    }

    override fun onServicesDiscovered(g: BluetoothGatt, status: Int) = step(g) {
        if (status != 0) return@step false
        val ch = g.getService(service)?.getCharacteristic(uart) ?: return@step false
        val desc = ch.getDescriptor(ccc) ?: return@step false
        val required = BluetoothGattCharacteristic.PROPERTY_WRITE or BluetoothGattCharacteristic.PROPERTY_NOTIFY
        if ((ch.properties and required) != required || !g.setCharacteristicNotification(ch, true))
            return@step false
        channel = ch
        desc.value = BluetoothGattDescriptor.ENABLE_NOTIFICATION_VALUE
        g.writeDescriptor(desc)
    }

    override fun onDescriptorWrite(g: BluetoothGatt, desc: BluetoothGattDescriptor, status: Int) = step(g) {
        if (status != 0 || desc.uuid != ccc || desc.characteristic !== channel) return@step false
        ready.countDown()
        true
    }

    override fun onCharacteristicChanged(g: BluetoothGatt, ch: BluetoothGattCharacteristic) = step(g) {
        ch === channel && receive(this, ch.value.copyOf())
    }

    // The existing single-thread executor serializes writes. No automatic replay on timeout.
    fun write(bytes: ByteArray) {
        val ch = channel ?: throw IOException("BLE unavailable")
        for (start in bytes.indices step 20) {
            val ack = CountDownLatch(1)
            pending = ack
            ch.writeType = BluetoothGattCharacteristic.WRITE_TYPE_DEFAULT
            ch.value = bytes.copyOfRange(start, minOf(start + 20, bytes.size))
            if (closed || client?.writeCharacteristic(ch) != true ||
                !ack.await(2500, TimeUnit.MILLISECONDS) || closed) throw IOException("BLE write failed")
        }
    }

    override fun onCharacteristicWrite(g: BluetoothGatt, ch: BluetoothGattCharacteristic, status: Int) = step(g) {
        if (status != 0 || ch !== channel) return@step false
        pending?.countDown()
        true
    }

    private fun fail() {
        close()
        disconnected(this)
    }

    @Synchronized fun close() {
        if (closed) return
        closed = true
        ready.countDown()
        pending?.countDown()
        runCatching { client?.disconnect() }
        runCatching { client?.close() }
        client = null
    }
}
