package id.tiomartani.kios;

import android.Manifest;
import android.app.Dialog;
import android.content.Context;
import android.content.pm.PackageManager;
import android.graphics.*;
import android.graphics.drawable.ColorDrawable;
import android.graphics.drawable.GradientDrawable;
import android.media.AudioManager;
import android.media.ToneGenerator;
import android.os.Bundle;
import android.os.SystemClock;
import android.util.Size;
import android.view.*;
import android.widget.*;
import androidx.appcompat.app.AppCompatActivity;
import androidx.camera.core.*;
import androidx.camera.core.resolutionselector.ResolutionSelector;
import androidx.camera.core.resolutionselector.ResolutionStrategy;
import androidx.camera.view.CameraController;
import androidx.camera.view.LifecycleCameraController;
import androidx.camera.view.PreviewView;
import androidx.core.content.ContextCompat;
import androidx.core.view.WindowCompat;
import androidx.core.view.WindowInsetsCompat;
import androidx.core.view.WindowInsetsControllerCompat;
import com.google.mlkit.vision.barcode.*;
import com.google.mlkit.vision.barcode.common.Barcode;
import com.google.mlkit.vision.common.InputImage;
import java.util.List;
import java.util.concurrent.ExecutorService;
import java.util.concurrent.Executors;

final class NativeSaleScannerDialog extends Dialog {
    interface Callback { void code(int id,String value,String format); void confirm(int id,boolean yes); void closed(String reason); }
    private static final int GREEN=0xFF087C49, INK=0xFF152E23, MUTED=0xFF5C7066;
    private final AppCompatActivity host;
    private final Callback callback;
    private final ExecutorService executor=Executors.newSingleThreadExecutor();
    private final boolean sound;
    private final String initialTotal,initialCount;
    private LifecycleCameraController camera;
    private BarcodeScanner detector;
    private PreviewView preview;
    private TextView status, total, count, instruction;
    private LinearLayout statusPanel, confirmRow;
    private Button done, confirmButton, cancelButton, torch;
    private ToneGenerator tone;
    private boolean ended=false, awaiting=false, confirming=false, torchOn=false;
    private int eventId=0;
    private String closeReason="done",candidate="",lastCode="";
    private int candidateFormat,candidateFrames,absentFrames;
    private long candidateAt,absentSince,lastManualZoom,lastWarning;
    private long feedbackAt;

    NativeSaleScannerDialog(AppCompatActivity activity, Callback listener, String total, String count, boolean sound) {
        super(activity);
        host=activity;callback=listener;initialTotal=total;initialCount=count;this.sound=sound;
    }
    private int dp(float val){return Math.round(host.getResources().getDisplayMetrics().density*val);}
    private GradientDrawable shape(int color,float radius){GradientDrawable d=new GradientDrawable();d.setColor(color);d.setCornerRadius(dp(radius));return d;}
    private TextView label(String value,int size,int color,boolean bold){TextView t=new TextView(host);t.setText(value);t.setTextSize(size);t.setTextColor(color);if(bold)t.setTypeface(null,Typeface.BOLD);return t;}
    private Button btn(String value,int color,int textColor){Button b=new Button(host);b.setText(value);b.setTextSize(14);b.setAllCaps(false);b.setTextColor(textColor);b.setMinHeight(dp(42));b.setMinimumHeight(dp(42));b.setMinWidth(0);b.setMinimumWidth(0);b.setPadding(dp(8),0,dp(8),0);b.setBackground(shape(color,10));return b;}
    private LinearLayout vertical(){LinearLayout l=new LinearLayout(host);l.setOrientation(LinearLayout.VERTICAL);return l;}
    private LinearLayout horizontal(){LinearLayout l=new LinearLayout(host);l.setOrientation(LinearLayout.HORIZONTAL);l.setGravity(Gravity.CENTER_VERTICAL);return l;}
    private LinearLayout.LayoutParams lp(int w,int h){return new LinearLayout.LayoutParams(w,h);}
    private void addSpace(LinearLayout l,int h){l.addView(new View(host),lp(1,dp(h)));}
    @Override protected void onCreate(Bundle state){
        super.onCreate(state);
        requestWindowFeature(Window.FEATURE_NO_TITLE);
        setCanceledOnTouchOutside(false);
        setCancelable(true);
        LinearLayout panel=vertical();panel.setPadding(dp(16),dp(12),dp(16),dp(18));panel.setBackground(shape(0xFFF8FBF9,24));
        LinearLayout header=horizontal();
        LinearLayout headline=vertical();
        headline.addView(label("Pindai barang",20,INK,true));
        headline.addView(label("Scan beruntun · kamera belakang",12,MUTED,false));
        header.addView(headline,new LinearLayout.LayoutParams(0,-2,1));
        done=btn("Selesai",GREEN,Color.WHITE);done.setOnClickListener(v->finish("done"));header.addView(done,lp(dp(94),dp(44)));
        panel.addView(header);addSpace(panel,12);
        FrameLayout frame=new FrameLayout(host);frame.setBackground(shape(Color.BLACK,16));frame.setClipToOutline(true);
        preview=new PreviewView(host);preview.setScaleType(PreviewView.ScaleType.FILL_CENTER);preview.setImplementationMode(PreviewView.ImplementationMode.COMPATIBLE);
        frame.addView(preview,new FrameLayout.LayoutParams(-1,-1));
        frame.addView(new Aim(host),new FrameLayout.LayoutParams(-1,-1));
        panel.addView(frame,new LinearLayout.LayoutParams(-1,0,1));
        addSpace(panel,10);
        LinearLayout tools=horizontal();
        for(int i=1;i<=3;i++){final int zoom=i;Button b=btn(i+"×",0xFFE2F1E8,GREEN);LinearLayout.LayoutParams p=new LinearLayout.LayoutParams(0,dp(42),1);p.setMargins(0,0,dp(5),0);tools.addView(b,p);b.setOnClickListener(v->{lastManualZoom=SystemClock.elapsedRealtime();zoom(zoom);});}
        torch=btn("Lampu",0xFFE2F1E8,GREEN);tools.addView(torch,new LinearLayout.LayoutParams(0,dp(42),1.4f));torch.setOnClickListener(v->toggleTorch());
        panel.addView(tools);addSpace(panel,9);
        statusPanel=vertical();statusPanel.setPadding(dp(12),dp(9),dp(12),dp(9));statusPanel.setBackground(shape(0xFFEAF4EE,12));
        status=label("Menyiapkan kamera…",14,INK,true);status.setMaxLines(3);statusPanel.addView(status);
        instruction=label("Sentuh kode untuk fokus. Jauhkan barang setelah terbaca.",11,MUTED,false);statusPanel.addView(instruction);
        confirmRow=horizontal();confirmRow.setPadding(0,dp(8),0,0);
        cancelButton=btn("Batal",0xFFFFFFFF,INK);confirmButton=btn("Ya, tambah",GREEN,Color.WHITE);
        LinearLayout.LayoutParams left=new LinearLayout.LayoutParams(0,dp(42),1);left.setMargins(0,0,dp(6),0);
        confirmRow.addView(cancelButton,left);confirmRow.addView(confirmButton,new LinearLayout.LayoutParams(0,dp(42),1));
        cancelButton.setOnClickListener(v->answer(false));confirmButton.setOnClickListener(v->answer(true));confirmRow.setVisibility(View.GONE);statusPanel.addView(confirmRow);
        panel.addView(statusPanel);addSpace(panel,9);
        LinearLayout cart=horizontal();cart.setBackground(shape(0xFF0D6842,12));cart.setPadding(dp(12),dp(10),dp(12),dp(10));
        LinearLayout c=vertical();c.addView(label("Keranjang",12,0xFFD4EEE0,false));count=label(initialCount,14,Color.WHITE,true);c.addView(count);cart.addView(c,new LinearLayout.LayoutParams(0,-2,1));total=label(initialTotal,19,Color.WHITE,true);total.setGravity(Gravity.END);cart.addView(total,lp(-2,-2));panel.addView(cart);
        setContentView(panel);
        Window w=getWindow();
        if(w!=null){w.setBackgroundDrawable(new ColorDrawable(Color.TRANSPARENT));w.addFlags(WindowManager.LayoutParams.FLAG_DIM_BEHIND|WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON);w.setDimAmount(.48f);w.setGravity(Gravity.BOTTOM);
          int width=Math.min(host.getResources().getDisplayMetrics().widthPixels,dp(520));
          int height=Math.min(Math.round(host.getResources().getDisplayMetrics().heightPixels*.89f),dp(780));
          w.setLayout(width,height);WindowCompat.setDecorFitsSystemWindows(w,true);}
        setOnDismissListener(d->cleanup());
        setOnCancelListener(d->{closeReason="done";});
        if(sound){try{tone=new ToneGenerator(AudioManager.STREAM_MUSIC,100);}catch(Exception ignored){}}
        if(ContextCompat.checkSelfPermission(host,Manifest.permission.CAMERA)!=PackageManager.PERMISSION_GRANTED){setStatus("Izin kamera belum diberikan. Izinkan kamera di pengaturan HP.","error");return;}
        bindCamera();
    }
    @Override protected void onStart(){super.onStart();Window w=getWindow();if(w!=null){w.setLayout(Math.min(host.getResources().getDisplayMetrics().widthPixels,dp(520)),Math.min(Math.round(host.getResources().getDisplayMetrics().heightPixels*.89f),dp(780)));WindowInsetsControllerCompat c=WindowCompat.getInsetsController(w,w.getDecorView());c.setSystemBarsBehavior(WindowInsetsControllerCompat.BEHAVIOR_SHOW_TRANSIENT_BARS_BY_SWIPE);c.hide(WindowInsetsCompat.Type.systemBars());}}
    private void bindCamera(){
        try{
            camera=new LifecycleCameraController(host);camera.setCameraSelector(CameraSelector.DEFAULT_BACK_CAMERA);camera.setEnabledUseCases(CameraController.IMAGE_ANALYSIS);camera.setTapToFocusEnabled(true);camera.setPinchToZoomEnabled(true);
            camera.setImageAnalysisResolutionSelector(new ResolutionSelector.Builder().setResolutionStrategy(new ResolutionStrategy(new Size(1920,1080),ResolutionStrategy.FALLBACK_RULE_CLOSEST_HIGHER_THEN_LOWER)).build());
            BarcodeScannerOptions opts=new BarcodeScannerOptions.Builder().setBarcodeFormats(Barcode.FORMAT_QR_CODE,Barcode.FORMAT_EAN_13,Barcode.FORMAT_EAN_8,Barcode.FORMAT_UPC_A,Barcode.FORMAT_UPC_E,Barcode.FORMAT_CODE_128,Barcode.FORMAT_CODE_39,Barcode.FORMAT_ITF).setZoomSuggestionOptions(new ZoomSuggestionOptions.Builder(r->{if(ended||awaiting||SystemClock.elapsedRealtime()-lastManualZoom<5000)return false;ZoomState state=camera.getZoomState().getValue();if(state==null||Math.abs(state.getZoomRatio()-r)<.15f)return false;zoom(r);return true;}).setMaxSupportedZoomRatio(4f).build()).build();
            detector=BarcodeScanning.getClient(opts);camera.setImageAnalysisAnalyzer(executor,this::analyze);preview.setController(camera);camera.bindToLifecycle(host);setStatus("Siap memindai barang","normal");
        }catch(Exception e){setStatus("Kamera tidak bisa dibuka. Tutup pemindai dan coba lagi.","error");}
    }
    private void zoom(float r){if(camera==null||ended)return;ZoomState z=camera.getZoomState().getValue();if(z==null)return;try{camera.setZoomRatio(Math.max(z.getMinZoomRatio(),Math.min(z.getMaxZoomRatio(),r)));}catch(Exception ignored){}}
    private void toggleTorch(){if(camera==null||ended)return;try{boolean target=!torchOn;com.google.common.util.concurrent.ListenableFuture<Void> f=camera.enableTorch(target);f.addListener(()->{try{f.get();if(!ended){torchOn=target;torch.setText(torchOn?"Lampu ✓":"Lampu");}}catch(Exception e){if(!ended)setStatus("Lampu kamera tidak tersedia.","error");}},ContextCompat.getMainExecutor(host));}catch(Exception ignored){}}
    @androidx.camera.core.ExperimentalGetImage
    private void analyze(ImageProxy frame){
        if(ended||detector==null||frame.getImage()==null){frame.close();return;}
        int rot=frame.getImageInfo().getRotationDegrees(),w=rot==90||rot==270?frame.getHeight():frame.getWidth(),h=rot==90||rot==270?frame.getWidth():frame.getHeight();
        try{detector.process(InputImage.fromMediaImage(frame.getImage(),rot)).addOnSuccessListener(list->accept(list,w,h)).addOnCompleteListener(task->frame.close());}catch(Exception e){frame.close();}
    }
    private String key(String s,int f){String code=s.trim();if(f!=Barcode.FORMAT_QR_CODE){code=code.replaceAll("\\s+","").toUpperCase(java.util.Locale.ROOT);if(code.matches("0[0-9]{12}"))code=code.substring(1);}return (f==Barcode.FORMAT_QR_CODE?"qr:":"bar:")+code;}
    private void accept(List<Barcode> codes,int width,int height){
        if(ended||awaiting||width<=0||height<=0)return;
        long now=SystemClock.elapsedRealtime();
        Barcode match=null;int eligible=0;boolean lastVisible=false;
        for(Barcode b:codes){String v=b.getRawValue();Rect box=b.getBoundingBox();if(v==null||v.isEmpty()||box==null)continue;
            if(key(v,b.getFormat()).equals(lastCode))lastVisible=true;
            double x=(double)box.exactCenterX()/width-.5,y=(double)box.exactCenterY()/height-.5;
            if(Math.abs(x)>.35||Math.abs(y)>.35)continue;eligible++;match=b;
        }
        if(lastVisible){absentSince=0;absentFrames=0;}else if(!lastCode.isEmpty()){
            if(absentSince==0){absentSince=now;absentFrames=1;}else absentFrames++;
            if(absentFrames>=5&&now-absentSince>=1000){lastCode="";absentSince=0;absentFrames=0;}
        }
        if(eligible!=1||match==null){candidate="";candidateFrames=0;if(eligible>1&&now-feedbackAt>1500&&now-lastWarning>1500){lastWarning=now;setStatus("Arahkan satu barcode saja","warning");}return;}
        String value=match.getRawValue(),k=key(value,match.getFormat());int format=match.getFormat();
        if(k.equals(lastCode)){candidate="";candidateFrames=0;return;}
        if(!k.equals(candidate)||candidateFormat!=format||now-candidateAt>900){candidate=k;candidateFormat=format;candidateFrames=1;}else candidateFrames++;
        candidateAt=now;if(candidateFrames<2)return;
        lastCode=k;absentSince=0;absentFrames=0;candidate="";candidateFrames=0;awaiting=true;done.setEnabled(false);setStatus("Memeriksa barang…","normal");
        callback.code(++eventId,value,format==Barcode.FORMAT_QR_CODE?"qr":"barcode");
        final int activeEvent=eventId;
        status.postDelayed(()->{if(!ended&&awaiting&&!confirming&&eventId==activeEvent){done.setEnabled(true);setStatus("Koneksi lambat. Tunggu atau tekan Selesai.","warning");}},12000);
    }
    private void setStatus(String value,String type){
        if(ended)return;int bg=0xFFEAF4EE,fg=INK;
        if("success".equals(type)){bg=0xFFDBF1E3;fg=0xFF11653D;}else if("error".equals(type)){bg=0xFFFFE8E8;fg=0xFFA32428;}else if("warning".equals(type)){bg=0xFFFFF1D3;fg=0xFF81540C;}
        statusPanel.setBackground(shape(bg,12));status.setText(value);status.setTextColor(fg);if("success".equals(type)){status.setAlpha(.45f);status.animate().alpha(1f).setDuration(200).start();}
    }
    void feedback(int id,String message,String type,String cartTotal,String cartCount,String action,String confirmText){
        if(ended||!awaiting||id!=eventId)return;
        total.setText(cartTotal);count.setText(cartCount);feedbackAt=SystemClock.elapsedRealtime();setStatus(message,type);
        if(tone!=null){try{if("success".equals(type))tone.startTone(ToneGenerator.TONE_PROP_BEEP,180);else if("error".equals(type))tone.startTone(ToneGenerator.TONE_PROP_NACK,160);else if("confirm".equals(action))tone.startTone(ToneGenerator.TONE_PROP_ACK,100);}catch(Exception ignored){}}
        if("weight".equals(action)){finish("weight");return;}
        if("confirm".equals(action)){confirming=true;confirmButton.setText(confirmText);confirmRow.setVisibility(View.VISIBLE);instruction.setText("Konfirmasi jumlah sebelum melanjutkan.");return;}
        confirming=false;confirmRow.setVisibility(View.GONE);instruction.setText("Sentuh kode untuk fokus. Jauhkan barang setelah terbaca.");awaiting=false;done.setEnabled(true);
    }
    private void answer(boolean yes){if(ended||!confirming)return;confirming=false;confirmRow.setVisibility(View.GONE);setStatus("Memproses…","normal");callback.confirm(++eventId,yes);}
    void finish(String reason){if(ended)return;closeReason=reason;dismiss();}
    @Override public void onBackPressed(){if(confirming){answer(false);return;}if(!awaiting||done.isEnabled())finish("done");}
    private void cleanup(){
        if(ended)return;ended=true;
        if(camera!=null){try{camera.clearImageAnalysisAnalyzer();camera.unbind();}catch(Exception ignored){}}
        if(detector!=null)detector.close();executor.shutdown();if(tone!=null)tone.release();
        callback.closed(closeReason);
    }
    private final class Aim extends View{
        Paint p=new Paint(Paint.ANTI_ALIAS_FLAG);Aim(Context c){super(c);setClickable(false);}
        @Override protected void onDraw(Canvas canvas){float w=getWidth(),h=getHeight(),rw=Math.min(w*.86f,h*1.25f),rh=Math.min(h*.66f,rw*.68f),cx=w/2,cy=h/2;RectF r=new RectF(cx-rw/2,cy-rh/2,cx+rw/2,cy+rh/2);p.setColor(0x48000000);p.setStyle(Paint.Style.FILL);canvas.drawRect(0,0,w,r.top,p);canvas.drawRect(0,r.bottom,w,h,p);canvas.drawRect(0,r.top,r.left,r.bottom,p);canvas.drawRect(r.right,r.top,w,r.bottom,p);p.setColor(0xFF7DF4B2);p.setStrokeWidth(dp(3));p.setStrokeCap(Paint.Cap.ROUND);float a=dp(25);canvas.drawLine(r.left,r.top,r.left+a,r.top,p);canvas.drawLine(r.left,r.top,r.left,r.top+a,p);canvas.drawLine(r.right,r.top,r.right-a,r.top,p);canvas.drawLine(r.right,r.top,r.right,r.top+a,p);canvas.drawLine(r.left,r.bottom,r.left+a,r.bottom,p);canvas.drawLine(r.left,r.bottom,r.left,r.bottom-a,p);canvas.drawLine(r.right,r.bottom,r.right-a,r.bottom,p);canvas.drawLine(r.right,r.bottom,r.right,r.bottom-a,p);}
    }
}
