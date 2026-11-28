function toast(text){const t=document.getElementById('toast');t.textContent=text;t.style.display='block';clearTimeout(window._t);window._t=setTimeout(()=>t.style.display='none',6000)}
function ref(prefix){return prefix+'-'+Math.floor(10000+Math.random()*89999)}
function log(text){const l=document.getElementById('log');if(!l)return;const d=document.createElement('div');d.textContent=new Date().toLocaleTimeString()+' · '+text;l.prepend(d)}
