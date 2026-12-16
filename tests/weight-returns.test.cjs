const assert=require('node:assert/strict'),fs=require('node:fs'),vm=require('node:vm');
const script=fs.readFileSync(require('node:path').join(__dirname,'../index.html'),'utf8').split('<script>').pop().split('</script>')[0];
new Function(script);
const slice=(start,end)=>{let a=script.indexOf('    function '+start+'(');if(a<0)a=script.indexOf('    async function '+start+'(');let b=script.indexOf('    function '+end+'(',a+1);if(b<0)b=script.indexOf('    async function '+end+'(',a+1);if(a<0||b<0)throw Error(start+' / '+end);return script.slice(a,b);};
let source=[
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
let inventoryState={inventory:{weight:inv},batches:[batch],movements:[]},salesState={sales:[]};
const ctx=vm.createContext({
 console,$,Intl,Date,Math,Number,Map,Set,JSON,LOCAL_PREVIEW:true,
 products:[{id:'weight',name:'Beras Uji',unit:'kg',category:'Sembako',selling_price:20000,cost_price:10000,inventory:inv},{id:'unit',name:'Sabun Uji',unit:'pcs',selling_price:5000,cost_price:3000}],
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
function setWeight(raw){$('saleWeightInput').value=raw;$('saleWeightInput').events.input();}
function save(){ $('saleWeightForm').events.submit({preventDefault(){}});}
run("openWeightEntry('weight')");
setWeight('222');assert.match($('saleWeightPrice').textContent,/4\.440/);save();assert.equal(ctx.saleCart[0].quantity,.222);
run("openWeightEntry('weight')");setWeight('250 gram');save();assert.equal(ctx.saleCart[0].quantity,.25);
run("openWeightEntry('weight')");setWeight('2250');assert.equal($('saveSaleWeight').disabled,true);
setWeight('1,250 gram');assert.match($('saleWeightPrice').textContent,/25\.000/);save();assert.equal(ctx.saleCart[0].quantity,1.25);
run("addToSaleCart('weight')");assert.equal(ctx.saleCart[0].quantity,1.25);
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
run("saleCart=[{product_id:'weight',product:products[0],quantity:.222}];var sale2=localCreateSale('',4440,'').sale");
assert.equal(inventoryState.inventory.weight.current_quantity,.528);
run("localProcessSaleReturn(sale2.id,[{sale_item_id:sale2.items[0].id,quantity:.222,condition:'resellable'}],'Layak','')");
assert.equal(inventoryState.inventory.weight.current_quantity,.75);
const after=await ctx.loadFinanceData(range);
eq({revenue:after.revenue,hpp:after.hpp,profit:after.grossProfit},{revenue:0,hpp:12500,profit:-12500});
console.log('OK: 6 input gram/kg, format/roundtrip, 4 invalid inputs, keranjang, stok, scan (fungsi penambahan), retur rusak & layak, laba & laporan (data sintetis).');
})().catch(e=>{console.error(e);process.exitCode=1;});
