import { cp, mkdir, readFile, writeFile } from 'node:fs/promises';
import { resolve } from 'node:path';
const base=resolve(import.meta.dirname,'..');
const root=resolve(base,'..');
const web=resolve(base,'www');
await mkdir(resolve(web,'vendor'),{recursive:true});
for (const asset of ['manifest.webmanifest','icons','sw.js']) {
  await cp(resolve(base,asset),resolve(web,asset),{recursive:true});
}
let html=await readFile(resolve(root,'index.html'),'utf8');
for(const [url,file,dest] of [
  ['https://cdn.jsdelivr.net/npm/@supabase/supabase-js@2.121.0/dist/umd/supabase.js','@supabase/supabase-js/dist/umd/supabase.js','supabase.js'],
  ['https://cdn.jsdelivr.net/npm/xlsx@0.18.5/dist/xlsx.full.min.js','xlsx/dist/xlsx.full.min.js','xlsx.full.min.js'],
  ['https://unpkg.com/html5-qrcode@2.3.8','html5-qrcode/html5-qrcode.min.js','html5-qrcode.min.js'],
]){
  if(!html.includes(url))throw new Error('Script source not found: '+url);
  html=html.replace(url,'./vendor/'+dest);
  await cp(resolve(base,'node_modules',file),resolve(web,'vendor',dest));
}
await cp(resolve(base,'scripts/ota.js'),resolve(web,'ota.js'));
await writeFile(resolve(web,'bundled.html'),html.replace('</head>','<script src="./ota.js"></script></head>'));
await writeFile(resolve(web,'index.html'),'<!doctype html><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1"><title>ADN Cashier</title><body><script src="./ota.js"></script></body>');
