package com.pillxai.receiver;

import android.bluetooth.*;
import android.content.Context;
import java.io.InputStream;
import java.util.*;

@SuppressWarnings("deprecation")
final class Link extends BluetoothGattCallback {
    interface Sink {
        void ready(Link link);
        void error(Link link, String reason);
        void bytes(Link link, byte[] value, long at);
    }
    private final Sink sink;
    private volatile boolean closed;
    private BluetoothGatt gatt;
    private BluetoothSocket socket;
    private BluetoothGattCharacteristic rx;
    private static UUID uuid(String n) {
        return UUID.fromString("0000"+n+"-0000-1000-8000-00805f9b34fb");
    }
    Link(Sink sink) { this.sink = sink; }

    synchronized void open(Context ctx, BluetoothDevice d, boolean le) throws Exception {
        if (le) {
            gatt = d.connectGatt(ctx.getApplicationContext(), false, this, BluetoothDevice.TRANSPORT_LE);
            if (gatt == null) throw new IllegalStateException("无法建立 BLE 连接");
        } else {
            socket = d.createRfcommSocketToServiceRecord(uuid("1101"));
            BluetoothSocket client = socket;
            new Thread(() -> {
                try {
                    client.connect();
                    InputStream in = client.getInputStream();
                    if (closed) return;
                    sink.ready(this);
                    byte[] buf = new byte[2048];
                    while (!closed) {
                        int n = in.read(buf);
                        if (n < 0) break;
                        if (n > 0) sink.bytes(this, Arrays.copyOf(buf,n), System.currentTimeMillis());
                    }
                    if (!closed) sink.error(this,"串口已断开");
                } catch (Exception e) {
                    if (!closed) sink.error(this,"串口连接失败或已断开，请检查占用和电源");
                }
            }, "Pillxa-RX").start();
        }
    }

    @Override public synchronized void onConnectionStateChange(BluetoothGatt g,int status,int state) {
        if (closed || g != gatt) return;
        try {
            if (status != 0 || state == BluetoothProfile.STATE_DISCONNECTED)
                sink.error(this,"BLE 连接中断 · "+status);
            else if (state == BluetoothProfile.STATE_CONNECTED && !g.discoverServices())
                sink.error(this,"无法读取 BLE 服务");
        } catch (SecurityException e) { sink.error(this,"附近设备权限不可用"); }
    }

    @Override public synchronized void onServicesDiscovered(BluetoothGatt g,int status) {
        if (closed || g != gatt) return;
        try {
            BluetoothGattService service = g.getService(uuid("ffe0"));
            rx = service == null ? null : service.getCharacteristic(uuid("ffe1"));
            BluetoothGattDescriptor ccc = rx == null ? null : rx.getDescriptor(uuid("2902"));
            if (status != 0 || ccc == null || (rx.getProperties() & BluetoothGattCharacteristic.PROPERTY_NOTIFY)==0
                    || !g.setCharacteristicNotification(rx,true)) {
                sink.error(this,"未找到 FFE0 / FFE1 通知通道");
                return;
            }
            // Only configure notification delivery. No application data writes.
            ccc.setValue(BluetoothGattDescriptor.ENABLE_NOTIFICATION_VALUE);
            if (!g.writeDescriptor(ccc)) sink.error(this,"无法订阅通知");
        } catch (SecurityException e) { sink.error(this,"附近设备权限不可用"); }
    }

    @Override public synchronized void onDescriptorWrite(BluetoothGatt g,BluetoothGattDescriptor desc,int status) {
        if (closed || g != gatt || !uuid("2902").equals(desc.getUuid())) return;
        if (status == 0) sink.ready(this);
        else sink.error(this,"订阅失败 · "+status);
    }
    @Override public synchronized void onCharacteristicChanged(BluetoothGatt g,BluetoothGattCharacteristic c) {
        if (!closed && g == gatt && c == rx && c.getValue()!=null)
            sink.bytes(this,c.getValue().clone(),System.currentTimeMillis());
    }
    synchronized void close() {
        closed = true;
        try { if (socket != null) socket.close(); } catch (Exception ignored) {}
        try { if (gatt != null) gatt.close(); } catch (SecurityException ignored) {}
    }
}
