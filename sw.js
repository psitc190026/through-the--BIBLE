// App shell only: small and reliable. The Bibles are saved by the page into "throughbible-bibles".
const CACHE="throughbible-v3";
const KEEP=["throughbible-state","throughbible-bibles"];
const FILES=["./","index.html","manifest.webmanifest","icon-192.png","icon-512.png"];
self.addEventListener("install",e=>{e.waitUntil(caches.open(CACHE).then(c=>c.addAll(FILES)).then(()=>self.skipWaiting()));});
self.addEventListener("activate",e=>{e.waitUntil(caches.keys().then(ks=>Promise.all(ks.filter(k=>k!==CACHE&&!KEEP.includes(k)).map(k=>caches.delete(k)))).then(()=>self.clients.claim()));});
self.addEventListener("fetch",e=>{
  const req=e.request;if(req.method!=="GET")return;
  const url=new URL(req.url);if(url.origin!==location.origin)return;
  const isBible=url.pathname.endsWith(".json");
  if(req.mode==="navigate"){
    // Fresh page when online, saved page when offline.
    e.respondWith(fetch(req).then(res=>{const cp=res.clone();caches.open(CACHE).then(c=>c.put("index.html",cp));return res;}).catch(()=>caches.match("index.html").then(r=>r||caches.match("./"))));
    return;}
  e.respondWith(caches.match(req,{ignoreSearch:true}).then(r=>r||fetch(req).then(res=>{
    if(!isBible&&res.ok){const cp=res.clone();caches.open(CACHE).then(c=>c.put(req,cp));}
    return res;})));
});
async function checkReminder(){
  const c=await caches.open("throughbible-state");const r=await c.match("state.json");if(!r)return;const s=await r.json();if(!s.notify)return;
  const p=s.start.split("-"),start=new Date(+p[0],+p[1]-1,+p[2]),n=new Date(),today=new Date(n.getFullYear(),n.getMonth(),n.getDate());
  const t=Math.round((today-start)/864e5);if(t<0||t>=365)return;
  if(s.done&&s.done[t])return;
  const [hh,mm]=s.remind.split(":").map(Number);if(n.getHours()*60+n.getMinutes()<hh*60+mm)return;
  const shown=await c.match("shown-"+t);if(shown)return;
  await c.put("shown-"+t,new Response("1"));
  await self.registration.showNotification("Time to read your Bible",{body:"Day "+(t+1)+(s.labels&&s.labels[t]?": "+s.labels[t]:""),icon:"icon-192.png",badge:"icon-192.png",tag:"reading"});
}
self.addEventListener("periodicsync",e=>{if(e.tag==="reading-reminder")e.waitUntil(checkReminder());});
self.addEventListener("notificationclick",e=>{e.notification.close();e.waitUntil(self.clients.matchAll({type:"window"}).then(cs=>{for(const c of cs){if("focus" in c)return c.focus();}return self.clients.openWindow("./");}));});
