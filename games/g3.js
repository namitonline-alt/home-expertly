// Shared helpers for the new-look games: language, icons, messages.
(function(){
let l="en";try{l=String(localStorage.getItem("hx3_lang")||"en").replace(/"/g,"")}catch(e){}
const T=(en,hn,hi)=>l==="hi"?hi:l==="hn"||l==="gz"?hn:en;
// the accent colour picked in the app (names as in HXCOLS of index.html)
try{const k={pink:["#B04C6F","#F9D2DE"],lavender:["#7D69AC","#E0D9F2"],sky:["#2A7AAF","#CFE5F4"],green:["#1F6B4E","#CFE7D9"],cyan:["#16757B","#CBE8E9"],blue:["#2C4F94","#D2DDF3"],mocha:["#80604C","#ECDDCF"]}[localStorage.getItem("hx3_col")],e=document.documentElement.style;if(k){e.setProperty("--k",k[0]);e.setProperty("--kf",k[1])}}catch(e){}
document.documentElement.lang=l==="hi"?"hi":l==="hn"?"hi-Latn":"en";
const P={back:'M15 5l-7 7 7 7',on:'M4 9.5v5h3.5L12 18.5v-13L7.5 9.5zM15.5 9a4 4 0 0 1 0 6M18 6.5a8 8 0 0 1 0 11',off:'M4 9.5v5h3.5L12 18.5v-13L7.5 9.5zM16 9.5l5 5M21 9.5l-5 5',play:'M8 5l11 7-11 7z',pause:'M8 5v14M16 5v14',next:'M5 12h13M13 6l6 6-6 6',hint:'M9 18h6M10 21h4M12 3a6 6 0 0 0-3.6 10.8c.7.6 1.1 1.3 1.1 2.2h5c0-.9.4-1.6 1.1-2.2A6 6 0 0 0 12 3z',undo:'M8 5L4 9l4 4M4 9h10a5.5 5.5 0 0 1 0 11H8',mix:'M3 7h3c5 0 7 10 12 10h3M3 17h3c2 0 3.400-1.600 4.600-3.500M13.500 10.400C14.700 8.500 16 7 18 7h3M18.500 4.500L21 7l-2.500 2.500M18.500 14.500L21 17l-2.500 2.500',again:'M19.500 12a7.500 7.500 0 1 1-2.300-5.400M19.500 3.500v4h-4'};
const I=k=>`<svg class="i" viewBox="0 0 24 24" aria-hidden="true"><path d="${P[k]}"/></svg>`;
let tt;const toast=m=>{let t=document.getElementById("toast");if(!t){t=document.createElement("div");t.id="toast";t.setAttribute("role","status");document.body.appendChild(t)}t.textContent=m;t.classList.add("on");clearTimeout(tt);tt=setTimeout(()=>t.classList.remove("on"),2200)};
// bottom sheet: title, text, [[label, fn, primary], ...]
const sheet=(h,p,bs)=>{const o=document.createElement("div");o.className="ov";o.innerHTML=`<div role="dialog" aria-modal="true"><h2></h2><p></p><div class="r"></div></div>`;o.querySelector("h2").textContent=h;const pe=o.querySelector("p");p?pe.textContent=p:pe.remove();bs.forEach(([t,f,pr])=>{const b=document.createElement("button");b.className="b"+(pr?" p":"");b.textContent=t;b.onclick=()=>{o.remove();f&&f()};o.querySelector(".r").appendChild(b)});o.onclick=e=>{if(e.target===o){o.remove()}};document.body.appendChild(o);return o};
const snd=()=>{try{return localStorage.getItem("hz_snd")!=="0"}catch(e){return true}};
const sndBtn=(el,f)=>{const u=()=>{el.innerHTML=I(snd()?"on":"off");el.setAttribute("aria-label",snd()?T("Sound is on","Awaaz chalu hai","आवाज़ चालू है"):T("Sound is off","Awaaz band hai","आवाज़ बंद है"))};u();el.onclick=()=>{try{localStorage.setItem("hz_snd",snd()?"0":"1")}catch(e){}u();f&&f(snd())}};
const get=(k,d)=>{try{return JSON.parse(localStorage.getItem(k))||d}catch(e){return d}},set=(k,v)=>{try{localStorage.setItem(k,JSON.stringify(v))}catch(e){}};
window.G3={T,I,toast,sheet,snd,sndBtn,get,set,lang:l,still:matchMedia("(prefers-reduced-motion:reduce)").matches};
})();
