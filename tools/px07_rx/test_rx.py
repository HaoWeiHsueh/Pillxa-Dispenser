import unittest
from rx import Frames, classify


class TestRX(unittest.TestCase):
    def test_split(self):
        wire = b"APPEARED,000011\r\nDISAPPEARED,000011\r\nunstalled:2\n"
        for i in range(len(wire)+1):
            parser = Frames()
            self.assertEqual(list(parser.feed(wire[:i])) + list(parser.feed(wire[i:])),
                             [("条码出现", "APPEARED,000011"), ("条码移开", "DISAPPEARED,000011"),
                              ("解除反馈", "unstalled:2")])
            self.assertFalse(parser.buf)

    def test_error_recovery(self):
        parser = Frames()
        result = list(parser.feed(b"\xff\n" + b"x"*4100 + b"ACK\nDONE\nfoo\nab"))
        self.assertEqual([k for k, _ in result], ["编码异常", "超长帧", "动作完成", "未知格式"])
        self.assertEqual(parser.buf, b"ab")

    def test_motor(self):
        self.assertEqual(classify("stalled:3:100"), "电机堵转")
        self.assertEqual(classify("stall_cleared:2:4294967295"), "解除反馈")
        self.assertEqual(classify("stall_cleared:2:4294967296"), "未知格式")
        self.assertEqual(classify("unstalled:4"), "未知格式")

    def test_windows_callback(self):
        import asyncio
        from types import SimpleNamespace
        from winrt.windows.storage.streams import DataWriter
        from rx import make_handler

        async def check():
            packets, errors = [], []
            callback = make_handler(asyncio.get_running_loop(),
                                    lambda _, data: packets.append(data), errors.append)
            w = DataWriter()
            w.write_bytes(b"unstalled:2\r\n")
            callback(None, SimpleNamespace(characteristic_value=w.detach_buffer()))
            callback(None, None)
            await asyncio.sleep(0)
            self.assertEqual(packets, [b"unstalled:2\r\n"])
            self.assertEqual(len(errors), 1)
        asyncio.run(check())
