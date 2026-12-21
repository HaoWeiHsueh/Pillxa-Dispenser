import asyncio
from datetime import datetime
import json
from pathlib import Path
import re

NAME = "Pillxa Dispenser 07"
BASE = "-0000-1000-8000-00805f9b34fb"
LOGS = Path(__file__).resolve().parent / "logs"


def classify(s):
    for pattern, label in [
        (r"APPEARED,[^,\s\x00-\x1f\x7f]{1,128}", "条码出现"),
        (r"DISAPPEARED,[^,\s\x00-\x1f\x7f]{1,128}", "条码移开"),
        (r"UID:[0-9a-fA-F]{1,64}", "RFID"),
        (r"stall(?:ed:)?[0-9]+", "电机堵转"),
        (r"(?:unstalled|stall_cleared):[23]", "解除反馈"),
        (r"unstalled", "解除反馈（未指定电机）"),
        (r"number:[0-9]+(?:,\s*|\s+)width:[+-]?[0-9]+(?:\.[0-9]+)?", "计数与宽度"),
        (r"pills out:[0-9]+", "出药计数"),
        (r"cleaned pills:[0-9]+", "回收计数"),
    ]:
        if re.fullmatch(pattern, s):
            return label
    m = re.fullmatch(r"(stalled|stall_cleared):[23]:([1-9][0-9]{0,9})", s)
    if m and int(m[2]) <= 0xffffffff:
        return "电机堵转" if m[1] == "stalled" else "解除反馈"
    return {"ACK": "指令确认", "DONE": "动作完成", "machine init": "初始化",
            "NO CARD": "未检测到卡", "machine_state:FINISH": "批次结束",
            "machine_state:CNT_ERR": "计数异常"}.get(s, "未知格式")


class Frames:
    def __init__(self):
        self.buf = bytearray()
        self.skipping = False

    def feed(self, data):
        for byte in data:
            if self.skipping:
                if byte == 10:
                    self.skipping = False
            elif byte == 10:
                try:
                    s = self.buf.removesuffix(b"\r").decode()
                    yield classify(s), s
                except UnicodeDecodeError:
                    yield "编码异常", self.buf.hex(" ")
                self.buf.clear()
            elif len(self.buf) == 4096:
                self.buf.clear()
                self.skipping = True
                yield "超长帧", "原始字节见 RX"
            else:
                self.buf.append(byte)


def make_handler(loop, receive, failure):
    from winrt.windows.storage.streams import DataReader

    def notify(sender, args):
        try:
            reader = DataReader.from_buffer(args.characteristic_value)
            data = bytearray(reader.unconsumed_buffer_length)
            reader.read_bytes(data)
            loop.call_soon_threadsafe(receive, sender, bytes(data))
        except Exception as exc:
            loop.call_soon_threadsafe(failure, repr(exc))
    return notify


def run(log):
    from uuid import UUID
    from winrt.windows.devices.bluetooth import BluetoothLEDevice, BluetoothCacheMode
    from winrt.windows.devices.enumeration import DeviceInformation
    from winrt.windows.devices.bluetooth.genericattributeprofile import (
        GattClientCharacteristicConfigurationDescriptorValue as Config,
        GattCommunicationStatus as Status, GattCharacteristicProperties as Props,
    )

    def record(kind, value):
        stamp = datetime.now().astimezone().isoformat(timespec="milliseconds")
        log.write(json.dumps(dict(time=stamp, kind=kind, value=value), ensure_ascii=False) + "\n")
        log.flush()
        print(stamp[11:23], kind, repr(value), flush=True)

    async def monitor():
        while True:
            frames = Frames()
            lost = asyncio.Event()

            counts = [0, 0]

            def failed(reason, stop=lost):
                stop.set()
                record("通知错误", reason)

            def receive(_, data, parser=frames, stop=lost, stats=counts):
                stats[0] += 1
                stats[1] += len(data)
                try:
                    record("RX", data.hex(" ").upper())
                    for kind, text in parser.feed(data):
                        record(kind, text)
                except OSError as exc:
                    print("记录失败", exc)
                    stop.set()

            device = service = rx = token = None
            try:
                selector = BluetoothLEDevice.get_device_selector_from_pairing_state(True)
                paired = await DeviceInformation.find_all_async_aqs_filter(selector)
                matches = [d for d in paired if d.name.strip() == NAME]
                if len(matches) != 1:
                    raise RuntimeError(f"已配对同名设备 {len(matches)} 台，需要唯一设备")
                record("连接中", NAME)
                loop = asyncio.get_running_loop()
                async with asyncio.timeout(25):
                    device = await BluetoothLEDevice.from_id_async(matches[0].id)
                    if not device:
                        raise RuntimeError("Windows 无法打开设备")
                    result = await device.get_gatt_services_for_uuid_async(
                        UUID("0000ffe0" + BASE), BluetoothCacheMode.UNCACHED)
                    if result.status != Status.SUCCESS or not result.services:
                        raise RuntimeError("FFE0 " + result.status.name)
                    service = result.services[0]
                    chars = await service.get_characteristics_for_uuid_async(
                        UUID("0000ffe1" + BASE), BluetoothCacheMode.UNCACHED)
                    if chars.status != Status.SUCCESS or not chars.characteristics:
                        raise RuntimeError("FFE1 " + chars.status.name)
                    rx = chars.characteristics[0]

                    if not rx.characteristic_properties & Props.NOTIFY:
                        raise RuntimeError("FFE1 不支持通知")
                    descriptors = await rx.get_descriptors_async(BluetoothCacheMode.UNCACHED)
                    ccc = next((v for v in descriptors.descriptors if v.uuid == UUID("00002902" + BASE)), None)
                    if ccc is None:
                        raise RuntimeError("缺少 2902 通知开关")
                    notify = make_handler(loop, receive, failed)
                    token = rx.add_value_changed(notify)
                    # Reset stale subscription state and verify the physical CCCD, not Windows' cache.
                    for config, expected in ((Config.NONE, bytes([0, 0])), (Config.NOTIFY, bytes([1, 0]))):
                        status = await rx.write_client_characteristic_configuration_descriptor_async(config)
                        if status != Status.SUCCESS:
                            raise RuntimeError("通知配置失败 " + status.name)
                        result = await ccc.read_value_async(BluetoothCacheMode.UNCACHED)
                        if result.status != Status.SUCCESS or bytes(result.value) != expected:
                            raise RuntimeError("2902 回读不符 " + result.status.name)
                        record("2902 回读", expected.hex(" "))
                record("已订阅", "FFE1 等待报文，Ctrl+C 停止")
                next_check = loop.time() + 10
                while device.connection_status.name == "CONNECTED" and not lost.is_set():
                    await asyncio.sleep(0.5)
                    if loop.time() >= next_check:
                        record("监听中", f"本次连接收到 {counts[0]} 次通知，{counts[1]} 字节")
                        next_check = loop.time() + 10
                record("断开", NAME)
            except Exception as exc:
                record("重试", repr(exc))
            finally:
                if token is not None:
                    rx.remove_value_changed(token)
                if service:
                    service.close()
                if device:
                    device.close()
                rx = None
                if frames.buf:
                    record("未完成帧", frames.buf.hex(" "))
            await asyncio.sleep(3)
    try:
        asyncio.run(monitor())
    except KeyboardInterrupt:
        record("停止", NAME)


if __name__ == "__main__":
    LOGS.mkdir(exist_ok=True)
    path = LOGS / datetime.now().strftime("PX07-%Y%m%d-%H%M%S-%f.jsonl")
    print("Pillxa RX |", path, flush=True)
    with path.open("x", encoding="utf-8") as log:
        run(log)
