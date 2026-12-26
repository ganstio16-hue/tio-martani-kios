import { cp, mkdir, readFile, writeFile } from 'node:fs/promises';
import { resolve } from 'node:path';
const base=resolve(import.meta.dirname,'..');
const app=resolve(base,'android/app');
const target=resolve(app,'src/main/java/id/tiomartani/kios');
await mkdir(target,{recursive:true});
for(const file of ['MainActivity.java','NativeBarcodePlugin.java','NativeScannerActivity.java']) await cp(resolve(base,'android-native',file),resolve(target,file));
const gradle=resolve(app,'build.gradle');
let g=await readFile(gradle,'utf8');
const deps=["androidx.camera:camera-camera2:1.4.2","androidx.camera:camera-lifecycle:1.4.2","androidx.camera:camera-view:1.4.2","com.google.mlkit:barcode-scanning:17.3.0"];
for(const dep of deps) if(!g.includes(dep))g=g.replace(/dependencies\s*\{/,m=>m+"\n    implementation '"+dep+"'");
g=g.replace(/versionCode\s+\d+/,'versionCode 27').replace(/versionName\s+"[^"]+"/,'versionName "2.6.1"');
await writeFile(gradle,g);
const manifest=resolve(app,'src/main/AndroidManifest.xml');
let m=await readFile(manifest,'utf8');
if(!m.includes('android.permission.CAMERA'))m=m.replace('<application','<uses-permission android:name="android.permission.CAMERA" />\n    <uses-feature android:name="android.hardware.camera" android:required="false" />\n    <application');
if(!m.includes('.NativeScannerActivity'))m=m.replace('</application>','<activity android:name=".NativeScannerActivity" android:exported="false" android:screenOrientation="portrait" android:theme="@style/AppTheme.NoActionBar" />\n    </application>');
m=m.replace('android:allowBackup="true"','android:allowBackup="false"');
m=m.replace(/android:icon="[^"]+"/,'android:icon="@drawable/kasir_launcher"').replace(/android:roundIcon="[^"]+"/,'android:roundIcon="@drawable/kasir_launcher"');
await writeFile(manifest,m);
const drawable=resolve(app,'src/main/res/drawable');
await mkdir(drawable,{recursive:true});
await cp(resolve(base,'icons/adn-launcher.png'),resolve(drawable,'kasir_launcher.png'));

const strings=resolve(app,'src/main/res/values/strings.xml');
let labels=await readFile(strings,'utf8');
labels=labels.replace(/(<string name="app_name">)[^<]*(<\/string>)/,'$1ADN Cashier$2')
  .replace(/(<string name="title_activity_main">)[^<]*(<\/string>)/,'$1ADN Cashier$2');
await writeFile(strings,labels);
