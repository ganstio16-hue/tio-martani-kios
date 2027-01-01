const CACHE_NAME = 'tio-martani-v32-adn-pwa';
const shell = ['./', './index.html', './manifest.webmanifest', './icons/icon-180.png', './icons/icon-192.png', './icons/icon-512.png'];
const allowed = new Set(shell.map(path=>new URL(path,self.registration.scope).href));
const index = new URL('./index.html',self.registration.scope).href;
const home = new URL('./',self.registration.scope).href;

self.addEventListener('install',event=>{
  event.waitUntil((async()=>{
    const cache=await caches.open(CACHE_NAME);
    await cache.addAll(shell.map(path=>new Request(new URL(path,self.registration.scope),{cache:'reload'})));
    await self.skipWaiting();
  })());
});
self.addEventListener('activate',event=>{
  event.waitUntil((async()=>{
    for(const key of await caches.keys()){
      if(key.startsWith('tio-martani-')&&key!==CACHE_NAME)await caches.delete(key);
    }
    await self.clients.claim();
  })());
});
self.addEventListener('fetch',event=>{
  const request=event.request;
  if(request.method!=='GET')return;
  const url=new URL(request.url);
  // Only cache static app shell, never API responses or arbitrary paths.
  const clean=new URL(url);clean.search='';clean.hash='';
  if(!allowed.has(clean.href))return;
  event.respondWith((async()=>{
    const cache=await caches.open(CACHE_NAME);
    const key=request.mode==='navigate'&&(clean.href===home||clean.href===index)?index:clean.href;
    try{
      const response=await fetch(request,{cache:'no-store'});
      if(response.ok){
        try{await cache.put(key,response.clone());}catch(_){}
      }
      return response;
    }catch(_){
      return (await cache.match(key)) || Response.error();
    }
  })());
});
