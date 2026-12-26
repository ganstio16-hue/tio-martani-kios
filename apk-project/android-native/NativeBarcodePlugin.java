package id.tiomartani.kios;

import android.app.Activity;
import android.Manifest;
import android.content.Context;
import android.os.Bundle;
import android.os.CancellationSignal;
import android.os.ParcelFileDescriptor;
import android.print.*;
import android.webkit.WebView;
import android.webkit.WebViewClient;
import androidx.appcompat.app.AppCompatActivity;
import com.getcapacitor.PermissionState;
import com.getcapacitor.annotation.Permission;
import com.getcapacitor.annotation.PermissionCallback;
import android.content.Intent;
import androidx.activity.result.ActivityResult;
import com.getcapacitor.JSObject;
import com.getcapacitor.Plugin;
import com.getcapacitor.PluginCall;
import com.getcapacitor.PluginMethod;
import com.getcapacitor.annotation.ActivityCallback;
import com.getcapacitor.annotation.CapacitorPlugin;

@CapacitorPlugin(name = "NativeBarcode", permissions = {@Permission(alias="camera", strings={Manifest.permission.CAMERA})})
public class NativeBarcodePlugin extends Plugin {
    private NativeSaleScannerDialog saleDialog;
    private int saleSession;
    private boolean printing=false;

    @PluginMethod public void openSaleScanner(PluginCall call){
        if(getPermissionState("camera")!=PermissionState.GRANTED){requestPermissionForAlias("camera",call,"saleCameraPermission");return;}
        showSaleScanner(call);
    }
    @PermissionCallback private void saleCameraPermission(PluginCall call){
        if(getPermissionState("camera")==PermissionState.GRANTED)showSaleScanner(call);
        else call.reject("Izin kamera diperlukan. Izinkan kamera di pengaturan aplikasi.");
    }
    private void showSaleScanner(PluginCall call){
        getActivity().runOnUiThread(()->{
            if(saleDialog!=null){call.reject("Pemindai sudah terbuka.");return;}
            final int session=call.getInt("session",0);saleSession=session;
            try{
                saleDialog=new NativeSaleScannerDialog((AppCompatActivity)getActivity(),new NativeSaleScannerDialog.Callback(){
                    public void code(int id,String value,String format){JSObject e=new JSObject();e.put("session",session);e.put("id",id);e.put("kind","code");e.put("code",value);e.put("format",format);notifyListeners("saleScannerEvent",e);}
                    public void confirm(int id,boolean yes){JSObject e=new JSObject();e.put("session",session);e.put("id",id);e.put("kind","confirm");e.put("accepted",yes);notifyListeners("saleScannerEvent",e);}
                    public void closed(String reason){saleDialog=null;JSObject r=new JSObject();r.put("reason",reason);call.resolve(r);}
                },call.getString("total","Rp 0"),call.getString("count","0 jenis barang"),call.getBoolean("sound",true));
                saleDialog.show();
            }catch(Exception e){saleDialog=null;call.reject("Pemindai tidak dapat dibuka. Coba lagi.",e);}
        });
    }
    @PluginMethod public void saleScannerFeedback(PluginCall call){
        getActivity().runOnUiThread(()->{
            if(saleDialog!=null&&saleSession==call.getInt("session",-1))saleDialog.feedback(call.getInt("id",0),call.getString("message","Siap memindai"),call.getString("type","normal"),call.getString("total","Rp 0"),call.getString("count","0 jenis barang"),call.getString("action","continue"),call.getString("confirmLabel","Ya, tambah"));
            call.resolve();
        });
    }
    @PluginMethod public void closeSaleScanner(PluginCall call){
        getActivity().runOnUiThread(()->{if(saleDialog!=null&&saleSession==call.getInt("session",-1))saleDialog.finish("done");call.resolve();});
    }

    @PluginMethod public void printReceipt(PluginCall call){
        String html=call.getString("html","");String job=call.getString("name","Nota penjualan");
        if(html.isEmpty()||html.length()>3500000){call.reject("Isi nota tidak tersedia atau terlalu besar.");return;}
        getActivity().runOnUiThread(()->{
            if(printing){call.reject("Nota lain sedang disiapkan.");return;}
            printing=true;
            final WebView view=new WebView(getActivity());
            view.getSettings().setJavaScriptEnabled(false);view.getSettings().setAllowFileAccess(false);view.getSettings().setAllowContentAccess(false);view.getSettings().setBlockNetworkLoads(true);
            final java.util.concurrent.atomic.AtomicBoolean started=new java.util.concurrent.atomic.AtomicBoolean(false);
            final android.os.Handler timer=new android.os.Handler(android.os.Looper.getMainLooper());
            timer.postDelayed(()->{if(started.compareAndSet(false,true)){printing=false;view.destroy();call.reject("Nota belum siap. Coba cetak lagi.");}},12000);
            view.setWebViewClient(new WebViewClient(){
                @Override public void onPageFinished(WebView v,String url){
                    if(!started.compareAndSet(false,true))return;
                    try{
                        PrintManager manager=(PrintManager)getActivity().getSystemService(Context.PRINT_SERVICE);
                        if(manager==null)throw new IllegalStateException("Layanan cetak tidak tersedia");
                        PrintDocumentAdapter delegate=v.createPrintDocumentAdapter(job);
                        PrintDocumentAdapter wrapper=new PrintDocumentAdapter(){
                            @Override public void onStart(){delegate.onStart();}
                            @Override public void onLayout(PrintAttributes oldA,PrintAttributes newA,CancellationSignal signal,LayoutResultCallback callback,Bundle extras){delegate.onLayout(oldA,newA,signal,callback,extras);}
                            @Override public void onWrite(PageRange[] pages,ParcelFileDescriptor dest,CancellationSignal signal,WriteResultCallback callback){delegate.onWrite(pages,dest,signal,callback);}
                            @Override public void onFinish(){try{delegate.onFinish();}finally{printing=false;v.destroy();}}
                        };
                        int width=call.getInt("width",80);
                        int mils=width==58?2283:3150;
                        int length=Math.max(4000,Math.min(30000,call.getInt("lengthMils",9500)));
                        PrintAttributes attrs=new PrintAttributes.Builder().setMediaSize(new PrintAttributes.MediaSize("RECEIPT_"+width,"Nota "+width+" mm",mils,length)).setColorMode(PrintAttributes.COLOR_MODE_MONOCHROME).setMinMargins(PrintAttributes.Margins.NO_MARGINS).build();
                        manager.print(job,wrapper,attrs);call.resolve();
                    }catch(Exception e){printing=false;v.destroy();call.reject("Layanan cetak belum tersedia. Periksa pengaturan printer Android.",e);}
                }
            });
            view.loadDataWithBaseURL(null,html,"text/html","UTF-8",null);
        });
    }

    @PluginMethod public void scan(PluginCall call) {
        Intent intent = new Intent(getActivity(), NativeScannerActivity.class);
        startActivityForResult(call, intent, "scanResult");
    }

    @ActivityCallback private void scanResult(PluginCall call, ActivityResult result) {
        if (call == null) return;
        Intent data = result.getData();
        JSObject answer = new JSObject();
        if (result.getResultCode() == Activity.RESULT_OK && data != null) {
            String code = data.getStringExtra("code");
            if (code != null && !code.isEmpty()) {
                answer.put("code", code);
                answer.put("format", data.getStringExtra("format"));
                call.resolve(answer);
                return;
            }
        }
        String error = data == null ? null : data.getStringExtra("error");
        if (error != null) { call.reject(error); return; }
        answer.put("cancelled", true);
        call.resolve(answer);
    }
}
