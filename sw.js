// App shell only: small and reliable. The Bibles are saved by the page into "throughbible-bibles".
const CACHE="throughbible-v10";
const KEEP=["throughbible-state","throughbible-bibles"];
const FILES=["./","index.html","manifest.webmanifest","icon-192.png","icon-512.png"];
self.addEventListener("install",e=>{e.waitUntil(caches.open(CACHE).then(c=>c.addAll(FILES)).then(()=>self.skipWaiting()));});
self.addEventListener("activate",e=>{e.waitUntil(caches.keys().then(ks=>Promise.all(ks.filter(k=>k!==CACHE&&!KEEP.includes(k)).map(k=>caches.delete(k)))).then(()=>self.clients.claim()));});
self.addEventListener("fetch",e=>{
  const req=e.request;if(req.method!=="GET")return;
  const url=new URL(req.url);if(url.origin!==location.origin)return;
  const isBible=url.pathname.endsWith(".json");
  if(req.mode==="navigate"){
    // Fresh page when the internet answers quickly; otherwise open the saved copy at once.
    // A slow or patchy connection never keeps the app from opening, and the fresh copy is still saved when it arrives.
    const saved=()=>caches.match("index.html").then(r=>r||caches.match("./"));
    const net=fetch(req).then(res=>{if(res.ok){const cp=res.clone();caches.open(CACHE).then(c=>c.put("index.html",cp));}return res;});
    e.respondWith(new Promise(resolve=>{let done=false;
      const useSaved=()=>saved().then(r=>{if(!done&&r){done=true;resolve(r);}});
      const t=setTimeout(useSaved,3000);
      net.then(res=>{clearTimeout(t);if(!done){done=true;resolve(res);}}).catch(()=>{clearTimeout(t);saved().then(r=>{if(!done){done=true;resolve(r||Response.error());}});});
    }));
    e.waitUntil(net.catch(()=>{}));
    return;}
  e.respondWith(caches.match(req,{ignoreSearch:true}).then(r=>r||fetch(req).then(res=>{
    if(!isBible&&res.ok){const cp=res.clone();caches.open(CACHE).then(c=>c.put(req,cp));}
    return res;})));
});
function reminderText(slot,t,info){const left=info.total-info.read;
  if(slot===0)return{title:"Good morning! Time for God\u2019s Word",body:"Day "+(t+1)+": "+info.label+" ("+info.total+" chapter"+(info.total>1?"s":"")+")"};
  if(slot===1)return{title:info.read?"Keep going, you\u2019re doing well":"Have you started today\u2019s reading?",body:info.read?info.read+" of "+info.total+" chapters read. Next: "+info.next:"Day "+(t+1)+": "+info.label};
  return{title:"Don\u2019t miss today\u2019s reading",body:left+" chapter"+(left>1?"s":"")+" left. Next: "+info.next};}
async function checkReminder(){
  const c=await caches.open("throughbible-state");const r=await c.match("state.json");if(!r)return;const s=await r.json();if(!s.notify||!s.reminders)return;
  const p=s.start.split("-"),start=new Date(+p[0],+p[1]-1,+p[2]),n=new Date(),today=new Date(n.getFullYear(),n.getMonth(),n.getDate());
  const t=Math.round((today-start)/864e5);if(t<0||t>=365)return;
  if(s.done&&s.done[t])return;const info=s.info&&s.info[t];if(!info||!info.total)return;
  const nowM=n.getHours()*60+n.getMinutes();
  // The latest reminder whose time has passed today and has not been shown yet. Earlier missed ones are skipped, so you never get a pile at once.
  let due=-1;s.reminders.forEach((rm,i)=>{if(!rm.on)return;const [hh,mm]=rm.t.split(":").map(Number);if(hh*60+mm<=nowM)due=i;});
  if(due<0)return;
  if(await c.match("shown-"+t+"-"+due))return;
  for(let i=0;i<=due;i++)await c.put("shown-"+t+"-"+i,new Response("1"));
  const x=reminderText(due,t,info);
  await self.registration.showNotification(x.title,{body:x.body,icon:"icon-192.png",badge:"icon-192.png",tag:"reading"});
}
self.addEventListener("periodicsync",e=>{if(e.tag==="reading-reminder")e.waitUntil(checkReminder());});
self.addEventListener("notificationclick",e=>{e.notification.close();e.waitUntil(self.clients.matchAll({type:"window"}).then(cs=>{for(const c of cs){if("focus" in c)return c.focus();}return self.clients.openWindow("./");}));});
