(() => {
  const native=30, base=27000, key='adn.ota.30', storage=localStorage;
  const bytes=s=>Uint8Array.from(atob(s),c=>c.charCodeAt(0));
  const endpoint='https://raw.githubusercontent.com/ganstio16-hue/tio-martani-kios/main/ota/30.json';
  async function verify(raw){
    if(!raw||raw.length>2300000)throw Error('Ukuran pembaruan tidak sesuai.');
    const {signature,payload}=JSON.parse(raw);
    const publicKey=await crypto.subtle.importKey('spki',bytes('MFkwEwYHKoZIzj0CAQYIKoZIzj0DAQcDQgAEW1KdzD5SAsnPAWMK5efesyfqEX0J6vtCR5+0fNBDLdhDgnb7ntzCNMxwFe7TLZb5xHrn3SdVxabPLOWsF/4gNQ=='),{name:'ECDSA',namedCurve:'P-256'},false,['verify']);
    if(!await crypto.subtle.verify({name:'ECDSA',hash:'SHA-256'},publicKey,bytes(signature),new TextEncoder().encode(payload)))throw Error('Tanda tangan pembaruan tidak valid.');
    const pack=JSON.parse(payload);
    if(pack.app!=='adn.cashier.preview'||pack.native!==native||!Number.isSafeInteger(pack.build)||pack.build<=base||typeof pack.html!=='string')throw Error('Versi tidak cocok untuk APK ini.');
    return pack;
  }
  function blocked(){
    return Object.keys(storage).some(k=>/^tmk\.(checkout|stock-operation|debt-payment)\.v1\.|^tmk\.cart\.v1\.live\./.test(k)&&storage.getItem(k)&&storage.getItem(k)!=='[]');
  }
  let build=base;
  window.adnOTA={
    verify,blocked,
    async check(){
      const response=await fetch(endpoint,{cache:'no-store',credentials:'omit',redirect:'error',signal:AbortSignal.timeout(18000)});
      if(response.status===404)return null;
      if(!response.ok)throw Error('Server pembaruan tidak tersedia.');
      const raw=await response.text(),pack=await verify(raw);
      if(pack.build<=Math.max(build,Number(storage.getItem(key+'.floor'))))return null;
      return {version:String(pack.version),apply(){
        if(blocked())throw Error('Selesaikan transaksi tertunda dahulu.');
        storage.setItem(key,raw);location.replace('./index.html');
      }};
    }
  };
  if(location.pathname.endsWith('/bundled.html'))return;
  const fallback=()=>location.replace('./bundled.html');
  async function start(){
    const raw=storage.getItem(key);
    if(!raw)return fallback();
    if(storage.getItem(key+'.trial'))throw Error('Startup interrupted');
    const pack=await verify(raw);
    if(pack.build<Number(storage.getItem(key+'.floor')))throw Error('Older build');
    build=pack.build;
    storage.setItem(key+'.trial','1');
    const timer=setTimeout(revert,25000);
    window.adnOTA.ready=()=>{
      storage.setItem(key+'.floor',String(build));
      storage.removeItem(key+'.trial');clearTimeout(timer);
    };
    document.open();document.write(pack.html);document.close();
  }
  function revert(){
    storage.removeItem(key);storage.removeItem(key+'.trial');fallback();
  }
  start().catch(revert);
})();
