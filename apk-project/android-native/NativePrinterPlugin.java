package id.tiomartani.kios;

import android.Manifest;
import android.app.AlertDialog;
import android.app.Dialog;
import android.bluetooth.BluetoothAdapter;
import android.bluetooth.BluetoothDevice;
import android.bluetooth.BluetoothManager;
import android.bluetooth.BluetoothSocket;
import android.content.*;
import android.graphics.*;
import android.graphics.drawable.ColorDrawable;
import android.graphics.drawable.GradientDrawable;
import android.os.Build;
import android.os.Handler;
import android.os.Looper;
import android.provider.Settings;
import android.util.Base64;
import android.view.*;
import android.widget.*;
import androidx.activity.result.ActivityResult;
import com.getcapacitor.JSObject;
import com.getcapacitor.PermissionState;
import com.getcapacitor.Plugin;
import com.getcapacitor.PluginCall;
import com.getcapacitor.PluginMethod;
import com.getcapacitor.annotation.ActivityCallback;
import com.getcapacitor.annotation.CapacitorPlugin;
import com.getcapacitor.annotation.Permission;
import com.getcapacitor.annotation.PermissionCallback;
import org.json.JSONArray;
import org.json.JSONObject;
import java.io.ByteArrayOutputStream;
import java.io.IOException;
import java.io.OutputStream;
import java.util.LinkedHashMap;
import java.util.Map;
import java.util.UUID;
import java.util.concurrent.*;
import java.util.concurrent.atomic.AtomicBoolean;

@CapacitorPlugin(name="NativePrinter",permissions={
    @Permission(alias="connect",strings={Manifest.permission.BLUETOOTH_CONNECT}),
    @Permission(alias="scan",strings={Manifest.permission.BLUETOOTH_SCAN}),
    @Permission(alias="legacyLocation",strings={Manifest.permission.ACCESS_FINE_LOCATION})
})
public class NativePrinterPlugin extends Plugin {
    private static final UUID SPP=UUID.fromString("00001101-0000-1000-8000-00805F9B34FB");
    private static final int GREEN=0xFF087C49, INK=0xFF163026, MUTED=0xFF5D7067;
    private final ExecutorService worker=Executors.newSingleThreadExecutor();
    private final ScheduledExecutorService timer=Executors.newSingleThreadScheduledExecutor();
    private final Handler main=new Handler(Looper.getMainLooper());
    private final AtomicBoolean busy=new AtomicBoolean(false);
    private volatile BluetoothSocket activeSocket;
    private PrinterDialog dialog;
    private SharedPreferences prefs(){return getContext().getSharedPreferences("adn.bluetooth.printer.v1",Context.MODE_PRIVATE);}
    private BluetoothAdapter adapter(){BluetoothManager manager=(BluetoothManager)getContext().getSystemService(Context.BLUETOOTH_SERVICE);return manager==null?null:manager.getAdapter();}
    private boolean hasConnect(){return Build.VERSION.SDK_INT<31||getPermissionState("connect")==PermissionState.GRANTED;}
    private boolean hasScan(){return Build.VERSION.SDK_INT>=31?getPermissionState("scan")==PermissionState.GRANTED:getPermissionState("legacyLocation")==PermissionState.GRANTED;}
    private boolean configured(){return BluetoothAdapter.checkBluetoothAddress(prefs().getString("address",""));}
    private boolean actionPrint(PluginCall call){return "print".equals(call.getString("_printerAction"));}
    private boolean setupNeeded(PluginCall call){return !actionPrint(call)||!configured();}
    private JSObject status(){
        JSObject r=new JSObject();r.put("registered",configured());r.put("name",prefs().getString("name",""));r.put("paper",prefs().getInt("paper",58));r.put("logo",prefs().getBoolean("logo",true));r.put("supported",adapter()!=null);
        boolean enabled=false;if(hasConnect()&&adapter()!=null)try{enabled=adapter().isEnabled();}catch(SecurityException ignored){}
        r.put("bluetoothEnabled",enabled);return r;
    }
    @PluginMethod public void getPrinterStatus(PluginCall call){call.resolve(status());}
    @PluginMethod public void configurePrinter(PluginCall call){start(call,"configure");}
    @PluginMethod public void printDirect(PluginCall call){
        if(call.getObject("receipt")==null){call.reject("Data nota belum tersedia.");return;}
        start(call,"print");
    }
    private void start(PluginCall call,String action){
        if(!busy.compareAndSet(false,true)){call.reject("Printer sedang digunakan. Tunggu sampai proses selesai.");return;}
        call.getData().put("_printerAction",action);
        getActivity().runOnUiThread(()->{
            if(adapter()==null){reject(call,"HP ini tidak mendukung Bluetooth.");return;}
            if(!hasConnect()){requestPermissionForAlias("connect",call,"connectPermission");return;}
            askScanIfNeeded(call);
        });
    }
    @PermissionCallback private void connectPermission(PluginCall call){
        if(!hasConnect()){reject(call,"Izinkan perangkat sekitar agar aplikasi dapat menghubungkan printer.");return;}
        askScanIfNeeded(call);
    }
    private void askScanIfNeeded(PluginCall call){
        if(setupNeeded(call)&&!hasScan()){
            requestPermissionForAlias(Build.VERSION.SDK_INT>=31?"scan":"legacyLocation",call,"scanPermission");return;
        }
        ensurePower(call);
    }
    @PermissionCallback private void scanPermission(PluginCall call){ensurePower(call);}
    private void ensurePower(PluginCall call){
        getActivity().runOnUiThread(()->{
            try{
                BluetoothAdapter a=adapter();if(a==null){reject(call,"Bluetooth tidak tersedia.");return;}
                if(a.isEnabled()){proceed(call);return;}
                AlertDialog alert=new AlertDialog.Builder(getActivity())
                    .setTitle("Aktifkan Bluetooth")
                    .setMessage("Bluetooth harus aktif untuk menghubungkan printer dan mencetak nota.")
                    .setNegativeButton("Batal",(d,w)->cancel(call))
                    .setPositiveButton("Aktifkan",(d,w)->{
                        try{startActivityForResult(call,new Intent(BluetoothAdapter.ACTION_REQUEST_ENABLE),"bluetoothEnabled");}
                        catch(Exception e){reject(call,"Aktifkan Bluetooth melalui pengaturan HP, lalu coba lagi.");}
                    }).setOnCancelListener(d->cancel(call)).create();
                alert.show();alert.getButton(AlertDialog.BUTTON_POSITIVE).setTextColor(GREEN);
            }catch(SecurityException e){reject(call,"Izin Bluetooth belum diberikan.");}
        });
    }
    @ActivityCallback private void bluetoothEnabled(PluginCall call,ActivityResult result){
        if(call==null){busy.set(false);return;}
        try{if(adapter()!=null&&adapter().isEnabled())proceed(call);else cancel(call);}
        catch(Exception e){reject(call,"Bluetooth belum aktif. Coba lagi.");}
    }
    private void proceed(PluginCall call){
        getActivity().runOnUiThread(()->{
            if(setupNeeded(call)){
                try{dialog=new PrinterDialog(call);dialog.show();}catch(Exception e){dialog=null;reject(call,"Pengaturan printer tidak dapat dibuka.");}
            }else{
                String address=prefs().getString("address",""),name=prefs().getString("name","Printer");
                int paper=prefs().getInt("paper",58);boolean logo=prefs().getBoolean("logo",true);
                worker.execute(()->directJob(call,address,name,paper,logo));
            }
        });
    }
    private void result(PluginCall call,String state,String name,int paper){
        main.post(()->{busy.set(false);JSObject r=new JSObject();r.put("status",state);r.put("name",name);r.put("paper",paper);call.resolve(r);});
    }
    private void cancel(PluginCall call){result(call,"cancelled","",0);}
    private void reject(PluginCall call,String message){main.post(()->{busy.set(false);call.reject(message);});}
    private void safeClose(BluetoothSocket s){if(s!=null)try{s.close();}catch(IOException ignored){}}
    private void stopDiscovery(){if(hasScan())try{BluetoothAdapter a=adapter();if(a!=null&&a.isDiscovering())a.cancelDiscovery();}catch(Exception ignored){}}
    private BluetoothSocket connect(String address,int attempts)throws Exception{
        Exception last=null;
        for(int i=0;i<attempts;i++){
            BluetoothSocket s=null;
            ScheduledFuture<?> timeout=null;
            try{
                BluetoothAdapter a=adapter();
                if(a==null||!a.isEnabled())throw new IOException("Bluetooth mati");
                stopDiscovery();
                BluetoothDevice device=a.getRemoteDevice(address);
                s=device.createRfcommSocketToServiceRecord(SPP);
                activeSocket=s;
                final BluetoothSocket pending=s;
                long seconds=device.getBondState()==BluetoothDevice.BOND_BONDED?12:35;
                timeout=timer.schedule(()->safeClose(pending),seconds,TimeUnit.SECONDS);
                s.connect();return s;
            }catch(Exception e){last=e;safeClose(s);activeSocket=null;if(i+1<attempts)Thread.sleep(450);}
            finally{if(timeout!=null)timeout.cancel(false);}
        }
        throw last==null?new IOException("Koneksi gagal"):last;
    }
    private static final class SendFailure extends IOException{
        SendFailure(Throwable e){super("Pengiriman nota terhenti",e);}
    }
    private void send(BluetoothSocket s,byte[] data)throws Exception{
        final BluetoothSocket socket=s;
        ScheduledFuture<?> timeout=timer.schedule(()->safeClose(socket),40,TimeUnit.SECONDS);
        boolean began=false;
        try{
            OutputStream out=s.getOutputStream();
            for(int i=0;i<data.length;i+=256){began=true;out.write(data,i,Math.min(256,data.length-i));out.flush();Thread.sleep(10);}
            out.flush();Thread.sleep(300);
        }catch(Exception e){if(began)throw new SendFailure(e);throw e;}
        finally{timeout.cancel(false);}
    }
    private String errorMessage(Exception e){
        if(e instanceof SendFailure)return "Pengiriman terputus. Sebagian nota mungkin sudah keluar. Periksa kertas sebelum cetak ulang.";
        try{if(adapter()==null||!adapter().isEnabled())return "Bluetooth mati. Aktifkan kembali, lalu cetak ulang.";}catch(Exception ignored){}
        if(e instanceof SecurityException)return "Izin Bluetooth belum diberikan. Periksa pengaturan HP.";
        return "Printer belum dapat dihubungkan. Pastikan printer menyala, dekat dengan HP, kertas tersedia, dan tidak sedang digunakan aplikasi lain.";
    }
    private void directJob(PluginCall call,String address,String name,int paper,boolean logo){
        BluetoothSocket s=null;
        try{
            byte[] data=receiptBytes(call,paper,logo);
            s=connect(address,2);send(s,data);safeClose(s);activeSocket=null;result(call,"sent",name,paper);
        }catch(Exception e){safeClose(s);activeSocket=null;reject(call,errorMessage(e));}
    }
    private byte[] receiptBytes(PluginCall call,int paper,boolean showLogo)throws Exception{
        JSONObject src=call.getObject("receipt");if(src==null)throw new IOException("Nota kosong");
        EscPosReceipt.Data data=new EscPosReceipt.Data();
        data.business=src.optString("business");data.address=src.optString("address");data.phone=src.optString("phone");data.invoice=src.optString("invoice");data.date=src.optString("date");data.customer=src.optString("customer");
        JSONArray items=src.optJSONArray("items");if(items!=null)for(int i=0;i<items.length();i++){JSONObject row=items.optJSONObject(i);if(row!=null)data.items.add(new EscPosReceipt.Item(row.optString("name"),row.optString("description"),row.optString("subtotal")));}
        JSONArray rows=src.optJSONArray("totals");if(rows!=null)for(int i=0;i<rows.length();i++){JSONObject row=rows.optJSONObject(i);if(row!=null)data.totals.add(new EscPosReceipt.Line(row.optString("label"),row.optString("value"),row.optBoolean("bold")));}
        byte[] image=showLogo?logoBytes(src.optString("logo"),paper):null;
        return new EscPosReceipt(paper).render(data,image);
    }
    private byte[] logoBytes(String uri,int paper){
        if(uri==null||!uri.startsWith("data:image/")||uri.length()>1800000)return null;
        Bitmap source=null,scaled=null;
        try{
            int comma=uri.indexOf(',');if(comma<0||!uri.substring(0,comma).contains(";base64"))return null;
            byte[] raw=Base64.decode(uri.substring(comma+1),Base64.DEFAULT);
            BitmapFactory.Options bounds=new BitmapFactory.Options();bounds.inJustDecodeBounds=true;BitmapFactory.decodeByteArray(raw,0,raw.length,bounds);
            if(bounds.outWidth<1||bounds.outHeight<1||bounds.outWidth>10000||bounds.outHeight>10000)return null;
            BitmapFactory.Options opts=new BitmapFactory.Options();opts.inSampleSize=1;while(Math.max(bounds.outWidth,bounds.outHeight)/opts.inSampleSize>800)opts.inSampleSize*=2;
            source=BitmapFactory.decodeByteArray(raw,0,raw.length,opts);if(source==null)return null;
            int maxWidth=paper==80?240:192,maxHeight=112;
            double ratio=Math.min((double)maxWidth/source.getWidth(),(double)maxHeight/source.getHeight());
            int w=Math.max(1,(int)(source.getWidth()*ratio)),h=Math.max(1,(int)(source.getHeight()*ratio));
            scaled=Bitmap.createScaledBitmap(source,w,h,true);
            int byteWidth=(w+7)/8;
            ByteArrayOutputStream out=new ByteArrayOutputStream();
            int[] header={0x1d,0x76,0x30,0,byteWidth&255,byteWidth>>8,h&255,h>>8};for(int x:header)out.write(x);
            for(int y=0;y<h;y++)for(int x=0;x<byteWidth;x++){
                int bits=0;for(int b=0;b<8;b++){int px=x*8+b;if(px>=w)continue;int c=scaled.getPixel(px,y);
                    int lum=(Color.red(c)*299+Color.green(c)*587+Color.blue(c)*114)/1000;
                    lum=(lum*Color.alpha(c)+255*(255-Color.alpha(c)))/255;if(lum<155)bits|=1<<(7-b);
                }out.write(bits);
            }return out.toByteArray();
        }catch(Exception e){return null;}
        finally{if(scaled!=null&&scaled!=source)scaled.recycle();if(source!=null)source.recycle();}
    }
    private void save(String address,String name,int paper,boolean logo){
        prefs().edit().putString("address",address).putString("name",name).putInt("paper",paper).putBoolean("logo",logo).apply();
    }
    private String deviceName(BluetoothDevice d){try{String n=d.getName();return n==null||n.trim().isEmpty()?"Perangkat Bluetooth "+d.getAddress().substring(9):n;}catch(Exception e){return "Printer Bluetooth";}}
    private int dp(float x){return Math.round(getActivity().getResources().getDisplayMetrics().density*x);}
    private GradientDrawable bg(int color,int radius){GradientDrawable d=new GradientDrawable();d.setColor(color);d.setCornerRadius(dp(radius));return d;}
    private TextView label(String text,int size,int color,boolean bold){TextView t=new TextView(getActivity());t.setText(text);t.setTextSize(size);t.setTextColor(color);if(bold)t.setTypeface(null,Typeface.BOLD);return t;}
    private Button button(String text,boolean primary){Button b=new Button(getActivity());b.setText(text);b.setAllCaps(false);b.setTextSize(14);b.setTextColor(primary?Color.WHITE:GREEN);b.setMinHeight(dp(42));b.setMinimumHeight(dp(42));b.setPadding(dp(12),0,dp(12),0);b.setBackground(bg(primary?GREEN:0xFFE5F1E9,10));return b;}

    private final class PrinterDialog extends Dialog {
        private final PluginCall call;
        private final Map<String,BluetoothDevice> devices=new LinkedHashMap<>();
        private LinearLayout deviceList;
        private TextView message,selection;
        private RadioGroup widths,deviceGroup;
        private CheckBox printLogo;
        private Button scan,test,saveButton,close,forget,system;
        private String selected=prefs().getString("address","");
        private String selectedName=prefs().getString("name","");
        private boolean registeredReceiver=false,ended=false,working=false,completed=false,scanning=false;
        private final BroadcastReceiver receiver=new BroadcastReceiver(){
            @Override public void onReceive(Context c,Intent intent){
                if(ended)return;
                String action=intent.getAction();
                if(BluetoothDevice.ACTION_FOUND.equals(action)){
                    BluetoothDevice d=Build.VERSION.SDK_INT>=33?intent.getParcelableExtra(BluetoothDevice.EXTRA_DEVICE,BluetoothDevice.class):intent.getParcelableExtra(BluetoothDevice.EXTRA_DEVICE);
                    if(d!=null){String address=d.getAddress();if(BluetoothAdapter.checkBluetoothAddress(address)){devices.put(address,d);renderDevices();}}
                }else if(BluetoothAdapter.ACTION_DISCOVERY_FINISHED.equals(action)){scanning=false;scan.setEnabled(!working);if(!working)message.setText(devices.isEmpty()?"Belum ada perangkat. Nyalakan printer, lalu pindai ulang.":"Pilih printer yang ingin digunakan.");}
            }
        };
        PrinterDialog(PluginCall call){super(getActivity());this.call=call;}
        @Override protected void onCreate(android.os.Bundle state){
            super.onCreate(state);requestWindowFeature(Window.FEATURE_NO_TITLE);setCanceledOnTouchOutside(false);
            LinearLayout shell=new LinearLayout(getActivity());shell.setOrientation(LinearLayout.VERTICAL);shell.setPadding(dp(16),dp(14),dp(16),dp(14));shell.setBackground(bg(0xFFF8FBF9,22));
            LinearLayout header=new LinearLayout(getActivity());header.setGravity(Gravity.CENTER_VERTICAL);
            LinearLayout title=new LinearLayout(getActivity());title.setOrientation(LinearLayout.VERTICAL);title.addView(label("Printer Bluetooth",20,INK,true));title.addView(label("Pilih printer dan ukuran kertas",12,MUTED,false));header.addView(title,new LinearLayout.LayoutParams(0,-2,1));
            close=button("Tutup",false);close.setOnClickListener(v->dismiss());header.addView(close);shell.addView(header);
            ScrollView body=new ScrollView(getActivity());body.setFillViewport(false);LinearLayout panel=new LinearLayout(getActivity());panel.setOrientation(LinearLayout.VERTICAL);panel.setPadding(0,dp(10),0,0);body.addView(panel);shell.addView(body,new LinearLayout.LayoutParams(-1,0,1));
            selection=label("",15,INK,true);panel.addView(selection);updateSelection();
            message=label("Mencari printer…",12,MUTED,false);message.setPadding(0,dp(5),0,dp(8));panel.addView(message);
            LinearLayout actions=new LinearLayout(getActivity());scan=button("Pindai ulang",false);system=button("Setelan Bluetooth",false);actions.addView(scan,new LinearLayout.LayoutParams(0,dp(42),1));LinearLayout.LayoutParams syslp=new LinearLayout.LayoutParams(0,dp(42),1);syslp.setMargins(dp(6),0,0,0);actions.addView(system,syslp);panel.addView(actions);
            scan.setOnClickListener(v->discover());system.setOnClickListener(v->{stopDiscovery();try{getActivity().startActivity(new Intent(Settings.ACTION_BLUETOOTH_SETTINGS));message.setText("Setelah memasangkan printer, kembali dan tekan Pindai ulang.");}catch(Exception e){message.setText("Buka pengaturan Bluetooth dari HP.");}});
            TextView devicesTitle=label("Perangkat ditemukan",14,INK,true);devicesTitle.setPadding(0,dp(12),0,dp(5));panel.addView(devicesTitle);
            deviceGroup=new RadioGroup(getActivity());deviceGroup.setOrientation(RadioGroup.VERTICAL);deviceGroup.setBackground(bg(Color.WHITE,10));panel.addView(deviceGroup);
            TextView paperTitle=label("Ukuran kertas",14,INK,true);paperTitle.setPadding(0,dp(12),0,dp(4));panel.addView(paperTitle);
            widths=new RadioGroup(getActivity());widths.setOrientation(RadioGroup.HORIZONTAL);
            RadioButton r58=new RadioButton(getActivity());r58.setId(58);r58.setText("58 mm");RadioButton r80=new RadioButton(getActivity());r80.setId(80);r80.setText("80 mm");widths.addView(r58,new RadioGroup.LayoutParams(0,-2,1));widths.addView(r80,new RadioGroup.LayoutParams(0,-2,1));widths.check(prefs().getInt("paper",58)==80?80:58);panel.addView(widths);
            printLogo=new CheckBox(getActivity());printLogo.setText("Cetak logo toko jika tersedia");printLogo.setChecked(prefs().getBoolean("logo",true));panel.addView(printLogo);
            LinearLayout bottom=new LinearLayout(getActivity());bottom.setGravity(Gravity.CENTER_VERTICAL);test=button("Tes cetak",false);saveButton=button(actionPrint(call)?"Simpan & cetak":"Simpan printer",true);
            bottom.addView(test,new LinearLayout.LayoutParams(0,dp(46),1));LinearLayout.LayoutParams sr=new LinearLayout.LayoutParams(0,dp(46),1.5f);sr.setMargins(dp(8),0,0,0);bottom.addView(saveButton,sr);shell.addView(bottom);
            forget=button("Hapus printer tersimpan",false);forget.setVisibility(configured()?View.VISIBLE:View.GONE);LinearLayout.LayoutParams fp=new LinearLayout.LayoutParams(-1,dp(40));fp.topMargin=dp(7);shell.addView(forget,fp);
            test.setOnClickListener(v->runSelection(false));saveButton.setOnClickListener(v->runSelection(true));
            forget.setOnClickListener(v->{prefs().edit().clear().apply();selected="";selectedName="";forget.setVisibility(View.GONE);updateSelection();renderDevices();message.setText("Printer tersimpan dihapus. Pilih printer baru.");});
            setContentView(shell);Window w=getWindow();if(w!=null){w.setBackgroundDrawable(new ColorDrawable(Color.TRANSPARENT));w.addFlags(WindowManager.LayoutParams.FLAG_DIM_BEHIND);w.setDimAmount(.45f);w.setGravity(Gravity.BOTTOM);}
            setOnDismissListener(d->{ended=true;stopDiscovery();if(registeredReceiver){try{getActivity().unregisterReceiver(receiver);}catch(Exception ignored){}registeredReceiver=false;}dialog=null;if(!completed)NativePrinterPlugin.this.cancel(call);});
            renderDevices();discover();
        }
        @Override protected void onStart(){super.onStart();Window w=getWindow();if(w!=null)w.setLayout(Math.min(dp(520),getActivity().getResources().getDisplayMetrics().widthPixels),Math.min(dp(750),Math.round(getActivity().getResources().getDisplayMetrics().heightPixels*.88f)));}
        @Override public void onBackPressed(){if(!working)dismiss();}
        private void updateSelection(){if(selection!=null)selection.setText(selected.isEmpty()?"Belum memilih printer":selectedName);}
        private void renderDevices(){
            if(deviceGroup==null||ended)return;deviceGroup.removeAllViews();int checked=View.NO_ID;
            for(Map.Entry<String,BluetoothDevice> e:devices.entrySet()){
                String address=e.getKey(),name=deviceName(e.getValue());RadioButton b=new RadioButton(getActivity());int id=View.generateViewId();b.setId(id);
                boolean bonded=false;try{bonded=e.getValue().getBondState()==BluetoothDevice.BOND_BONDED;}catch(Exception ignored){}
                b.setText(name+"\n"+(bonded?"Dipasangkan":"Perangkat sekitar")+" · "+address.substring(9));b.setTextSize(14);b.setPadding(dp(8),dp(6),dp(8),dp(6));b.setEnabled(!working);
                b.setOnClickListener(v->{selected=address;selectedName=name;updateSelection();updateButtons();});deviceGroup.addView(b,new RadioGroup.LayoutParams(-1,-2));if(address.equals(selected))checked=id;
            }
            if(checked!=View.NO_ID)deviceGroup.check(checked);updateButtons();
        }
        private void updateButtons(){if(test==null)return;boolean has=BluetoothAdapter.checkBluetoothAddress(selected);test.setEnabled(has&&!working);saveButton.setEnabled(has&&!working);close.setEnabled(!working);forget.setEnabled(!working);system.setEnabled(!working);scan.setEnabled(!working&&!scanning);widths.setEnabled(!working);printLogo.setEnabled(!working);for(int i=0;i<widths.getChildCount();i++)widths.getChildAt(i).setEnabled(!working);}
        private void discover(){
            if(working||ended)return;stopDiscovery();scanning=false;devices.clear();
            BluetoothAdapter a=adapter();
            try{
                if(a==null||!a.isEnabled()){message.setText("Bluetooth mati. Aktifkan dari Setelan Bluetooth.");renderDevices();return;}
                for(BluetoothDevice d:a.getBondedDevices())devices.put(d.getAddress(),d);
                if(BluetoothAdapter.checkBluetoothAddress(selected)&&!devices.containsKey(selected))devices.put(selected,a.getRemoteDevice(selected));
                if(!hasScan()){message.setText("Izin pencarian belum diberikan. Pilih printer yang sudah dipasangkan, atau buka Setelan Bluetooth.");renderDevices();return;}
                if(!registeredReceiver){IntentFilter filter=new IntentFilter();filter.addAction(BluetoothDevice.ACTION_FOUND);filter.addAction(BluetoothAdapter.ACTION_DISCOVERY_FINISHED);
                    if(Build.VERSION.SDK_INT>=33)getActivity().registerReceiver(receiver,filter,Context.RECEIVER_EXPORTED);else getActivity().registerReceiver(receiver,filter);registeredReceiver=true;}
                scanning=a.startDiscovery();message.setText(scanning?"Mencari printer di sekitar…":"Tidak dapat memindai. Pilih perangkat yang sudah dipasangkan.");
                main.postDelayed(()->{if(!ended&&scanning){stopDiscovery();scanning=false;message.setText("Pilih printer yang ingin digunakan.");updateButtons();}},14000);
            }catch(Exception e){scanning=false;message.setText("Pencarian tidak tersedia. Gunakan Setelan Bluetooth untuk memasangkan printer.");}
            renderDevices();
        }
        private void runSelection(boolean saveSelection){
            if(working||!BluetoothAdapter.checkBluetoothAddress(selected))return;
            final String address=selected,name=selectedName;final int paper=widths.getCheckedRadioButtonId()==80?80:58;final boolean logo=printLogo.isChecked();
            working=true;setCancelable(false);stopDiscovery();scanning=false;message.setText("Menghubungkan "+name+"… Jika Android meminta PIN, konfirmasi.");renderDevices();
            worker.execute(()->{
                BluetoothSocket s=null;boolean saved=false;
                try{
                    byte[] data=!saveSelection?new EscPosReceipt(paper).test():actionPrint(call)?receiptBytes(call,paper,logo):null;
                    s=connect(address,1);
                    if(saveSelection){save(address,name,paper,logo);saved=true;}
                    if(data!=null)send(s,data);
                    safeClose(s);activeSocket=null;
                    main.post(()->{
                        if(ended)return;working=false;setCancelable(true);
                        if(saveSelection){completed=true;dismiss();result(call,actionPrint(call)?"sent":"saved",name,paper);}
                        else{message.setText("Tes dikirim. Periksa apakah tulisan dan garis tercetak utuh.");renderDevices();}
                    });
                }catch(Exception e){
                    safeClose(s);activeSocket=null;final boolean didSave=saved;String msg=errorMessage(e);
                    main.post(()->{if(ended)return;working=false;setCancelable(true);if(didSave){forget.setVisibility(View.VISIBLE);message.setText("Printer tersimpan. "+msg);}else message.setText(msg);renderDevices();});
                }
            });
        }
    }
    @Override protected void handleOnDestroy(){if(dialog!=null)try{dialog.dismiss();}catch(Exception ignored){}safeClose(activeSocket);worker.shutdownNow();timer.shutdownNow();super.handleOnDestroy();}
}
