const assert=require('node:assert/strict'),fs=require('node:fs'),vm=require('node:vm'),path=require('node:path');
const script=fs.readFileSync(path.join(__dirname,'../index.html'),'utf8').split('<script>').pop().split('</script>')[0];
new Function(script);
const section=(a,b)=>{const i=script.indexOf(a),j=script.indexOf(b,i+1);assert.ok(i>=0&&j>i,a);return script.slice(i,j);};
const source=[section('function methodField(','let financeTab='),
 section('    function saleReturnValue(','    function salePaymentLabel('),
 section('    function saleCartDraftKey(','    function renderSaleCart('),
 section('    function requireSaleCostAndStock(','    function localCreateSale('),
 section('    let savingOrder=false','    function showSaleDetail('),
 section('    function openSalePaymentForm(','    function openSaleReturnForm('),
].join('\n');
const els=new Map(),storage=new Map();
function $(id){if(!els.has(id)){els.set(id,{id,parentElement:{},value:'',textContent:'',innerHTML:'',disabled:false,dataset:{},events:{},classList:{add(){},remove(){},toggle(){}},addEventListener(event,fn){this.events[event]=fn},querySelector(){return $('saveDebtPayment')},replaceChildren(){this.innerHTML=''}});}return els.get(id)}
const messages=[];
let currentTotal=35000,salesState={sales:[{id:'sale1',customer_name:'Pelanggan uji',total_amount:35000,paid_amount:0,refunded_amount:0,sale_status:'completed',payment_status:'unpaid',returns:[],payments:[]}]};
const ctx=vm.createContext({console:{...console,error(){},warn(){}},$,Intl,Date,Math,Number,Map,JSON,contactLookup(){},LOCAL_PREVIEW:true,currentUser:{id:'owner-test'},
  saleCart:[{product_id:'test',product:{id:'test',name:'Sabun',selling_price:35000,unit:'pcs',inventory:{stock_enabled:true,current_quantity:10}},quantity:1}],saleCartDraftOwner:'owner-test',isFractionalUnit:u=>u==='kg',products:[{id:'test',name:'Sabun',selling_price:35000,unit:'pcs',inventory:{stock_enabled:true,current_quantity:10}}],getSaleItemPricing:()=>({complete:true,allocations:[{batch_id:'batch-test',cost_known:true,unit_cost:20000,unit_price:35000}]}),getSaleCartTotal:()=>currentTotal,
  salesRecords:structuredClone(salesState.sales),
  document:{querySelectorAll:()=>[]},esc:String,money:v=>new Intl.NumberFormat('id-ID',{style:'currency',currency:'IDR',maximumFractionDigits:2,minimumFractionDigits:0}).format(v),
  makeLocalId:()=>String(Math.random()),notify:m=>messages.push(String(m)),resetSaleCartModalState(){},renderSalesDebts(){},
  readLocalSalesState:()=>structuredClone(salesState),writeLocalSalesState:s=>{salesState=structuredClone(s)},
  loadSales:async()=>{ctx.salesRecords=structuredClone(salesState.sales)},
  setBusy:(b,v)=>{if(b)b.disabled=v},localStorage:{getItem:k=>storage.get(k)||null,setItem:(k,v)=>storage.set(k,v),removeItem:k=>storage.delete(k)},
  crypto:{randomUUID:()=> 'request-test'},setTimeout,clearTimeout,
  localCreateSale:(customer,cash,notes)=>{ctx.localWrites=(ctx.localWrites||0)+1;assert.equal(cash,50000);return {sale:{id:'new-sale'},balance_due:0,change_amount:15000}},
  readInventoryLocalState:()=>({inventory:{}}),inventoryEnabled:p=>!!p?.inventory?.stock_enabled,
  renderInventoryDependentViews:()=>{throw Error('synthetic refresh failure')},renderSaleCart(){},renderSaleProductResults(){},
});
vm.runInContext(source,ctx);
const run=s=>vm.runInContext(s,ctx);
const eq=(a,b)=>assert.deepEqual(JSON.parse(JSON.stringify(a)),b);
eq(run("['50000','50.000','50.000,50','35000,01','0'].map(parsePaymentAmount)"),[50000,50000,50000.5,35000.01,0]);
for(const raw of ['','-1','1e5','1.2.3','50,000','50.00','1000000000000'])assert.throws(()=>ctx.parsePaymentAmount(raw));
eq(ctx.checkoutAmounts(35000,'paid','50.000'),{total:35000,received:50000,applied:35000,change:15000,balance:0});
eq(ctx.checkoutAmounts(35000,'partial','20000'),{total:35000,received:20000,applied:20000,change:0,balance:15000});
eq(ctx.checkoutAmounts(35000,'credit','50000'),{total:35000,received:0,applied:0,change:0,balance:35000});
eq(ctx.checkoutAmounts(10000.25,'paid','10000,25'),{total:10000.25,received:10000.25,applied:10000.25,change:0,balance:0});
assert.equal(ctx.checkoutAmounts(10000.25,'paid','11000').change,999.75);
for(const [mode,raw] of [['paid','20000'],['paid',''],['partial',''],['partial','0'],['partial','35000'],['partial','50000']])assert.throws(()=>ctx.checkoutAmounts(35000,mode,raw));
// Checkout modal: initially blank; paid amount and customer only when explicitly entered.
$('checkoutMethod').value=$('debtMethod').value='cash';$('salePaymentMode').value='paid';
run("openSaleCheckout()");
assert.equal($('saleCashReceived').value,'');assert.equal($('saveSaleCheckout').disabled,true);
$('saleExactCash').events.click();assert.equal($('saleCashReceived').value,'35000');assert.equal($('saveSaleCheckout').disabled,false);
$('saleCashReceived').value='50000';$('saleCashReceived').events.input();assert.match($('saleCheckoutPreview').innerHTML,/15\.000/);
$('saleCashReceived').value='20000';$('saleCashReceived').events.input();assert.equal($('saveSaleCheckout').disabled,true);
run("setSalePaymentMode('partial')");assert.equal($('saleCashReceived').value,'');assert.equal($('saveSaleCheckout').disabled,true);
$('saleCashReceived').value='20000';$('saleCashReceived').events.input();assert.equal($('saveSaleCheckout').disabled,true);
$('saleCustomerName').value='Pak Uji';$('saleCustomerName').events.input();assert.equal($('saveSaleCheckout').disabled,false);assert.match($('saleCheckoutPreview').innerHTML,/15\.000/);
run("setSalePaymentMode('credit')");assert.equal($('saleCashReceived').value,'');assert.match($('saleCheckoutPreview').innerHTML,/35\.000/);
run("setSalePaymentMode('paid')");assert.equal($('saveSaleCheckout').disabled,true);
currentTotal=10000.25;$('saleExactCash').events.click();assert.equal($('saleCashReceived').value,'10000,25');assert.equal($('saveSaleCheckout').disabled,false);
// The same ledger records tender, applied amount, change and balance.
let result=ctx.applyLocalDebtPayment('sale1',20000,'Cicilan',35000);
assert.equal(result.balance_due,15000);assert.equal(salesState.sales[0].payments.length,1);
assert.throws(()=>ctx.applyLocalDebtPayment('sale1',20000,'Ulang',35000),/berubah/);
result=ctx.applyLocalDebtPayment('sale1',20000,'Lunas',15000);
eq({balance:result.balance_due,change:result.change_amount,paid:salesState.sales[0].paid_amount,rows:salesState.sales[0].payments.length},{balance:0,change:5000,paid:35000,rows:2});
assert.throws(()=>ctx.applyLocalDebtPayment('sale1',10000,'Ulang',0));
(async()=>{
  // Checkout uses actual tender, and a post-commit render failure cannot keep the cart for resubmission.
  currentTotal=35000;$('checkoutMethod').value=$('debtMethod').value='cash';$('salePaymentMode').value='paid';$('saleCashReceived').value='20000';$('saleNotes').value='';
  const checkoutForm=$('saleCheckoutForm');checkoutForm.dataset={};
  const checkoutEvent={target:checkoutForm,preventDefault(){},submitter:$('saveSaleCheckout')};
  await assert.rejects(ctx.submitSaleCheckout(checkoutEvent),/Uang kurang/);
  assert.equal(ctx.localWrites,undefined);
  $('saleCashReceived').value='50000';
  await ctx.submitSaleCheckout(checkoutEvent);
  assert.equal(ctx.localWrites,1);assert.equal(ctx.saleCart.length,0);
  assert.ok(messages.some(x=>x.includes('Jangan input ulang')));
  // Simulate timeout, verify pending request, then allow new payment. No real DB writes.
  ctx.LOCAL_PREVIEW=false;
  ctx.salesRecords=[{id:'sale2',customer_name:'Pelanggan uji',total_amount:35000,paid_amount:0,refunded_amount:0,sale_status:'completed',returns:[],payments:[]}];
  let calls=[];
  ctx.client={rpc:async(name,args)=>{calls.push({name,args});if(args.p_payment)return {error:{code:'FETCH_ERROR'}};return {data:{sale_id:'sale2',balance_due:15000,change_amount:0}};}};
  const form=$('salePaymentForm');form.dataset={saleId:'sale2',balance:'35000'};
  $('salePaymentCash').value='20000';$('salePaymentNotes').value='';
  const event={target:form,preventDefault(){},submitter:$('saveDebtPayment')};
  await assert.rejects(ctx.submitSalePayment(event),/belum pasti/);
  assert.equal(storage.get('tmk.debt-payment.v1.owner-test'),'request-test');
  await assert.rejects(ctx.submitSalePayment(event),/tertunda/);
  assert.equal(calls.length,1);
  await $('verifyDebtPayment').onclick();
  assert.equal(calls.length,2);assert.equal(calls[1].args.p_payment,null);
  assert.equal(storage.has('tmk.debt-payment.v1.owner-test'),false);
  assert.ok(messages.some(x=>x.includes('sudah tercatat')));
  console.log('OK: nominal & pecahan rupiah, uang pas/kembalian, kurang bayar, sebagian & utang, validasi pelanggan, cicilan/pelunasan, penolakan saldo lama, simulasi status tidak pasti.');
})().catch(e=>{console.error(e);process.exitCode=1;});
