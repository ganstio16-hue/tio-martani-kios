const assert=require('node:assert/strict'),fs=require('node:fs'),vm=require('node:vm'),path=require('node:path');
const html=fs.readFileSync(path.join(__dirname,'../index.html'),'utf8');
const script=html.split('<script>').pop().split('</script>')[0];
assert.doesNotMatch(html,/saleScanQtyForm|scanQtyEditing|saleScanProductId|scanQuantityInputValue|setScannerQuantity|scanEditWeight|scanQtyMinus|scanQtyPlus|scanQtyApply|stepScannerQty|saleScanQuantity/);
assert.match(html,/data-sale-product-quantity/);assert.match(html,/data-sale-step/);assert.match(html,/confirmRepeatSaleScan/);
new Function(script);
const section=(a,b)=>{const i=script.indexOf(a),j=script.indexOf(b,i+1);assert.ok(i>=0&&j>i,a);return script.slice(i,j);};
const source=[
 section('    function normalizeBarcode(','    function sameSaleScanBlocked(').split('    function findProductByCode')[0].split('    async function findProductByCode')[0],
 section('    function sameSaleScanBlocked(','    async function stopBarcodeScanner('),
 section('    async function handleBarcodeValue(','    function responsiveBarcodeBox('),
 section('    function saleCartDraftKey(','    function renderSaleCart('),
 section('    async function fetchAllSalesReportRows(','    async function loadSalesReportData('),
].join('\n');
const store=new Map(),elements=new Map();
function $(id){if(!elements.has(id)){const state=new Set();elements.set(id,{value:'',disabled:false,textContent:'',classList:{contains:c=>state.has(c),add:c=>state.add(c),remove:c=>state.delete(c),toggle:(c,v)=>v?state.add(c):state.delete(c)},focus(){},blur(){}});}return elements.get(id);}
let notices=[],catalog=[{id:'a',name:'Sabun',unit:'pcs',selling_price:5000},{id:'b',name:'Beras',unit:'kg',selling_price:20000}];
const ctx=vm.createContext({$,console,Map,Set,Number,JSON,LOCAL_PREVIEW:true,currentUser:{id:'owner'},products:catalog,saleCart:[],saleCartDraftOwner:null,
 scannerSession:1,lastSaleCameraCode:'',saleScanRelease:{since:null,last:null,count:0},scannerWeightPending:null,repeatSaleScanPending:null,scanAudioContext:null,navigator:{},scannerTarget:'saleProductSearch',scannerTargetInputId:'productCode',scannerTargetTypeId:'productCodeType',quantityStepForUnit:()=>1,barcodeScanHandled:false,lastBarcodeAttemptCode:'',
 isFractionalUnit:u=>u==='kg',isWeightUnit:u=>u==='kg',formatQuantity:String,formatWeight:String,money:String,getSaleItemPricing:item=>({total:item.quantity*item.product.selling_price,complete:true}),inventoryEnabled:p=>!!p.inventory,inventoryFifoAvailable:true,parseQuantityInput:(raw)=>{const q=Number(raw);if(!Number.isInteger(q)||q<0)throw Error('invalid');return q;},renderSaleCart(){},renderSaleProductResults(){},
 saleScanIsOpen:g=>g===ctx.scannerSession&&!$('scannerBackdrop').classList.contains('hidden'),
 setSaleScanLock:code=>{ctx.lock=code},setBarcodeScannerStatus:m=>notices.push(m),
 findProductByCodeAsync:async code=>catalog.find(x=>x.id===code.toLowerCase()),
 addToSaleCart:id=>{const item=ctx.saleCart.find(x=>x.product_id===id);if(item)item.quantity++;else ctx.saleCart.push({product_id:id,product:catalog.find(x=>x.id===id),quantity:1});return true;},
 stopBarcodeScanner:async()=>{ctx.scannerSession++;$('scannerBackdrop').classList.add('hidden')},
 notify:m=>notices.push(m),
 localStorage:{getItem:k=>store.get(k)||null,setItem:(k,v)=>store.set(k,v),removeItem:k=>store.delete(k)}
});
vm.runInContext(source,ctx);
assert.equal(ctx.sameSaleScanBlocked('123','123'),true);
assert.equal(ctx.sameSaleScanBlocked('0123456789012','123456789012'),true);
assert.equal(ctx.sameSaleScanBlocked('ABC','DEF'),false);
assert.equal(ctx.canProcessSaleScan('123','123',false,false),false);
assert.equal(ctx.canProcessSaleScan('123','',false,false),true);
assert.equal(ctx.canProcessSaleScan('456','123',true,false),false);
assert.equal(ctx.canProcessSaleScan('456','123',false,true),false);
(async()=>{
 await ctx.handleBarcodeValue('a','saleProductSearch',false,'barcode',1);
 assert.equal(ctx.saleCart[0].quantity,1);
 assert.equal(ctx.scannerSession,1);assert.equal($('scannerBackdrop').classList.contains('hidden'),false);
 await ctx.handleBarcodeValue('a','saleProductSearch',false,'barcode',0);
 assert.equal(ctx.saleCart[0].quantity,1);
 let finishLookup;ctx.findProductByCodeAsync=()=>new Promise(resolve=>{finishLookup=resolve});
 const oldScan=ctx.handleBarcodeValue('a','saleProductSearch',false,'barcode',1);
 ctx.scannerSession=2;finishLookup(catalog[0]);await oldScan;
 assert.equal(ctx.saleCart[0].quantity,1);
 ctx.findProductByCodeAsync=async code=>catalog.find(x=>x.id===code.toLowerCase());ctx.scannerSession=1;
 await ctx.handleBarcodeValue('a','saleProductSearch',false,'barcode',1);
 assert.equal(ctx.saleCart[0].quantity,1);assert.equal(ctx.repeatSaleScanPending.id,'a');assert.equal($('repeatSaleScanPanel').classList.contains('hidden'),false);
 await ctx.handleBarcodeValue('b','saleProductSearch',false,'barcode',1);assert.equal(ctx.saleCart.length,1);
 ctx.resolveRepeatSaleScan(false);assert.equal(ctx.saleCart[0].quantity,1);assert.match(notices.at(-1),/Batal/);
 await ctx.handleBarcodeValue('a','saleProductSearch',false,'barcode',1);
 ctx.resolveRepeatSaleScan(true);ctx.resolveRepeatSaleScan(true);assert.equal(ctx.saleCart[0].quantity,2);assert.equal(ctx.repeatSaleScanPending,null);
 await ctx.handleBarcodeValue('a','saleProductSearch',false,'barcode',1);
 ctx.addToSaleCart=()=>false;ctx.resolveRepeatSaleScan(true);
 assert.equal(ctx.saleCart[0].quantity,2);assert.match(notices.at(-1),/Gagal ditambahkan/);
 assert.equal($('saleScanResult').classList.contains('hidden'),true);
 ctx.addToSaleCart=id=>true;ctx.showSaleScanResult('a');assert.equal($('saleScanResultName').textContent,'Sabun');
 assert.match($('saleScanResultSummary').textContent,/Di keranjang: 2 pcs/);
 let r={since:null,last:null,count:0};for(let i=0;i<13;i++){const a=ctx.advanceSaleScanRelease(r,100*i);r=a.state;assert.equal(a.released,i===12);}
 assert.equal(ctx.advanceSaleScanRelease(r,2000).released,false);
 ctx.scannerWeightPending={id:'b',generation:1};ctx.finishScannerWeight(false);assert.match(notices.at(-1),/Batal timbang/);
 ctx.saleCart.push({product_id:'b',product:catalog[1],quantity:1.25});
 await ctx.handleBarcodeValue('b','saleProductSearch',false,'barcode',1);assert.equal(ctx.repeatSaleScanPending.id,'b');assert.match($('confirmRepeatSaleScan').textContent,/ubah berat/);
 ctx.resolveRepeatSaleScan(false);assert.equal(ctx.saleCart[1].quantity,1.25);
 let weightOpened=0;ctx.addToSaleCart=(id,cb)=>{assert.equal(id,'b');assert.equal(typeof cb,'function');weightOpened++;return true;};
 await ctx.handleBarcodeValue('b','saleProductSearch',false,'barcode',1);ctx.resolveRepeatSaleScan(true);assert.equal(weightOpened,1);assert.equal(ctx.saleCart[1].quantity,1.25);
 ctx.scannerWeightPending={id:'b',generation:1};ctx.finishScannerWeight(true);assert.equal($('saleScanResultName').textContent,'Beras');assert.match(notices.at(-1),/Berat disimpan/);
 // Registration scanner is not a sale and must not show the repeat panel or play checkout audio.
 const audioNotes=[];ctx.scanAudioContext={state:'running',currentTime:0,destination:{},createOscillator:()=>({frequency:{},connect(){},start(){audioNotes.push(this.frequency.value)},stop(){}}),createGain:()=>({gain:{setValueAtTime(){},linearRampToValueAtTime(){},exponentialRampToValueAtTime(){}},connect(){}})};
 $('scanSoundEnabled').checked=true;ctx.playScanFeedback(true);assert.deepEqual(audioNotes,[2450]);ctx.playScanFeedback('confirm');assert.deepEqual(audioNotes,[2450,1200,1500]);
 ctx.scannerTarget='productCodeInput';ctx.playScanFeedback(true);assert.equal(audioNotes.length,3);
 await ctx.handleBarcodeValue('a','productCodeInput',false,'barcode',1);assert.equal($('productCode').value,'A');assert.equal(ctx.repeatSaleScanPending,null);assert.equal(ctx.saleCart[0].quantity,2);
 store.set('tmk.cart.v1.test.owner',JSON.stringify([{product_id:'a',quantity:3,unit:'pcs'},{product_id:'b',quantity:1.25,unit:'kg'},{product_id:'missing',quantity:2,unit:'pcs'}]));
 ctx.restoreSaleCartDraft();assert.equal(ctx.saleCart.length,2);assert.equal(ctx.saleCart[1].quantity,1.25);
 assert.equal(ctx.hydrateSaleCartDraft([{product_id:'a',quantity:1.5,unit:'pcs'}],catalog).items.length,0);
 ctx.products=[{...catalog[0],selling_price:6000},catalog[1]];
 ctx.restoreSaleCartDraft();assert.equal(ctx.saleCart[0].unit_price,6000);assert.equal(ctx.saleCart[0].quantity,3);
 ctx.persistSaleCartDraft();assert.equal(JSON.parse(store.get('tmk.cart.v1.test.owner')).length,2);
 ctx.clearCommittedCart();assert.equal(ctx.saleCart.length,0);assert.equal(store.has('tmk.cart.v1.test.owner'),false);
 assert.equal(ctx.saleCartDraftKey('another'), 'tmk.cart.v1.test.another');
 const all=Array.from({length:1501},(_,i)=>({id:i}));
 const rows=await ctx.fetchAllSalesReportRows(()=>({range:async(a,b)=>({data:all.slice(a,b+1)})}));
 assert.equal(rows.length,1501);assert.equal(rows[1500].id,1500);
 console.log('OK: konfirmasi scan ulang, batal/ya, klik ganda, suara kasir saja, barcode sama dikunci dan siap setelah 1,2 detik tanpa deteksi, jumlah hanya di kasir, feedback timbang, pemindaian tidak menutup kamera, sesi lama ditolak, stok gagal, keranjang per owner, harga terbaru, transaksi lama (1501 baris sintetis).');
})().catch(e=>{console.error(e);process.exitCode=1;});
