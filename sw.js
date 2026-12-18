/* Panta offline cache. Change VERSION whenever you upload a new index.html. */
const VERSION='panta-v2';
const SHELL=['./','./index.html','./buyer.html','./config.js','./cloud.js','./manifest.webmanifest','./icons/icon-192.png','./icons/icon-512.png','./icons/maskable-512.png'];
const RUNTIME=['fonts.googleapis.com','fonts.gstatic.com','cdn.jsdelivr.net'];
self.addEventListener('install',e=>{e.waitUntil(caches.open(VERSION).then(c=>c.addAll(SHELL)).then(()=>self.skipWaiting()))});
self.addEventListener('activate',e=>{e.waitUntil(caches.keys().then(ks=>Promise.all(ks.filter(k=>k.startsWith('panta-')&&k!==VERSION&&k!==VERSION+'-rt').map(k=>caches.delete(k)))).then(()=>self.clients.claim()))});
self.addEventListener('fetch',e=>{
  const r=e.request;if(r.method!=='GET')return;
  const u=new URL(r.url);
  if(u.origin===location.origin&&u.pathname.endsWith('/config.js')){e.respondWith(fetch(r).then(res=>{caches.open(VERSION).then(c=>c.put(r,res.clone()));return res}).catch(()=>caches.match(r)));return}
  if(u.origin===location.origin){
    /* App files: show the saved copy at once, refresh it in the background */
    e.respondWith(caches.open(VERSION).then(async c=>{
      const hit=await c.match(r,{ignoreSearch:true})||(r.mode==='navigate'?await c.match('./index.html'):null);
      const net=fetch(r).then(res=>{if(res.ok)c.put(r,res.clone());return res}).catch(()=>hit);
      return hit||net;
    }));
  }else if(RUNTIME.includes(u.hostname)){
    /* Fonts and the offline-AI library: keep a copy for offline use */
    e.respondWith(caches.open(VERSION+'-rt').then(async c=>{const hit=await c.match(r);if(hit)return hit;const res=await fetch(r);if(res.ok||res.type==='opaque')c.put(r,res.clone());return res}));
  }
  /* Everything else (AI server, sensor, model files) goes straight to the network.
     Offline-AI model files are stored by the AI library itself. */
});
