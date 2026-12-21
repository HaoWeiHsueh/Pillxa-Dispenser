package com.pillxai.receiver;

import android.app.Activity;
import android.bluetooth.*;
import android.content.*;
import android.content.pm.PackageManager;
import android.graphics.*;
import android.graphics.drawable.GradientDrawable;
import android.os.*;
import android.view.*;
import android.widget.*;
import java.io.*;
import java.nio.charset.StandardCharsets;
import java.text.SimpleDateFormat;
import java.util.*;
import org.json.JSONObject;

public class Main extends Activity implements Link.Sink {
    private final Handler ui = new Handler(Looper.getMainLooper());
    private final ArrayList<BluetoothDevice> devices = new ArrayList<>();
    private final ArrayList<String> entries = new ArrayList<>();
    private final SimpleDateFormat clock = new SimpleDateFormat("HH:mm:ss.SSS",Locale.US);
    private LinearLayout root;
    private TextView state, counts, empty;
    private Spinner picker;
    private Button connect, refresh, export, mode;
    private ArrayAdapter<String> rows;
    private Link active;
    private boolean ready,hex;
    private int total,bad,bytes;
    private long received;
    private File log;
    private FileOutputStream file;
    private Frames parser;
    private static final int INK=0xff113449, TEAL=0xff00776b, FAINT=0xff506b79;

    private int dp(int n) { return Math.round(getResources().getDisplayMetrics().density*n); }
    private LinearLayout bar() {
        LinearLayout l=new LinearLayout(this);
        l.setGravity(Gravity.CENTER_VERTICAL);
        root.addView(l,new LinearLayout.LayoutParams(-1,-2));
        return l;
    }
    private TextView label(LinearLayout p,String text,int size,int color,boolean grow) {
        TextView t=new TextView(this);
        t.setText(text);t.setTextSize(size);t.setTextColor(color);
        t.setPadding(0,dp(8),0,dp(8));
        p.addView(t,new LinearLayout.LayoutParams(grow?0:-2,-2,grow?1:0));
        return t;
    }
    private Button button(LinearLayout p,String s,int bg,View.OnClickListener f) {
        Button b=new Button(this);
        b.setText(s);b.setTextSize(15);b.setAllCaps(false);
        b.setTextColor(bg==TEAL?Color.WHITE:INK);
        GradientDrawable shape=new GradientDrawable();
        shape.setCornerRadius(dp(10));shape.setColor(bg);
        b.setBackground(shape);b.setPadding(dp(14),0,dp(14),0);
        b.setOnClickListener(f);
        LinearLayout.LayoutParams lp=new LinearLayout.LayoutParams(-2,dp(48));
        lp.leftMargin=dp(8);p.addView(b,lp);
        return b;
    }
    @Override public void onCreate(Bundle saved) {
        super.onCreate(saved);
        getWindow().setStatusBarColor(INK);
        root=new LinearLayout(this);root.setOrientation(LinearLayout.VERTICAL);
        root.setBackgroundColor(0xfff1f6f8);
        root.setPadding(dp(22),dp(14),dp(22),dp(10));
        setContentView(root);
        LinearLayout top=bar();
        label(top,"Pillxa RX    /    蓝牙报文",24,INK,true).setTypeface(Typeface.DEFAULT_BOLD);
        label(top,"仅接收    ·    本地记录",14,TEAL,false);
        LinearLayout controls=bar();
        picker=new Spinner(this);
        picker.setBackgroundColor(Color.WHITE);
        controls.addView(picker,new LinearLayout.LayoutParams(0,dp(52),1));
        refresh=button(controls,"刷新设备",0xffdbe8ee,v->load());
        connect=button(controls,"连接",TEAL,v->{ if(active==null) start(); else stop("已断开"); });
        state=label(root,"请选择已配对的下位机",16,TEAL,false);
        LinearLayout header=bar();
        counts=label(header,"",16,INK,true);
        mode=button(header,"查看 HEX",0xffdbe8ee,v->{hex=!hex;mode.setText(hex?"查看文本":"查看 HEX");render();});
        export=button(header,"导出日志",0xffdbe8ee,v->save());
        label(root,"接收时间                       格式校验 / 事件                    原始内容      ·      最新在上",13,FAINT,false);
        FrameLayout panel=new FrameLayout(this);panel.setBackgroundColor(Color.WHITE);
        root.addView(panel,new LinearLayout.LayoutParams(-1,0,1));
        ListView list=new ListView(this);panel.addView(list);
        empty=new TextView(this);empty.setTextColor(FAINT);empty.setTextSize(17);empty.setGravity(Gravity.CENTER);
        panel.addView(empty);list.setEmptyView(empty);
        rows=new ArrayAdapter<String>(this,android.R.layout.simple_list_item_1,entries) {
            @Override public View getView(int i, View v, ViewGroup parent) {
                TextView t=(TextView)super.getView(i,v,parent);
                t.setSingleLine(false);t.setTextSize(15);t.setTypeface(Typeface.MONOSPACE);
                t.setPadding(dp(16),dp(10),dp(16),dp(10));
                t.setTextColor(getItem(i).contains("异常 ·")?0xffad491d:INK);
                return t;
            }
        };
        list.setAdapter(rows);
        label(root,"仅核对报文格式，不确认机械状态。离开本页会断开连接。屏幕保留最近 200 条，完整记录可导出。",13,FAINT,false);
        log=new File(getFilesDir(),"receive.jsonl");
        export.setEnabled(log.exists());
        render();
        load();
    }

    private void load() {
        devices.clear();connect.setEnabled(false);
        picker.setAdapter(null);
        if(Build.VERSION.SDK_INT>=31 && checkSelfPermission("android.permission.BLUETOOTH_CONNECT")!=PackageManager.PERMISSION_GRANTED){
            requestPermissions(new String[]{"android.permission.BLUETOOTH_CONNECT"},7);return;
        }
        try {
            BluetoothAdapter adapter=getSystemService(BluetoothManager.class).getAdapter();
            if(adapter==null || !adapter.isEnabled()){state.setText("请在系统设置中开启蓝牙，然后刷新");return;}
            for(BluetoothDevice d:adapter.getBondedDevices()){
                String name=d.getName();
                if(name!=null && name.toLowerCase(Locale.ROOT).matches(".*(pill|hc.?0[56]).*")) devices.add(d);
            }
            devices.sort(Comparator.comparing(d->(d.getName().endsWith("07")?"0":"1")+d.getName()));
            List<String> names=new ArrayList<>();
            for(BluetoothDevice d:devices) names.add(d.getName()+"     "+(isLe(d)?"BLE":"SPP")+"     · "+d.getAddress().substring(12));
            ArrayAdapter<String> a=new ArrayAdapter<>(this,android.R.layout.simple_spinner_item,names);
            a.setDropDownViewResource(android.R.layout.simple_spinner_dropdown_item);picker.setAdapter(a);
            connect.setEnabled(!devices.isEmpty());
            state.setText(devices.isEmpty()?"请先在系统蓝牙设置配对 Pillxa 或 HC-06，再刷新":"未连接  ·  请先确认所选设备未被其他应用占用");
        } catch (Exception e) {state.setText("读取失败，请检查附近设备权限");}
    }
    private boolean isLe(BluetoothDevice d) {
        return d.getType()==BluetoothDevice.DEVICE_TYPE_LE || d.getName().equalsIgnoreCase("Pillxa Dispenser 07");
    }
    @Override public void onRequestPermissionsResult(int id,String[] permissions,int[] results) {
        super.onRequestPermissionsResult(id,permissions,results);
        if(results.length>0 && results[0]==PackageManager.PERMISSION_GRANTED) load();
        else state.setText("需要附近设备权限，授权后点击刷新设备");
    }
    private void start() {
        int i=picker.getSelectedItemPosition();
        if(i<0 || i>=devices.size()) return;
        BluetoothDevice d=devices.get(i);
        try {
            boolean le=isLe(d);
            file=new FileOutputStream(log,true);
            total=bad=bytes=0;rawRows.clear();frameRows.clear();
            parser=new Frames(this::line);
            received=System.currentTimeMillis();
            write("start",picker.getSelectedItem().toString(),"");
            Link session=new Link(this);active=session;ready=false;
            picker.setEnabled(false);refresh.setEnabled(false);export.setEnabled(false);
            connect.setText("取消");state.setText("正在连接 "+d.getName()+" …");
            render();session.open(this,d,le);
            ui.postDelayed(()->{if(active==session && !ready) stop("连接超时，请检查设备电源和占用情况");},15000);
        } catch(Exception e){stop("连接失败，请检查权限、蓝牙与存储空间");}
    }
    @Override public void ready(Link l) {
        ui.post(()->{
            if(l!=active)return;
            ready=true;connect.setText("断开");state.setText("已连接  ·  实时接收中");
            getWindow().addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON);
            received=System.currentTimeMillis();write("connected","","");render();
        });
    }
    @Override public void error(Link l,String reason){ ui.post(()->{if(l==active)stop(reason);}); }
    @Override public void bytes(Link l,byte[] value,long at) {
        ui.post(()->{
            if(l!=active)return;
            received=at;bytes+=value.length;
            char[] codes="0123456789ABCDEF".toCharArray();
            StringBuilder raw=new StringBuilder();
            for(byte b:value) raw.append(codes[(b&255)>>4]).append(codes[b&15]).append(' ');
            write("rx",raw.toString(),"");
            parser.accept(value);
            render();
        });
    }
    private void line(String result,String text){
        total++;if(result.startsWith("异常"))bad++;
        write("frame",text,result);
    }
    private void write(String type,String value,String result) {
        if(file==null)return;
        try {
            JSONObject obj=new JSONObject().put("ms",received).put("type",type).put("data",value).put("result",result);
            file.write((obj.toString()+"\n").getBytes(StandardCharsets.UTF_8));
            if(type.equals("rx") || type.equals("frame")){
                String text=clock.format(new Date(received))+"   "+(type.equals("rx")?"HEX":result)+"    "+value;
                ArrayList<String> buffer=type.equals("rx")?rawRows:frameRows;
                buffer.add(0,text);if(buffer.size()>200)buffer.remove(200);
            }
        } catch(Exception ex) {
            try {file.close();}catch(Exception ignored){}
            file=null;
            ui.post(()->stop("日志写入失败，已停止接收"));
        }
    }
    private final ArrayList<String> rawRows=new ArrayList<>(),frameRows=new ArrayList<>();
    private void render() {
        entries.clear();entries.addAll(hex?rawRows:frameRows);rows.notifyDataSetChanged();
        counts.setText("接收 "+bytes+" B     识别 "+(total-bad)+"     异常 "+bad+"     待拼接 "+(parser==null?0:parser.pending())+" B");
        empty.setText(ready?"等待下位机发送报文":"连接设备后，收到的报文将显示在这里");
        export.setAlpha(export.isEnabled()?1f:.5f);
    }
    private void stop(String reason) {
        Link old=active;active=null;ready=false;
        if(old!=null)old.close();
        received=System.currentTimeMillis();
        if(parser!=null)parser.finish();
        write("end",reason,"");
        try {if(file!=null)file.close();}catch(IOException ignored){}
        file=null;
        getWindow().clearFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON);
        picker.setEnabled(true);refresh.setEnabled(true);export.setEnabled(log.exists());
        connect.setText("连接");state.setText(reason);render();
    }
    private void save() {
        if(active!=null)return;
        Intent it=new Intent(Intent.ACTION_CREATE_DOCUMENT).addCategory(Intent.CATEGORY_OPENABLE)
            .setType("application/octet-stream").putExtra(Intent.EXTRA_TITLE,"Pillxa-RX-"+System.currentTimeMillis()+".jsonl");
        startActivityForResult(it,8);
    }
    @Override protected void onActivityResult(int r,int c,Intent data) {
        super.onActivityResult(r,c,data);
        if(r!=8 || c!=RESULT_OK || data==null)return;
        try(InputStream in=new FileInputStream(log);OutputStream out=getContentResolver().openOutputStream(data.getData(),"wt")){
            byte[] buf=new byte[8192];int n;
            while((n=in.read(buf))!=-1)out.write(buf,0,n);
            state.setText("日志已导出");
        }catch(Exception e){state.setText("导出失败，原日志仍保存在本机");}
    }
    @Override protected void onStop(){
        if(active!=null)stop("已离开接收页面，连接已断开");
        super.onStop();
    }
}
