const {chromium}=require('playwright'),fs=require('fs'),assert=require('node:assert/strict');
(async()=>{let b=await chromium.launch({executablePath:'/usr/bin/google-chrome',args:['--no-sandbox']});try{
let p=await b.newPage({viewport:{width:360,height:740}}),errors=[];
p.on('pageerror',e=>errors.push(e.message));
await p.route('**/*',r=>r.request().url()==='http://localhost/'?r.fulfill({contentType:'text/html',body:fs.readFileSync('index.html','utf8')}):r.abort());
await p.goto('http://localhost/');
console.log(errors)
const output=(await p.evaluate(async()=>{
currentUser={id:'demo',user_metadata:{}};showCategories();const d=document.querySelector('dialog.category-dialog');d.querySelector('input').value='   Teh   Hijau  ';d.querySelector('button').click();let cat=$('productCategory').value;
const host=document.createElement('div');document.body.append(host);
drawFinanceComparison(host,{daily:[{date:'2026-12-01',revenue:100,hpp:80,profit:20},{date:'2026-12-02',revenue:10,hpp:50,profit:-40}]},{from:'2026-12-01',to:'2026-12-02'});
const result=[cat,categoryNames().includes('Teh Hijau'),host.querySelector('[data-dot="profit"]').style.background,host.querySelectorAll('.compare-path').length,host.querySelector('linearGradient')?.id,host.querySelector('.compare-path').getAttribute('stroke-width'),['1e3','1,234.56','Rp10abc','Rp 12.345,67','2.000'].map(parseImportedPrice)];
openPhotoSearch();let release,stopped=false;Object.defineProperty(navigator,'mediaDevices',{value:{getUserMedia:()=>new Promise(resolve=>release=resolve)}});let cam=startPhotoCamera();closePhotoSearch();release({getTracks:()=>[{stop:()=>stopped=true}]});await cam;return [...result,stopped];
}));console.log(output);assert.deepEqual(errors,[]);assert.equal(output[0],'Teh Hijau');assert.equal(output[1],true);assert.equal(output[2],'rgb(179, 64, 55)');assert.equal(output[3],3);assert.ok(output[4]);assert.equal(output[5],'1.7');assert.deepEqual(output[6],[null,null,null,12345.67,2000]);assert.equal(output[7],true)
}finally{await b.close()}})().catch(e=>{console.error(e);process.exitCode=1});
