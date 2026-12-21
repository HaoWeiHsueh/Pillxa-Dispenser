package com.pillxai.receiver;

import java.util.*;
import java.nio.charset.StandardCharsets;

public class Check {
    public static void main(String[] args) {
        List<String> got = new ArrayList<>();
        Frames f = new Frames((k,s) -> got.add(k));
        byte[] data = "APPEARED,000011\r\nDISAPPEARED,000011\r\nstalled:2\nunstalled:2\r\nUID:abc\n".getBytes(StandardCharsets.UTF_8);
        for (int i=0;i<=data.length;i++) {
            got.clear();
            f.accept(Arrays.copyOfRange(data,0,i));
            f.accept(Arrays.copyOfRange(data,i,data.length));
            if (!got.equals(Arrays.asList("条码出现","条码移开","电机堵转","解除反馈 · 无事件号","RFID 标签"))) throw new AssertionError(i);
        }
        got.clear();
        f.accept(new byte[4097]);
        f.accept(new byte[]{10,-1,10,65});
        f.finish();
        if (!got.equals(Arrays.asList("异常 · 超长","异常 · 编码","异常 · 残帧"))) throw new AssertionError(got);
        for(String s : new String[]{"APPEARED,","uninstall:2","unstalled:4","stall_cleared:2:4294967296","stalled:3:0","ACKx"})
            if(!Frames.kind(s).startsWith("异常")) throw new AssertionError(s);
        System.out.println("PASS all "+(data.length+1)+" split points, invalid frames and disconnect");
    }
}
