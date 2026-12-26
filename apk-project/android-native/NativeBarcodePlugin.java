package id.tiomartani.kios;

import android.app.Activity;
import android.content.Intent;
import androidx.activity.result.ActivityResult;
import com.getcapacitor.JSObject;
import com.getcapacitor.Plugin;
import com.getcapacitor.PluginCall;
import com.getcapacitor.PluginMethod;
import com.getcapacitor.annotation.ActivityCallback;
import com.getcapacitor.annotation.CapacitorPlugin;

@CapacitorPlugin(name = "NativeBarcode")
public class NativeBarcodePlugin extends Plugin {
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
