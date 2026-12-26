package id.tiomartani.kios;

import android.Manifest;
import android.content.Intent;
import android.content.pm.PackageManager;
import android.content.Context;
import android.graphics.Canvas;
import android.graphics.Color;
import android.graphics.Paint;
import android.graphics.Rect;
import android.graphics.RectF;
import android.graphics.Typeface;
import android.graphics.drawable.GradientDrawable;
import android.os.Bundle;
import android.os.SystemClock;
import android.util.Size;
import android.view.Gravity;
import android.view.View;
import android.view.WindowManager;
import android.widget.FrameLayout;
import android.widget.LinearLayout;
import android.widget.TextView;
import android.widget.Button;

import androidx.appcompat.app.AppCompatActivity;
import androidx.camera.core.CameraSelector;
import androidx.camera.core.ImageProxy;
import androidx.camera.core.ZoomState;
import androidx.camera.core.resolutionselector.ResolutionSelector;
import androidx.camera.core.resolutionselector.ResolutionStrategy;
import androidx.camera.view.CameraController;
import androidx.camera.view.LifecycleCameraController;
import androidx.camera.view.PreviewView;
import androidx.core.app.ActivityCompat;
import androidx.core.content.ContextCompat;
import androidx.core.view.WindowCompat;
import androidx.core.view.WindowInsetsCompat;
import androidx.core.view.WindowInsetsControllerCompat;

import com.google.mlkit.vision.barcode.BarcodeScanner;
import com.google.mlkit.vision.barcode.BarcodeScannerOptions;
import com.google.mlkit.vision.barcode.BarcodeScanning;
import com.google.mlkit.vision.barcode.ZoomSuggestionOptions;
import com.google.mlkit.vision.barcode.common.Barcode;
import com.google.mlkit.vision.common.InputImage;
import com.google.common.util.concurrent.ListenableFuture;

import java.util.List;
import java.util.Locale;
import java.util.concurrent.ExecutorService;
import java.util.concurrent.Executors;
import java.util.concurrent.atomic.AtomicBoolean;

public class NativeScannerActivity extends AppCompatActivity {
    private static final int CAMERA_REQUEST = 304;
    private final AtomicBoolean completed = new AtomicBoolean(false);
    private final ExecutorService analysisExecutor = Executors.newSingleThreadExecutor();
    private LifecycleCameraController camera;
    private BarcodeScanner detector;
    private PreviewView preview;
    private TextView status;
    private Button torch;
    private boolean torchOn;
    private long lastManualZoom;
    private float currentZoom = 1f;
    private String candidateCode = "";
    private int candidateFormat;
    private long candidateTime;
    private int candidateFrames;
    private long lastReadError;

    @Override public void onCreate(Bundle savedInstanceState) {
        super.onCreate(savedInstanceState);
        getWindow().addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON);
        immersive();
        renderScanner();
        if (ContextCompat.checkSelfPermission(this, Manifest.permission.CAMERA) == PackageManager.PERMISSION_GRANTED) bindCamera();
        else ActivityCompat.requestPermissions(this, new String[]{Manifest.permission.CAMERA}, CAMERA_REQUEST);
    }

    private void immersive() {
        WindowCompat.setDecorFitsSystemWindows(getWindow(), false);
        WindowInsetsControllerCompat controller = WindowCompat.getInsetsController(getWindow(), getWindow().getDecorView());
        controller.setSystemBarsBehavior(WindowInsetsControllerCompat.BEHAVIOR_SHOW_TRANSIENT_BARS_BY_SWIPE);
        controller.hide(WindowInsetsCompat.Type.systemBars());
    }
    @Override public void onWindowFocusChanged(boolean hasFocus) {
        super.onWindowFocusChanged(hasFocus);
        if (hasFocus) immersive();
    }

    private int dp(float v) { return Math.round(v * getResources().getDisplayMetrics().density); }
    private GradientDrawable pill(int color, int radius) {
        GradientDrawable bg = new GradientDrawable();
        bg.setColor(color); bg.setCornerRadius(dp(radius));
        return bg;
    }
    private TextView text(String value, float size, boolean bold) {
        TextView v = new TextView(this); v.setText(value); v.setTextColor(Color.WHITE);
        v.setTextSize(size);
        if (bold) v.setTypeface(null, Typeface.BOLD);
        return v;
    }
    private Button button(String title) {
        Button b = new Button(this);
        b.setText(title); b.setTextColor(Color.WHITE); b.setTextSize(14); b.setAllCaps(false);
        b.setMinHeight(dp(44)); b.setMinimumHeight(dp(44)); b.setMinWidth(dp(44)); b.setPadding(dp(12),0,dp(12),0);
        b.setBackground(pill(0xDD173F2D, 12)); return b;
    }
    private void renderScanner() {
        FrameLayout root = new FrameLayout(this); root.setBackgroundColor(Color.BLACK);
        preview = new PreviewView(this); preview.setScaleType(PreviewView.ScaleType.FILL_CENTER);
        preview.setImplementationMode(PreviewView.ImplementationMode.COMPATIBLE);
        root.addView(preview, new FrameLayout.LayoutParams(-1,-1));
        View reticle = new Reticle(this); root.addView(reticle,new FrameLayout.LayoutParams(-1,-1));
        reticle.setClickable(false); reticle.setImportantForAccessibility(View.IMPORTANT_FOR_ACCESSIBILITY_NO);

        LinearLayout top = new LinearLayout(this); top.setOrientation(LinearLayout.HORIZONTAL); top.setGravity(Gravity.CENTER_VERTICAL);
        top.setPadding(dp(16),dp(12),dp(16),dp(12)); top.setBackground(pill(0xC916251C,14));
        Button close = button("Tutup"); close.setContentDescription("Tutup pemindai"); close.setOnClickListener(v -> cancelScan());
        top.addView(close,new LinearLayout.LayoutParams(-2,dp(44)));
        TextView title=text("Pindai QR / barcode",17,true); title.setPadding(dp(12),0,dp(8),0);
        top.addView(title,new LinearLayout.LayoutParams(0,-2,1));
        FrameLayout.LayoutParams tp=new FrameLayout.LayoutParams(-1,-2,Gravity.TOP);tp.setMargins(dp(12),dp(32),dp(12),0);root.addView(top,tp);

        LinearLayout bottom = new LinearLayout(this); bottom.setOrientation(LinearLayout.VERTICAL);bottom.setPadding(dp(14),dp(12),dp(14),dp(14));bottom.setBackground(pill(0xE6192921,16));
        status=text("Menyiapkan kamera…",14,true);status.setGravity(Gravity.CENTER);bottom.addView(status,new LinearLayout.LayoutParams(-1,-2));
        LinearLayout controls = new LinearLayout(this); controls.setGravity(Gravity.CENTER);controls.setPadding(0,dp(10),0,dp(8));
        for(int z=1;z<=3;z++){
            final int wanted=z;Button b=button(z+"×"); b.setContentDescription("Zoom "+z+" kali");
            LinearLayout.LayoutParams lp=new LinearLayout.LayoutParams(0,dp(46),1);lp.setMargins(dp(3),0,dp(3),0);controls.addView(b,lp);
            b.setOnClickListener(v->{lastManualZoom=SystemClock.elapsedRealtime();applyZoom(wanted);});
        }
        torch=button("Lampu");torch.setContentDescription("Nyalakan atau matikan lampu kamera");
        LinearLayout.LayoutParams tlp=new LinearLayout.LayoutParams(0,dp(46),1.25f);tlp.setMargins(dp(3),0,dp(3),0);controls.addView(torch,tlp);
        torch.setOnClickListener(v->toggleTorch());bottom.addView(controls,new LinearLayout.LayoutParams(-1,-2));
        TextView note=text("Sentuh kode untuk fokus · Gunakan zoom jika kode kecil",12,false);note.setGravity(Gravity.CENTER);bottom.addView(note,new LinearLayout.LayoutParams(-1,-2));
        FrameLayout.LayoutParams bp=new FrameLayout.LayoutParams(-1,-2,Gravity.BOTTOM);bp.setMargins(dp(12),0,dp(12),dp(20));root.addView(bottom,bp);
        setContentView(root);
    }

    private void bindCamera() {
        if (completed.get() || camera != null) return;
        try {
            camera = new LifecycleCameraController(this);
            camera.setCameraSelector(CameraSelector.DEFAULT_BACK_CAMERA);
            camera.setEnabledUseCases(CameraController.IMAGE_ANALYSIS);
            camera.setPinchToZoomEnabled(true);
            camera.setTapToFocusEnabled(true);
            camera.setImageAnalysisResolutionSelector(new ResolutionSelector.Builder()
                .setResolutionStrategy(new ResolutionStrategy(new Size(1920,1080), ResolutionStrategy.FALLBACK_RULE_CLOSEST_HIGHER_THEN_LOWER))
                .build());
            BarcodeScannerOptions options = new BarcodeScannerOptions.Builder()
                .setBarcodeFormats(Barcode.FORMAT_QR_CODE, Barcode.FORMAT_EAN_13, Barcode.FORMAT_EAN_8, Barcode.FORMAT_UPC_A, Barcode.FORMAT_UPC_E, Barcode.FORMAT_CODE_128, Barcode.FORMAT_CODE_39, Barcode.FORMAT_ITF)
                .setZoomSuggestionOptions(new ZoomSuggestionOptions.Builder(ratio -> suggestZoom(ratio)).setMaxSupportedZoomRatio(4f).build())
                .build();
            detector = BarcodeScanning.getClient(options);
            camera.setImageAnalysisAnalyzer(analysisExecutor, this::analyze);
            preview.setController(camera);
            camera.bindToLifecycle(this);
            camera.getZoomState().observe(this, state -> {
                if (state != null) currentZoom = state.getZoomRatio();
            });
            status.setText("Arahkan satu kode ke tengah bingkai");
        } catch (Exception ex) { failScan("Kamera tidak dapat dibuka. Periksa izin kamera dan coba lagi."); }
    }

    private boolean suggestZoom(float ratio) {
        if (completed.get() || camera == null || SystemClock.elapsedRealtime() - lastManualZoom < 5000) return false;
        ZoomState zs = camera.getZoomState().getValue();
        if (zs == null) return false;
        float target = Math.max(zs.getMinZoomRatio(), Math.min(Math.min(zs.getMaxZoomRatio(), 4f), ratio));
        if (Math.abs(target - currentZoom) < 0.12f) return false;
        applyZoom(target);
        return true;
    }

    private void applyZoom(float wanted) {
        if (camera == null || completed.get()) return;
        ZoomState zs = camera.getZoomState().getValue();
        if (zs == null) {status.setText("Kamera sedang menyiapkan zoom…");return;}
        float ratio = Math.max(zs.getMinZoomRatio(), Math.min(zs.getMaxZoomRatio(), wanted));
        try{
            ListenableFuture<Void> f=camera.setZoomRatio(ratio);
            f.addListener(()->{try{f.get();if(!completed.get())status.setText(String.format(Locale.US,"Zoom %.1f× · arahkan kode ke tengah",ratio));}catch(Exception e){if(!completed.get())status.setText("Zoom tidak tersedia pada kamera ini");}},ContextCompat.getMainExecutor(this));
        }catch(Exception e){status.setText("Zoom tidak tersedia pada kamera ini");}
    }

    private void toggleTorch() {
        if (camera == null || completed.get()) return;
        final boolean requested=!torchOn;
        try{
            ListenableFuture<Void> f=camera.enableTorch(requested);
            f.addListener(()->{try{f.get();torchOn=requested;torch.setText(torchOn?"Lampu ✓":"Lampu");}catch(Exception e){status.setText("Lampu tidak tersedia pada kamera ini");}},ContextCompat.getMainExecutor(this));
        }catch(Exception e){status.setText("Lampu tidak tersedia pada kamera ini");}
    }

    @androidx.camera.core.ExperimentalGetImage
    private void analyze(ImageProxy frame) {
        if (completed.get() || detector == null || frame.getImage() == null) {frame.close();return;}
        final int rotation = frame.getImageInfo().getRotationDegrees();
        final int w = rotation==90||rotation==270 ? frame.getHeight() : frame.getWidth();
        final int h = rotation==90||rotation==270 ? frame.getWidth() : frame.getHeight();
        try {
            detector.process(InputImage.fromMediaImage(frame.getImage(),rotation))
                .addOnSuccessListener(barcodes -> acceptCandidate(barcodes,w,h))
                .addOnFailureListener(e -> {long now=SystemClock.elapsedRealtime();if(!completed.get()&&now-lastReadError>2500){lastReadError=now;status.setText("Belum terbaca · sentuh kode untuk fokus");}})
                .addOnCompleteListener(task -> frame.close());
        } catch (Exception e) {frame.close();}
    }

    private void acceptCandidate(List<Barcode> found, int width, int height) {
        if (completed.get()||width<=0||height<=0)return;
        Barcode selected=null;double best=Double.MAX_VALUE;int eligible=0;
        for(Barcode b: found){
            String code=b.getRawValue();Rect box=b.getBoundingBox();if(code==null||code.isEmpty()||box==null)continue;
            double x=(double)box.exactCenterX()/width-.5, y=(double)box.exactCenterY()/height-.5;
            if(Math.abs(x)>.32||Math.abs(y)>.30)continue;
            eligible++;double distance=x*x+y*y;
            if(distance<best){best=distance;selected=b;}
        }
        if(eligible>1){candidateCode="";candidateFrames=0;status.setText("Ada beberapa kode · arahkan satu kode saja");return;}
        if(selected==null){candidateCode="";candidateFrames=0;return;}
        long now=SystemClock.elapsedRealtime();String value=selected.getRawValue();int format=selected.getFormat();
        if(!value.equals(candidateCode)||format!=candidateFormat||now-candidateTime>900){candidateCode=value;candidateFormat=format;candidateFrames=1;}
        else candidateFrames++;
        candidateTime=now;
        if(candidateFrames>=2&&completed.compareAndSet(false,true)){
            Intent result=new Intent();result.putExtra("code",value);result.putExtra("format",format==Barcode.FORMAT_QR_CODE?"qr":"barcode");setResult(RESULT_OK,result);finish();
        }
    }

    @Override public void onRequestPermissionsResult(int requestCode,String[] permissions,int[] grants){
        super.onRequestPermissionsResult(requestCode,permissions,grants);
        if(requestCode==CAMERA_REQUEST){if(grants.length>0&&grants[0]==PackageManager.PERMISSION_GRANTED)bindCamera();else failScan("Izin kamera belum diberikan. Izinkan kamera di setelan aplikasi.");}
    }
    private void failScan(String message){if(completed.compareAndSet(false,true)){Intent result=new Intent();result.putExtra("error",message);setResult(RESULT_CANCELED,result);finish();}}
    private void cancelScan(){if(completed.compareAndSet(false,true)){setResult(RESULT_CANCELED);finish();}}
    @Override public void onBackPressed(){cancelScan();}
    @Override protected void onDestroy(){
        completed.set(true);
        if(camera!=null){try{camera.clearImageAnalysisAnalyzer();camera.unbind();}catch(Exception ignored){}}
        if(detector!=null)detector.close();analysisExecutor.shutdown();super.onDestroy();
    }

    private class Reticle extends View {
        private final Paint paint=new Paint(Paint.ANTI_ALIAS_FLAG);
        Reticle(Context c){super(c);}
        @Override protected void onDraw(Canvas canvas){
            super.onDraw(canvas);
            float w=getWidth(),h=getHeight(),rw=Math.min(w*.84f,h*.55f),rh=rw*.86f,cx=w/2f,cy=h*.47f;
            RectF r=new RectF(cx-rw/2,cy-rh/2,cx+rw/2,cy+rh/2);
            paint.setColor(0x37000000);paint.setStyle(Paint.Style.FILL);
            canvas.drawRect(0,0,w,r.top,paint);canvas.drawRect(0,r.bottom,w,h,paint);canvas.drawRect(0,r.top,r.left,r.bottom,paint);canvas.drawRect(r.right,r.top,w,r.bottom,paint);
            paint.setColor(0xFF70E8AD);paint.setStrokeWidth(dp(3.5f));paint.setStrokeCap(Paint.Cap.ROUND);
            float len=dp(28);
            canvas.drawLine(r.left,r.top,r.left+len,r.top,paint);canvas.drawLine(r.left,r.top,r.left,r.top+len,paint);
            canvas.drawLine(r.right,r.top,r.right-len,r.top,paint);canvas.drawLine(r.right,r.top,r.right,r.top+len,paint);
            canvas.drawLine(r.left,r.bottom,r.left+len,r.bottom,paint);canvas.drawLine(r.left,r.bottom,r.left,r.bottom-len,paint);
            canvas.drawLine(r.right,r.bottom,r.right-len,r.bottom,paint);canvas.drawLine(r.right,r.bottom,r.right,r.bottom-len,paint);
        }
    }
}
