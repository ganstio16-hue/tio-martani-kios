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

    @PluginMethod public void saveReceipt(PluginCall call){
        String text=call.getString("text","");
        if(text.isEmpty()||text.length()>250000){call.reject("Ukuran nota tidak sesuai.");return;}
        Intent intent=new Intent(Intent.ACTION_CREATE_DOCUMENT).addCategory(Intent.CATEGORY_OPENABLE).setType("application/pdf");
        intent.putExtra(Intent.EXTRA_TITLE,call.getString("name","Nota.pdf"));
        startActivityForResult(call,intent,"saveReceiptResult");
    }
    @ActivityCallback private void saveReceiptResult(PluginCall call,ActivityResult result){
        if(call==null)return;
        if(result.getResultCode()!=Activity.RESULT_OK||result.getData()==null||result.getData().getData()==null){call.resolve();return;}
        android.net.Uri uri=result.getData().getData();
        new Thread(()->{
            android.graphics.pdf.PdfDocument pdf=new android.graphics.pdf.PdfDocument();try(
                java.io.OutputStream out=getContext().getContentResolver().openOutputStream(uri,"w")){
                android.text.TextPaint paint=new android.text.TextPaint(android.graphics.Paint.ANTI_ALIAS_FLAG);
                paint.setTextSize(10);paint.setTypeface(android.graphics.Typeface.MONOSPACE);
                String text=call.getString("text","");
                android.text.StaticLayout layout=android.text.StaticLayout.Builder.obtain(text,0,text.length(),paint,202).setIncludePad(false).setLineSpacing(2,1).build();
                for(int i=0,pageNumber=1;i<layout.getLineCount();i+=52,pageNumber++){
                    int top=layout.getLineTop(i),height=layout.getLineTop(Math.min(i+52,layout.getLineCount()))-top;
                    android.graphics.pdf.PdfDocument.Page page=pdf.startPage(new android.graphics.pdf.PdfDocument.PageInfo.Builder(226,height+24,pageNumber).create());
                    android.graphics.Canvas canvas=page.getCanvas();
                    canvas.clipRect(12,12,214,height+12);canvas.translate(12,12-top);layout.draw(canvas);pdf.finishPage(page);
                }
                pdf.writeTo(out);out.flush();
            }catch(Exception e){call.reject("Gagal menyimpan nota.",e);return;}finally{pdf.close();}
            JSObject ok=new JSObject();ok.put("saved",true);call.resolve(ok);
        }).start();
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
