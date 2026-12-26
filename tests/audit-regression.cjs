/* Runs only in isolated Chromium, routes all requests to a synthetic localhost document.
 * Run: node tests/audit-regression.cjs (Playwright and Chromium required).
 */
const fs=require('node:fs'),path=require('node:path'),assert=require('node:assert/strict'),{chromium}=require('playwright');
const app=fs.readFileSync(path.join(__dirname,'..','index.html'),'utf8').replace('    init();\n','    // Offline QA deliberately skips actual authentication and network.\n');
(async()=>{
 const browser=await chromium.launch({executablePath:process.env.CHROMIUM_PATH||'/usr/bin/chromium',args:['--no-sandbox']});
 try{
 const page=await browser.newPage({viewport:{width:360,height:800},timezoneId:'America/Montevideo'});
 const errors=[];
 page.on('pageerror',e=>errors.push(e.message));
 await page.route('**/*',route=>route.request().resourceType()==='document'?route.fulfill({status:200,contentType:'text/html; charset=UTF-8',body:app}):route.abort());
 await page.goto('http://localhost/');
 await page.evaluate(async()=>{
  currentUser={id:'qa-only',email:'qa@example.invalid',user_metadata:{store_identity:{name:'Toko Uji'}}};client={};await persistStoreIdentity({name:'Toko Uji'});
  const now=new Date().toISOString();
  const seed=[['rice','Beras','kg',2,12000,16000,.5],['soap','Sabun','pcs',4,1000,2000,5],['empty','Biskuit','pcs',0,1000,2000,1],['missing','Teh','pcs',3,null,2000,1]];
  products=seed.map(([id,name,unit,qty,cost,price])=>({id,owner_id:currentUser.id,name,category:'Sembako',unit,selling_price:price,cost_price:cost,updated_at:now,created_at:now,codes:[]}));
  const inv={},batches=[];
  for(const [id,name,unit,qty,cost,price,min] of seed){
   inv[id]={product_id:id,stock_enabled:true,current_quantity:qty,minimum_quantity:min,allow_fraction:unit==='kg',cost_basis_complete:cost!==null,updated_at:now};
   if(qty)batches.push({id:'batch-'+id,product_id:id,batch_type:'opening',remaining_quantity:qty,base_quantity:qty,purchase_quantity:qty,purchase_unit:unit,conversion_factor:1,base_unit:unit,purchase_date:businessDateKey(new Date()),created_at:now,base_unit_cost:cost??0,unit_cost:cost??0,total_cost:(cost??0)*qty,cost_known:cost!==null,selling_unit_price:price});
  }
  writeInventoryLocalState({inventory:inv,batches,movements:[],conversions:{},fifo_migrated:true});
  writeLocalSalesState({sales:[]});await loadInventoryForProducts();productLoadStatus='ready';showApp();
 });
 await page.locator('#dashboardFinanceStats .home-kpi-grid').waitFor();
 assert.equal(await page.locator('#dashboardEmptyCount').innerText(),'1');
 assert.equal(await page.locator('#dashboardIncompleteCount').innerText(),'1');
 for(const width of [320,360,440,1280]){
  await page.setViewportSize({width,height:820});
  const check=await page.evaluate(()=>({body:document.documentElement.scrollWidth,view:innerWidth,kpi:[...document.querySelectorAll('.home-kpi-grid .dashboard-kpi')].every(el=>el.getBoundingClientRect().right<=innerWidth+1)}));
  assert(check.body<=check.view+2,JSON.stringify(check));assert(check.kpi,JSON.stringify(check));
 }
 console.log('PASS: dashboard counts and layout at 320, 360, 440, 1280 px');
 await page.setViewportSize({width:360,height:820});
 await page.locator('#dashboardStockLink').click();
 assert.equal(await page.locator('#inventoryList .inventory-row').count(),1);
 await page.evaluate(()=>{navigate('products');showProductDetail('rice');});
 assert.match(await page.locator('#modalContent').innerText(),/Harga beli/);
 assert.match(await page.locator('#modalContent').innerText(),/4\.000/);
 await page.evaluate(()=>{$('modalBackdrop').classList.add('hidden');navigate('sales');});
 await page.locator('[data-sale-weight="rice"]').first().click();
 await page.locator('#saleWeightInput').fill('250');
 assert.match(await page.locator('#saleWeightPrice').innerText(),/4\.000/);
 await page.locator('#saveSaleWeight').click();
 assert.equal(await page.evaluate(()=>saleCart[0].quantity),0.25);
 assert.equal(await page.evaluate(()=>saleAllocationIssue(products.find(p=>p.id==='missing'),1)).then(x=>x.includes('harga beli')),true);
 await page.locator('#saleCartBarButton').click();
 await page.locator('#saleCartModalCheckout').click();
 await page.locator('#saleCashReceived').fill('10000');
 assert.match(await page.locator('#saleCheckoutPreview').innerText(),/6\.000/);
 await page.locator('#saveSaleCheckout').click();
 await page.waitForFunction(()=>readLocalSalesState().sales.length===1);
 const sale=await page.evaluate(()=>({stock:readInventoryLocalState().inventory.rice.current_quantity,sales:readLocalSalesState().sales.length,amount:readLocalSalesState().sales[0].total_amount,hpp:readLocalSalesState().sales[0].items.reduce((n,x)=>n+x.quantity*x.unit_cost_snapshot,0)}));
 assert.deepEqual(sale,{stock:1.75,sales:1,amount:4000,hpp:3000});
 console.log('PASS: 250 g sale, FIFO cost, Rp6,000 change, one local transaction');
 await page.evaluate(()=>{$('modalBackdrop').classList.add('hidden');navigate('inventory');openPurchaseForm('soap');});
 await page.locator('#packUnit').selectOption('renteng');
 await page.locator('#packSize').fill('12');
 await page.locator('#purchaseQuantity').fill('2');
 await page.locator('#purchaseUnitCost').fill('12000');
 assert.match(await page.locator('#purchasePreview').innerText(),/28 pcs/);
 assert.match(await page.locator('#purchasePreview').innerText(),/24\.000/);
 await page.locator('#inventoryPurchaseForm button[type=submit]').click();
 await page.waitForFunction(()=>readInventoryLocalState().inventory.soap.current_quantity===28);
 console.log('PASS: two renteng = 24 pcs, stock 4 -> 28, cost Rp24,000');
 await page.evaluate(()=>{$('modalBackdrop').classList.add('hidden');navigate('finance');});
 await page.locator('#financeSummary .ledger-hero').waitFor();
 assert.match(await page.locator('#ledgerBreakdown').innerText(),/3\.000/);
 assert.match(await page.locator('#financeSummary').innerText(),/1\.000/);
 assert.equal(await page.locator('[data-finance-tab]').count(),2);
 await page.evaluate(()=>navigate('sales-report'));
 await page.locator('.report-detail-row').first().waitFor();
 assert.match(await page.locator('#salesReportProducts').innerText(),/Beras/);
 await page.locator('#salesReportMode').selectOption('none');
 assert.match(await page.locator('#salesReportProducts').innerText(),/Biskuit/);
 assert.doesNotMatch(await page.locator('#salesReportProducts').innerText(),/Beras/);
 const report=await page.evaluate(()=>{
  const range=getSalesReportRange(new Date('2026-12-24T17:05:00Z'));
  const previous=previousReportRange(range);
  const items=[{id:'i',sale_id:'s',product_id:'rice',product_name:'Beras',quantity:1,unit:'kg',line_total:16000,unit_cost_snapshot:12000}];
  const result=aggregateReportProducts({items,originals:items,returnItems:[{sale_item_id:'i',quantity:.25,unit:'kg',line_refund_amount:4000,condition:'resellable'}]},products).find(r=>r.name==='Beras');
  return {range:range.start,prev:previous.end,profit:result.profit,revenue:result.revenue,qty:result.netQuantity};
 });
 assert.deepEqual(report,{range:'2026-12-25T00:00:00+07:00',prev:'2026-12-25T00:00:00+07:00',profit:3000,revenue:12000,qty:0.75});
 console.log('PASS: finance, report views, WIB even on non-WIB browser, historical-cost return');
 await page.evaluate(()=>{navigate('add');$('sellingPrice').value='0';});
 assert.equal(await page.locator('#sellingPrice').evaluate(e=>e.validity.rangeUnderflow),true);
 assert.match(await page.evaluate(()=>storeFileName('produk','csv')),/^produk-toko-uji-/);
 assert.equal(errors.length,0,errors.join('\n'));
 console.log('PASS: price validation, store-specific export names, no uncaught browser errors');
 }finally{await browser.close();}
})().catch(e=>{console.error(e);process.exitCode=1});
