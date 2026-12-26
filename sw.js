// HomeZy service worker: app shell offline, network-first for the page, cache fonts.
const V="hx-v503";const SHELL=["/index.html","/manifest.json","/icon-192.png","/icon-512.png","/chime.wav"];const GAMES=["/games/common.css","/games/fx.js","/games/chess.html","/games/ludo.html","/games/snl.html","/games/mahjong.html","/games/memory.html","/glx/bill.png","/glx/book.png","/glx/box.png","/glx/car.png","/glx/folder.png","/glx/game.png","/glx/hero.jpg","/glx/job.png","/glx/logo-h.jpg","/glx/menu.png","/glx/report.png","/glx/room.jpg","/glx/steth.png"];
self.addEventListener("install",e=>{e.waitUntil(caches.open(V).then(c=>c.addAll(SHELL).then(()=>{(async()=>{for(const g of GAMES.filter(x=>x.startsWith("/glx/"))){try{await c.add(g)}catch(x){}}})()})).then(()=>self.skipWaiting()))});
self.addEventListener("activate",e=>{e.waitUntil(caches.keys().then(ks=>Promise.all(ks.filter(k=>k!==V&&k!=="hx-share").map(k=>caches.delete(k)))).then(()=>self.clients.claim()))});
self.addEventListener("fetch",e=>{const r=e.request;const u=new URL(r.url);
 if(r.method==="POST"&&u.origin===location.origin&&u.pathname==="/share"){e.respondWith((async()=>{try{const fd=await r.formData(),fs=fd.getAll("files").filter(f=>f&&f.size),c=await caches.open("hx-share");for(const[i,f]of fs.entries())await c.put("/share-file/"+Date.now()+"-"+i,new Response(f,{headers:{"content-type":f.type||"application/octet-stream","x-name":encodeURIComponent(f.name||"report")}}));if(!fs.length){const tx=[fd.get("url"),fd.get("text"),fd.get("title")].map(x=>typeof x==="string"?x:"").join(" "),m=tx.match(/https?:\/\/\S+/);if(m)return Response.redirect("/?sharel="+encodeURIComponent(m[0])+"&sharet="+encodeURIComponent(String(fd.get("title")||"").slice(0,120)),303)}return Response.redirect("/?share="+fs.length,303)}catch(x){return Response.redirect("/",303)}})());return}
 if(r.method!=="GET")return;
 if(u.hostname.endsWith("supabase.co"))return; // data sync always live
 if(r.mode==="navigate"&&(u.pathname.startsWith("/games/")||/^\/[a-z0-9_-]+\.html$/i.test(u.pathname)&&u.pathname!=="/index.html")){e.respondWith(fetch(r).then(res=>{const cp=res.clone();caches.open(V).then(c=>c.put(r,cp));return res}).catch(()=>caches.match(r)));return}
 if(r.mode==="navigate"){const net=fetch(r).then(res=>{if(res.ok){const cp=res.clone();caches.open(V).then(c=>c.put("/index.html",cp))}return res});e.waitUntil(net.catch(()=>{}));
  // slow internet: if the network takes more than 4 s, open the saved copy at once (the new one is saved for next time)
  e.respondWith(caches.match("/index.html").then(cached=>{if(!cached)return net;return Promise.race([net.catch(()=>cached),new Promise(ok=>setTimeout(()=>ok(cached),4000))])}));return}
 if(u.origin===location.origin||u.hostname.includes("fonts.g")){e.respondWith(caches.match(r).then(m=>m||fetch(r).then(res=>{if(res.ok||res.type==="opaque"){const cp=res.clone();caches.open(V).then(c=>c.put(r,cp))}return res})))}
});
// phone notifications
self.addEventListener("push",e=>{let d={};try{d=e.data?e.data.json():{}}catch(x){d={title:"HomeZy",body:e.data&&e.data.text()}}
 e.waitUntil(self.registration.showNotification(d.title||"HomeZy",{body:d.body||"",icon:"/icon-192.png",badge:"/icon-192.png",tag:d.tag||"hx",renotify:true,vibrate:[90,60,90,60,200],data:{url:d.url||"/"}}).then(()=>self.clients.matchAll({type:"window"})).then(cs=>cs.forEach(c=>c.postMessage({t:"push"}))))});
self.addEventListener("notificationclick",e=>{e.notification.close();const url=(e.notification.data&&e.notification.data.url)||"/";
 if(/^https?:/.test(url)&&!url.startsWith(self.location.origin)){e.waitUntil(self.clients.openWindow(url));return}
 e.waitUntil(self.clients.matchAll({type:"window",includeUncontrolled:true}).then(cs=>{for(const c of cs){if("focus" in c){c.navigate&&c.navigate(url).catch(()=>{});return c.focus()}}return self.clients.openWindow(url)}))});
