package com.pillxai.receiver;

import java.nio.ByteBuffer;
import java.nio.charset.*;
import java.util.regex.*;

final class Frames {
    interface Output { void line(String result, String message); }
    private final Output out;
    private final byte[] bytes = new byte[4096];
    private int n;
    private boolean overflow;
    Frames(Output sink) { out = sink; }

    void accept(byte[] data) {
        for (byte b : data) {
            if (b != 10) {
                if (n < bytes.length) bytes[n++] = b;
                else overflow = true;
                continue;
            }
            if (overflow) out.line("异常 · 超长", "超过 4096 字节");
            else {
                if (n > 0 && bytes[n-1] == 13) n--;
                try {
                    String s = StandardCharsets.UTF_8.newDecoder().decode(ByteBuffer.wrap(bytes,0,n)).toString();
                    out.line(kind(s), s);
                } catch (CharacterCodingException bad) {
                    out.line("异常 · 编码", "无效 UTF-8");
                }
            }
            n = 0;
            overflow = false;
        }
    }

    int pending() { return n; }
    void finish() {
        if (n > 0) out.line("异常 · 残帧", n+" 字节未收到换行符");
        n = 0;
        overflow = false;
    }

    private static final Pattern MOTOR = Pattern.compile("(stalled|stall_cleared):([23]):([1-9][0-9]{0,9})");
    static String kind(String s) {
        if (s.matches("(APPEARED|DISAPPEARED),[^,\\s\\p{Cntrl}]{1,128}"))
            return s.startsWith("A") ? "条码出现" : "条码移开";
        if (s.matches("UID:[a-fA-F0-9]{1,64}")) return "RFID 标签";
        if (s.matches("unstalled:[23]|stall_cleared:[23]")) return "解除反馈 · 无事件号";
        Matcher m = MOTOR.matcher(s);
        if (m.matches() && Long.parseLong(m.group(3)) <= 0xffffffffL)
            return s.startsWith("stalled:") ? "堵转 · 带事件号" : "解除反馈 · 带事件号";
        String t = s.trim();
        if (t.matches("stall(ed:)?[0-9]+")) return "电机堵转";
        if (t.matches("number:[0-9]+(,\\s*|\\s+)width:[+-]?[0-9]+(\\.[0-9]+)?")) return "计数与宽度";
        if (t.matches("pills out:[0-9]+")) return "出药计数";
        if (t.matches("cleaned pills:[0-9]+")) return "回收计数";
        switch (t) {
            case "machine init": return "初始化";
            case "NO CARD": return "未检测到卡";
            case "ACK": return "指令确认";
            case "DONE": return "动作完成";
            case "machine_state:FINISH": return "批次结束";
            case "machine_state:CNT_ERR": return "计数异常";
            default: return "异常 · 未识别";
        }
    }
}
