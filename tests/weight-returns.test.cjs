const assert=require('node:assert/strict'),fs=require('node:fs'),vm=require('node:vm');
const script=fs.readFileSync(require('node:path').join(__dirname,'../index.html'),'utf8').split('<script>').pop().split('</script>')[0];
new Function(script);
const slice=(start,end)=>{let a=script.indexOf('    function '+start+'(');if(a<0)a=script.indexOf('    async function '+start+'(');let b=script.indexOf('    function '+end+'(',a+1);if(b<0)b=script.indexOf('    async function '+end+'(',a+1);if(a<0||b<0)throw Error(start+' / '+end);return script.slice(a,b);};
let source=[
 slice('stockPlan','updateAdjustmentPreview'),
 slice('inventoryStatus','inventoryStatusLabel'),
 slice('isFractionalUnit','quantityInputHint'),
 slice('formatQuantity','inventoryEnabled'),
 slice('inventoryEnabled','inventoryStatus'),
 slice('sortFifoBatches','getProductFifoBatches'),
 slice('saleReturnValue','getSaleItemPricing'),
 slice('getSaleItemPricing','renderSaleCategoryChips'),
 slice('localCreateSale','makeOptimisticSaleRecord'),
 slice('localProcessSaleReturn','submitSaleReturn'),
 slice('loadFinanceData','compactMoney'),
 slice('loadSalesReportData','renderSalesReport'),
 slice('showSaleDetail','cancelSaleTransaction'),
].join('\n');
const elements=new Map();
function $(id){if(!elements.has(id)){elements.set(id,{id,value:'',textContent:'',innerHTML:'',disabled:false,events:{},classList:{add(){},remove(){},toggle(){}},addEventListener(event,fn){this.events[event]=fn},focus(){},select(){},replaceChildren(){this.innerHTML=''}});}return elements.get(id)}
const batch={id:'batch1',product_id:'weight',remaining_quantity:2,base_unit_cost:10000,selling_unit_price:20000,cost_known:true,batch_type:'opening',created_at:'2026-12-16T00:00:00Z'};
const inv={stock_enabled:true,current_quantity:2,minimum_quantity:0,allow_fraction:true,batches:[batch],fifo_consistent:true};
let inventoryState={inventory:{weight:inv},batches:[batch,{...batch,id:'unitbatch',product_id:'unit',base_unit_cost:3000,selling_unit_price:5000}],movements:[]},salesState={sales:[]};
const ctx=vm.createContext({
 console,$,Intl,Date,Math,Number,Map,Set,JSON,LOCAL_PREVIEW:true,
 businessDateKey:()=>new Date().toISOString().slice(0,10),products:[{id:'weight',name:'Beras Uji',unit:'kg',category:'Sembako',selling_price:20000,cost_price:10000,inventory:inv},{id:'unit',name:'Sabun Uji',unit:'pcs',selling_price:5000,cost_price:3000}],
 saleCart:[],salesRecords:[],inventoryFifoAvailable:true,saleCartModalOpen:false,
 esc:String,money:n=>new Intl.NumberFormat('id-ID',{style:'currency',currency:'IDR',maximumFractionDigits:0}).format(n),
 dateTime:String,notify(){},renderSaleProductResults(){},renderSaleCart(){},resetSaleCartModalState(){ctx.saleCartModalOpen=false},openSaleCartModal(){ctx.saleCartModalOpen=true},
 quantityStepForUnit:u=>u==='kg'?.1:1,
 getProductFifoBatches:(p,state)=>((state||inventoryState).batches||[]).filter(b=>b.product_id===p.id&&b.remaining_quantity>0),
 readInventoryLocalState:()=>structuredClone(inventoryState),readLocalSalesState:()=>structuredClone(salesState),
 commitLocalSalesAndInventory:(sales,inventory)=>{salesState=structuredClone(sales);if(inventory)inventoryState=structuredClone(inventory)},
 readLocalExpenseState:()=>({expenses:[]}),financeDateKey:d=>d.toISOString().slice(0,10),
});
vm.runInContext(source,ctx);
const run=s=>vm.runInContext(s,ctx);
const eq=(actual,expected)=>assert.deepEqual(JSON.parse(JSON.stringify(actual)),expected);
eq(run("['250','222gram','1,250 gram','1.250 gram','1,25 kg','0,25 kg'].map(x=>parseTradeQuantity(x,'kg'))"),[.25,.222,1.25,1.25,1.25,.25]);
eq(run("[1.234,1.25,1250,.125,0].map(x=>parseTradeQuantity(weightInputValue(x,'gram'),'gram',{allowZero:true}))"),[1.234,1.25,1250,.125,0]);
for(const raw of ['-250','222 ml','xx','0.00001 gram'])assert.throws(()=>ctx.parseTradeQuantity(raw,'kg'));
// Explicit kg/gram mode: never interpret a fractional kg input as thousands.
eq(run("[1,2,3,5].map(x=>parseSaleWeightQuantity(x,'kg','kg'))"),[1,2,3,5]);
eq(run("['222','250','1050','1.050','1.250','1,250','1250'].map(x=>parseSaleWeightQuantity(x,'kg','gram'))"),[.222,.25,1.05,1.05,1.25,1.25,1.25]);
eq(run("['kg','gram','ons','kuintal'].map(x=>parseSaleWeightQuantity('1000',x,'gram'))"),[1,1000,10,.01]);
for(const raw of ['1.250','1,25','1.05','-1','1 kg','x'])assert.throws(()=>ctx.parseSaleWeightQuantity(raw,'kg','kg'));
for(const raw of ['-250','1..250','1kg','x'])assert.throws(()=>ctx.parseSaleWeightQuantity(raw,'kg','gram'));
assert.equal(ctx.formatWeight(1,'kg'),'1 kg');
assert.equal(ctx.formatWeight(1.05,'kg'),'1.050 gram');
const rice=ctx.products[0];
const emptyStock={...rice,inventory:{current_quantity:0}};
assert.equal(ctx.adjustmentOptions(0),'<option selected>Hitung fisik</option>');
assert.match(ctx.adjustmentOptions(1),/Barang rusak/);
for(const reason of ['Barang rusak','Barang hilang','Barang kedaluwarsa','Lainnya'])assert.throws(()=>ctx.stockPlan(emptyStock,reason,'1'),/Stok kosong/);
assert.equal(ctx.stockPlan(emptyStock,'Hitung fisik','250').after,.25);
assert.throws(()=>ctx.stockPlan(emptyStock,'Hitung fisik','0'),/sudah sesuai/);
for(const reason of ['Barang kedaluwarsa','Barang rusak','Barang hilang']){
 const p=ctx.stockPlan(rice,reason,'250','batch1');assert.equal(p.after,1.75);assert.match(p.valuation,/2\.500/);
}
assert.equal(ctx.stockPlan(rice,'Hitung fisik','0').after,0);
assert.equal(ctx.stockPlan(rice,'Hitung fisik','1250').quantity,.75);
assert.equal(ctx.stockPlan(rice,'Hitung fisik','3000').direction,'increase');
assert.throws(()=>ctx.stockPlan(rice,'Hitung fisik','2000'));
assert.throws(()=>ctx.stockPlan(rice,'Barang rusak','2001'));
assert.equal(ctx.inventoryStatus({inventory:{current_quantity:0}}),'zero');
assert.equal(ctx.inventoryStatus({inventory:{current_quantity:2,minimum_quantity:2}}),'low');
function setWeight(raw){$('saleWeightInput').value=raw;$('saleWeightInput').events.input();}
function setMode(mode){$('saleWeightUnit').value=mode;$('saleWeightUnit').events.change();}
function save(){ $('saleWeightForm').events.submit({preventDefault(){}});}
run("openWeightEntry('weight')");
assert.equal($('saleWeightUnit').value,'gram');assert.match($('modalContent').innerHTML,/1,25 kg = 1250 gram/);
$('saleWeightQuick1').events.click();assert.equal($('saleWeightUnit').value,'kg');assert.equal($('saleWeightInput').value,'1');
assert.match($('saleWeightPreview').textContent,/1 kg \(1\.000 gram\)/);assert.match($('saleWeightPrice').textContent,/20\.000/);
save();assert.equal(ctx.saleCart[0].quantity,1);
run("openWeightEntry('weight')");
assert.equal($('saleWeightUnit').value,'kg');assert.equal($('saleWeightInput').value,'1');
$('saleWeightQuick2').events.click();assert.match($('saleWeightPrice').textContent,/40\.000/);
$('saleWeightQuick3').events.click();assert.equal($('saveSaleWeight').disabled,true);
$('saleWeightQuick5').events.click();assert.equal($('saveSaleWeight').disabled,true);
setWeight('1.250');assert.equal($('saveSaleWeight').disabled,true);
assert.match($('saleWeightStatus').textContent,/pilih Gram/);
setWeight('1');setMode('gram');assert.equal($('saleWeightInput').value,'1000');
setWeight('222');assert.match($('saleWeightPrice').textContent,/4\.440/);save();assert.equal(ctx.saleCart[0].quantity,.222);
run("openWeightEntry('weight')");assert.equal($('saleWeightUnit').value,'gram');assert.equal($('saleWeightInput').value,'222');
setMode('kg');assert.equal($('saleWeightInput').value,'');assert.equal($('saveSaleWeight').disabled,true);
setMode('gram');setWeight('250');save();assert.equal(ctx.saleCart[0].quantity,.25);
run("openWeightEntry('weight')");setWeight('2250');assert.equal($('saveSaleWeight').disabled,true);
setWeight('1.050');assert.match($('saleWeightPrice').textContent,/21\.000/);save();assert.equal(ctx.saleCart[0].quantity,1.05);
run("openWeightEntry('weight')");setWeight('1.250');assert.match($('saleWeightPrice').textContent,/25\.000/);save();assert.equal(ctx.saleCart[0].quantity,1.25);
run("addToSaleCart('weight')");assert.equal(ctx.saleCart[0].quantity,1.25);
run("addToSaleCart('unit')");assert.equal(ctx.saleCart.some(x=>x.product_id==='unit'),false);
ctx.products[1].inventory={stock_enabled:true,current_quantity:3,fifo_consistent:true};
run("addToSaleCart('unit');addToSaleCart('unit')");assert.equal(ctx.saleCart.find(x=>x.product_id==='unit').quantity,2);
run("saleCart=saleCart.filter(x=>x.product_id==='weight');var sale1=localCreateSale('Test owner',0,'').sale");
assert.equal(inventoryState.inventory.weight.current_quantity,.75);
run("localProcessSaleReturn(sale1.id,[{sale_item_id:sale1.items[0].id,quantity:1.25,condition:'damaged'}],'Rusak','')");
assert.equal(inventoryState.inventory.weight.current_quantity,.75);
assert.equal(salesState.sales[0].sale_status,'cancelled');
ctx.salesRecords=structuredClone(salesState.sales);
run("showSaleDetail(sale1.id)");
assert.match($('modalContent').innerHTML,/Rusak \(tidak masuk stok jual\)/);
const now=Date.now(),start=new Date(now-86400000).toISOString(),end=new Date(now+86400000).toISOString(),range={start,end,from:start.slice(0,10),to:end.slice(0,10)};
(async()=>{
const f=await ctx.loadFinanceData(range),report=await ctx.loadSalesReportData(range);
eq({revenue:f.revenue,hpp:f.hpp,profit:f.grossProfit,products:f.productProfit.map(x=>x.profit),sales:report.sales.length,returns:report.returnItems.length},{revenue:0,hpp:12500,profit:-12500,products:[-12500],sales:1,returns:1});
// Another sale and sellable return: stock returns to its previous level and profit remains unchanged.
ctx.products[0].inventory.current_quantity=.75;
run("saleCart=[{product_id:'weight',product:products[0],quantity:.222}];var sale2=localCreateSale('',5000,'').sale");
assert.equal(inventoryState.inventory.weight.current_quantity,.528);
eq({received:ctx.sale2.payments[0].amount_received,applied:ctx.sale2.payments[0].amount_applied,change:ctx.sale2.payments[0].change_amount,status:ctx.sale2.payment_status},{received:5000,applied:4440,change:560,status:'paid'});
run("localProcessSaleReturn(sale2.id,[{sale_item_id:sale2.items[0].id,quantity:.222,condition:'resellable'}],'Layak','')");
assert.equal(inventoryState.inventory.weight.current_quantity,.75);
const after=await ctx.loadFinanceData(range);
eq({revenue:after.revenue,hpp:after.hpp,profit:after.grossProfit},{revenue:0,hpp:12500,profit:-12500});
const loss=(note,extra={})=>({movement_type:'adjustment_out',batch_id:'batch1',unit_cost_snapshot:10000,quantity_delta:-.1,created_at:new Date().toISOString(),note,...extra});
inventoryState.movements.push(...['Barang rusak — bocor','Barang hilang','Barang kedaluwarsa','Hitung fisik','Dipakai sendiri'].map(s=>loss(s)),loss('Barang rusak',{created_at:'2000-01-01'}));
const reportLoss=await ctx.loadFinanceData(range);
assert.equal(reportLoss.stockLoss,3000);assert.equal(reportLoss.operatingProfit,-15500);assert.equal(reportLoss.grossProfit,-12500);
inventoryState.batches.find(b=>b.id==='batch1').base_unit_cost=99999;
assert.equal((await ctx.loadFinanceData(range)).stockLoss,3000);
inventoryState.movements.push(loss('Barang hilang',{batch_id:null,unit_cost_snapshot:null}));
const partial=await ctx.loadFinanceData(range);
assert.equal(partial.operatingProfit,null);
assert.equal(partial.stockLoss,null);
assert.equal(partial.knownStockLoss,3000);
assert.equal(partial.knownLossCount,3);
assert.equal(partial.missingLoss,1);
assert.equal(partial.missingCostDetails[0].type,'Barang hilang');
assert.equal(partial.grossProfit,-12500);
// Reload from serialized storage: previously recorded loss and HPP remain unchanged.
inventoryState=JSON.parse(JSON.stringify(inventoryState));
salesState=JSON.parse(JSON.stringify(salesState));
assert.equal((await ctx.loadFinanceData(range)).knownStockLoss,3000);
assert.equal((await ctx.loadFinanceData(range)).hpp,12500);
// Unknown costs are not zero; genuine zero remains a valid historical amount.
for(const value of [null,undefined,'',' ',NaN,-1,Infinity])assert.equal(ctx.validHistoricalCost(value),false);
for(const value of [0,'0',10000,'10000.00'])assert.equal(ctx.validHistoricalCost(value),true);
const sample=structuredClone(salesState.sales[0]);
sample.id='unknown-sale';sample.invoice_number='UJI-UNKNOWN';sample.total_amount=20000;
sample.items=[{id:'unknown-item',sale_id:sample.id,product_id:'weight',product_name:'Beras Uji',quantity:1,unit:'kg',unit_cost_snapshot:null,line_total:20000}];
sample.returns=[];salesState.sales.push(sample);
const unknown=await ctx.loadFinanceData(range);
assert.equal(unknown.hpp,12500);assert.equal(unknown.unknownCostCount,1);assert.equal(unknown.grossProfit,null);
assert.ok(unknown.missingCostDetails.some(row=>row.reference==='UJI-UNKNOWN'&&row.name==='Beras Uji'));
// FIFO still consumes the older batch first when selling prices are changed.
const mixed={batches:[{id:'a',product_id:'p',purchase_date:'2026-01-01',remaining_quantity:2,base_unit_cost:8000,cost_known:true,selling_unit_price:12000},{id:'b',product_id:'p',purchase_date:'2026-02-01',remaining_quantity:2,base_unit_cost:9000,cost_known:true,selling_unit_price:12000}]};
const allocation=ctx.consumeLocalFifoBatches(mixed,'p',3);
eq(allocation.map(row=>[row.batch_id,row.quantity,row.unit_cost,row.unit_price]),[['a',2,8000,12000],['b',1,9000,12000]]);
mixed.batches[0].base_unit_cost=99999;
assert.equal(allocation[0].unit_cost,8000);
console.log('OK: kerugian parsial tetap terlihat, HPP historis setelah reload, rincian modal kosong, nilai nol sah, urutan FIFO setelah harga jual disamakan.');
console.log('OK: pilihan kg/gram, tombol kg, 1050/1250 gram, validasi input dan stok, format/roundtrip, keranjang, scan (fungsi penambahan), retur rusak & layak, laba & laporan (data sintetis).');
})().catch(e=>{console.error(e);process.exitCode=1;});
