import AppKit

/// The phone remote's page, styled like the app's window: aurora, mascot, status pill, activity feed.
/// Self-contained (nothing is loaded from the internet) and free of backslashes, so it stays readable here.
enum RemotePage {
    /// The Home Screen icon: the page's own mascot drawing on the app's dark background.
    static func icon() -> Data? {
        guard let start = html.range(of: "<svg viewBox"), let open = html.range(of: ">", range: start.upperBound..<html.endIndex),
              let end = html.range(of: "</svg>", range: open.upperBound..<html.endIndex) else { return nil }
        let svg = "<svg xmlns='http://www.w3.org/2000/svg' width='180' height='180' viewBox='-10 -12 150 150'>"
            + "<rect x='-10' y='-12' width='150' height='150' fill='#141221'/>" + html[open.upperBound..<end.lowerBound] + "</svg>"
        guard let image = NSImage(data: Data(svg.utf8)),
              let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 180, pixelsHigh: 180, bitsPerSample: 8,
                                            samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                            colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0) else { return nil }
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: bitmap)
        image.draw(in: NSRect(x: 0, y: 0, width: 180, height: 180))
        NSGraphicsContext.restoreGraphicsState()
        return bitmap.representation(using: .png, properties: [:])
    }

    static let html = """
    <!doctype html><html lang="en"><head><meta charset="utf-8">
    <meta name="viewport" content="width=device-width,initial-scale=1,maximum-scale=1,user-scalable=no,viewport-fit=cover">
    <meta name="apple-mobile-web-app-capable" content="yes">
    <meta name="apple-mobile-web-app-title" content="OpenClick">
    <link rel="apple-touch-icon" href="/icon.png">
    <meta name="apple-mobile-web-app-status-bar-style" content="black-translucent">
    <meta name="theme-color" content="#141221"><title>OpenClick Remote</title>
    <style>
    *{box-sizing:border-box;-webkit-tap-highlight-color:transparent}
    html,body{touch-action:pan-x pan-y}
    body{margin:0;min-height:100vh;background:#141221;color:#fff;font:15px ui-rounded,-apple-system,sans-serif;overflow-x:hidden}
    .aurora{position:fixed;inset:0;pointer-events:none;overflow:hidden;opacity:.55}
    .aurora i{position:absolute;border-radius:50%;filter:blur(70px);animation:drift 18s ease-in-out infinite alternate}
    .aurora i:nth-child(1){width:260px;height:260px;left:-60px;top:-40px;background:#ff8033}
    .aurora i:nth-child(2){width:300px;height:300px;right:-90px;top:38%;background:#734cf2;animation-delay:-6s}
    .aurora i:nth-child(3){width:240px;height:240px;left:5%;bottom:-60px;background:#33bf99;animation-delay:-11s}
    @keyframes drift{to{transform:translate(50px,40px)}}
    main{position:relative;max-width:440px;margin:0 auto;padding:calc(16px + env(safe-area-inset-top)) 16px calc(24px + env(safe-area-inset-bottom))}
    .pill{display:inline-flex;align-items:center;gap:6px;padding:5px 11px;border-radius:99px;font-size:12px;background:rgba(52,199,89,.18)}
    .pill b{width:8px;height:8px;border-radius:50%;background:#34c759}
    .busy .pill{background:rgba(255,140,51,.2)}.busy .pill b{background:#ff8c33;animation:beat 1s infinite}
    .off .pill{background:rgba(255,69,58,.2)}.off .pill b{background:#ff453a}
    @keyframes beat{50%{transform:scale(1.5)}}
    .hero{display:flex;justify-content:center;height:170px;background:radial-gradient(circle,rgba(255,140,51,.35),transparent 62%)}
    .hero canvas{width:190px;height:190px;margin-top:-10px}
    .hero{cursor:pointer;touch-action:manipulation}
    .hero svg.jump{animation:jump .7s}.hero svg.no{animation:shake .5s 3}
    @keyframes jump{20%{transform:scale(1.15,.7)}55%{transform:translateY(-34px) scale(.92,1.1)}80%{transform:scale(1.08,.9)}}
    @keyframes shake{25%{transform:rotate(-10deg)}75%{transform:rotate(10deg)}}
    .hero svg{width:150px;height:150px;margin-top:8px;animation:bob 3.1s ease-in-out infinite;filter:drop-shadow(0 6px 8px rgba(0,0,0,.25))}
    .busy .hero svg{animation-duration:1.05s}
    @keyframes bob{50%{transform:translateY(-7px)}}
    .eyes{transform-origin:65px 63px;animation:blink 3.5s infinite}
    @keyframes blink{0%,95%,100%{transform:scaleY(1)}97%{transform:scaleY(.08)}}
    .hint{text-align:center;font-weight:500;margin:0 0 14px;opacity:.85}
    .glass{background:rgba(255,255,255,.07);border:1px solid rgba(255,255,255,.12)}
    .composer{display:flex;align-items:center;gap:8px;padding:6px 6px 6px 16px;border-radius:26px}
    .composer input{flex:1;min-width:0;background:none;border:0;outline:0;color:#fff;font:16px ui-rounded,-apple-system,sans-serif}
    button{font:600 13px ui-rounded,-apple-system,sans-serif;color:#fff;cursor:pointer}
    button:active{transform:scale(.95)}
    .go{width:38px;height:38px;border:0;border-radius:50%;background:linear-gradient(135deg,#ff8c33,#ff5980);font-size:19px}
    .chips{display:grid;grid-template-columns:1fr 1fr 1fr;gap:8px;margin-top:10px}
    .chips button{padding:12px 4px;border-radius:14px}
    .stop{width:100%;margin-top:8px;padding:12px;border-radius:14px;border:1px solid rgba(255,89,128,.7);background:rgba(255,89,128,.14)}
    .go.voice{position:relative;flex:none;background:rgba(255,255,255,.14);display:flex;align-items:center;justify-content:center}
    .voice i{position:absolute;inset:0;border-radius:50%;border:2px solid #ff5980;opacity:0;pointer-events:none}
    .voice.on{background:linear-gradient(135deg,#ff8c33,#ff5980)}
    .voice.on i{animation:ring 1.4s ease-out infinite}.voice.on i+i{animation-delay:.7s}
    @keyframes ring{from{transform:scale(1);opacity:.9}to{transform:scale(1.8);opacity:0}}
    .pad{height:220px;margin-top:10px;border-radius:18px;display:flex;align-items:center;justify-content:center;text-align:center;padding:20px;font-size:12px;color:rgba(255,255,255,.45);touch-action:none;user-select:none;-webkit-user-select:none}
    .stop.start{border-color:rgba(52,199,89,.8);background:rgba(52,199,89,.22)}
    .said{text-align:center;font-weight:600;margin:8px 0 0;min-height:19px}
    .said.pop,.stop.pop{animation:pop .45s}
    @keyframes pop{0%{transform:scale(.8);opacity:.2}60%{transform:scale(1.06);opacity:1}100%{transform:scale(1)}}
    .view{height:240px;margin-top:8px;border-radius:14px;overflow:hidden;touch-action:none;user-select:none;-webkit-user-select:none}
    .view img{display:block;width:100%;transform-origin:0 0;pointer-events:none;-webkit-touch-callout:none}
    .feed{margin-top:14px;padding:12px;border-radius:16px;min-height:110px}
    .row{display:flex;gap:8px;margin-bottom:8px;font-size:13px;line-height:1.4;overflow-wrap:anywhere}
    .row em{flex:none;width:19px;height:19px;border-radius:50%;text-align:center;font-style:normal;font-size:11px;line-height:19px;background:rgba(255,255,255,.14)}
    .empty{opacity:.55;text-align:center;margin:26px 0}
    </style></head><body>
    <div class="aurora"><i></i><i></i><i></i></div>
    <main>
    <span class="pill"><b></b><span id="state">Connecting…</span></span>
    <button class="glass" id="style" style="float:right;padding:5px 11px;border-radius:99px;font-size:12px">Mascot</button>
    <div class="hero" id="hero" role="button" aria-label="Poke the mascot">
    <canvas id="clicky" hidden></canvas>
    <svg viewBox="0 0 130 130" role="img" aria-label="OpenClick mascot">
    <defs>
    <linearGradient id="o" x1="0" y1="0" x2="0" y2="1"><stop offset="0" stop-color="#ff9e4d"/><stop offset="1" stop-color="#ed6633"/></linearGradient>
    <linearGradient id="l" x1="0" y1="0" x2="0" y2="1"><stop offset="0" stop-color="#73c74d"/><stop offset="1" stop-color="#409433"/></linearGradient>
    </defs>
    <path transform="translate(62 2) rotate(-15 0 30)" d="M0 0V27L8 21L14 32L19 29L12 18L26 17Z" fill="#fff" stroke="#291f1a" stroke-width="2"/>
    <ellipse cx="51" cy="17" rx="15" ry="7.5" transform="rotate(-28 66 17)" fill="url(#l)"/>
    <rect x="15" y="18" width="100" height="94" rx="47" fill="url(#o)"/>
    <circle cx="35" cy="77" r="7" fill="#fff" opacity=".22"/><circle cx="95" cy="77" r="7" fill="#fff" opacity=".22"/>
    <g class="eyes"><ellipse cx="45" cy="63" rx="10" ry="12" fill="#fff"/><ellipse cx="85" cy="63" rx="10" ry="12" fill="#fff"/>
    <g id="pupils"><circle cx="47" cy="64" r="5" fill="#291f1a"/><circle cx="87" cy="64" r="5" fill="#291f1a"/></g></g>
    <path d="M55 82Q65 94 75 82" fill="none" stroke="#291f1a" stroke-width="3.5" stroke-linecap="round"/>
    </svg></div>
    <p id="bubble" style="text-align:center;font-weight:700;margin:-8px 0 4px;min-height:18px"></p>
    <p class="hint" id="talkhint">Type below, or tap the mic to speak.</p>
    <form class="composer glass" id="f"><input id="t" placeholder="Ask or tell me what to do…" autocomplete="off" enterkeyhint="send"><button type="button" class="go voice" id="mic" aria-label="Voice input"><i></i><i></i><svg viewBox="0 0 24 24" width="19" height="19" fill="none" stroke="#fff" stroke-width="2" stroke-linecap="round"><rect x="9" y="3" width="6" height="11" rx="3" fill="#fff"/><path d="M5 11a7 7 0 0 0 14 0M12 18v3"/></svg></button><button class="go" aria-label="Send">↑</button></form>
    <div class="chips">
    <button class="glass" data-c="open new tab">New tab</button><button class="glass" data-c="close tab">Close tab</button><button class="glass" data-c="press enter">Enter</button>
    <button class="glass" data-c="previous tab">◀ Tab</button><button class="glass" data-c="next tab">Tab ▶</button><button class="glass" data-c="switch app">Switch app</button>
    <button class="glass" data-c="zoom out">Zoom −</button><button class="glass" data-c="actual size">Actual size</button><button class="glass" data-c="zoom in">Zoom +</button>
    <button class="glass" data-c="scroll up">Scroll up</button><button class="glass" data-c="scroll down">Scroll down</button><button class="glass" data-c="what can you do">Help</button>
    </div>
    <div class="chips" style="grid-template-columns:1fr"><button class="glass" id="see">Show Mac screen</button></div>
    <div class="view glass" id="view" hidden><img id="shot" alt="Your Mac’s screen"></div>
    <div class="pad glass" id="pad">Trackpad: drag to move, tap to click, two fingers to scroll</div>
    <div class="chips"><button class="glass" data-m="c">Click</button><button class="glass" data-m="d">Double</button><button class="glass" data-m="r">Right click</button></div>
    <button class="stop" id="x">Stop</button>
    <p class="said" id="said" aria-live="polite"></p>
    <div class="feed glass" id="feed"><p class="empty">What your Mac does appears here.</p></div>
    </main>
    <script>
    const key=location.hash.slice(1),$=id=>document.getElementById(id);
    async function api(path,method,body){
      try{const r=await fetch(path,{method:method,body:body,headers:{'X-Token':key}});const text=await r.text();
        if(!r.ok){show(text,'off');return null}return text}
      catch(e){show('Mac not reachable','off');return null}
    }
    function show(text,look){$('state').textContent=text;document.body.className=look}
    function say(c){running();api('/command','POST',c)}
    $('f').onsubmit=e=>{e.preventDefault();const v=$('t').value.trim();if(v){say(v);$('t').value=''}};
    document.querySelectorAll('[data-c]').forEach(b=>b.onclick=()=>say(b.dataset.c));
    // Pinching would zoom this page instead of doing anything on the Mac.
    for(const type of ['gesturestart','gesturechange'])document.addEventListener(type,e=>e.preventDefault(),{passive:false});
    let stopped=false,fading=0;
    const pop=el=>{el.classList.remove('pop');void el.offsetWidth;el.classList.add('pop')};
    function running(){stopped=false;$('x').textContent='Stop';$('x').classList.remove('start')}
    function told(text){clearTimeout(fading);$('said').textContent=text;pop($('said'));fading=setTimeout(()=>$('said').textContent='',6000)}
    $('x').onclick=async()=>{
      const starting=stopped;told(starting?'Starting…':'Stopping…');
      const reply=await api(starting?'/start':'/stop','POST');
      if(reply===null){told('Couldn’t reach your Mac.');return}
      if(starting){running();show('Ready','')}
      else{stopped=true;$('x').textContent='Start';$('x').classList.add('start');show('Stopped','off')}
      pop($('x'));told(reply);
    };
    // Movement is added up and sent one request at a time, so it never queues behind the network.
    let dx=0,dy=0,wheel=0,sending=false,taps=[];
    async function flush(){
      if(sending)return;sending=true;
      while(dx||dy||Math.abs(wheel)>=1||taps.length){
        let body;
        if(dx||dy){const x=Math.round(dx),y=Math.round(dy);dx=0;dy=0;if(!x&&!y)continue;body='m '+x+' '+y}
        else if(Math.abs(wheel)>=1){const n=Math.trunc(wheel);wheel-=n;body='s '+n}
        else body=taps.shift();
        if(await api('/mouse','POST',body)===null){dx=dy=wheel=0;taps=[]}
      }
      sending=false
    }
    let from=null,moved=0,fingers=0,began=0;
    const mid=e=>{const all=[...e.touches];return{x:all.reduce((a,t)=>a+t.clientX,0)/all.length,y:all.reduce((a,t)=>a+t.clientY,0)/all.length}};
    $('pad').addEventListener('touchstart',e=>{e.preventDefault();if(e.touches.length===1){moved=0;fingers=0;began=Date.now()}fingers=Math.max(fingers,e.touches.length);from=mid(e)},{passive:false});
    $('pad').addEventListener('touchmove',e=>{e.preventDefault();const now=mid(e),x=now.x-from.x,y=now.y-from.y;from=now;moved+=Math.abs(x)+Math.abs(y);
      if(fingers>1)wheel-=y/14;else{dx+=x*2.4;dy+=y*2.4}flush()},{passive:false});
    $('pad').addEventListener('touchend',e=>{e.preventDefault();if(e.touches.length){from=mid(e);return}
      if(moved<8&&Date.now()-began<300){taps.push(fingers>1?'r':'c');flush()}},{passive:false});
    document.querySelectorAll('[data-m]').forEach(b=>b.onclick=()=>{taps.push(b.dataset.m);flush()});
    // The Mac's screen: a fresh picture about once a second while shown. Pinch to zoom, drag to move, double tap to reset.
    let seeing=false,round=0,z=1,px=0,py=0,pinch=null,lastTap=0;
    function place(){const v=$('view'),i=$('shot'),low=(full,box)=>Math.min(0,box-full*z);
      z=Math.max(1,Math.min(6,z));px=Math.max(low(i.offsetWidth,v.clientWidth),Math.min(0,px));py=Math.max(low(i.offsetHeight,v.clientHeight),Math.min(0,py));
      i.style.transform='translate('+px+'px,'+py+'px) scale('+z+')'}
    function close(why){seeing=false;round++;$('view').hidden=true;$('shot').removeAttribute('src');$('see').textContent='Show Mac screen';if(why)told(why)}
    async function look(mine){
      if(mine!==round)return;
      if(!document.hidden){try{const r=await fetch('/screen',{headers:{'X-Token':key}});
          if(mine!==round)return;if(!r.ok){close(await r.text());return}
          const url=URL.createObjectURL(await r.blob()),old=$('shot').src;
          $('shot').onload=()=>{if(old)URL.revokeObjectURL(old);place()};$('shot').src=url}
        catch(e){close('Couldn’t reach your Mac.');return}}
      setTimeout(()=>look(mine),900)
    }
    $('see').onclick=()=>{if(seeing){close();return}seeing=true;z=1;px=py=0;$('view').hidden=false;$('see').textContent='Hide Mac screen';look(++round)};
    const touch=e=>{const b=$('view').getBoundingClientRect(),a=e.touches[0],c=e.touches[1]||a;
      return{x:(a.clientX+c.clientX)/2-b.left,y:(a.clientY+c.clientY)/2-b.top,d:Math.hypot(a.clientX-c.clientX,a.clientY-c.clientY),n:e.touches.length}};
    $('view').addEventListener('touchstart',e=>{e.preventDefault();pinch=touch(e);
      if(e.touches.length===1){if(Date.now()-lastTap<300){z=1;px=py=0;place()}lastTap=Date.now()}},{passive:false});
    $('view').addEventListener('touchmove',e=>{e.preventDefault();const now=touch(e);
      if(pinch&&now.n===pinch.n){const was=z;if(now.d&&pinch.d)z=Math.max(1,Math.min(6,z*now.d/pinch.d));
        px=now.x-(pinch.x-px)*z/was;py=now.y-(pinch.y-py)*z/was;place()}
      pinch=now},{passive:false});
    $('view').addEventListener('touchend',e=>{pinch=e.touches.length?touch(e):null});
    // Voice: recorded here, sent to your Mac, and turned into text there. Needs the HTTPS link.
    let audio=null;
    function level(v){$('mic').style.boxShadow=v?'0 0 '+Math.round(8+Math.min(1,v*8)*22)+'px '+Math.round(Math.min(1,v*8)*9)+'px rgba(255,89,128,.6)':''}
    function wav(chunks,rate){
      const all=new Float32Array(chunks.reduce((n,c)=>n+c.length,0));let at=0;for(const c of chunks){all.set(c,at);at+=c.length}
      const step=rate/16000,n=Math.floor(all.length/step),view=new DataView(new ArrayBuffer(44+n*2));
      const word=(o,t)=>[...t].forEach((ch,i)=>view.setUint8(o+i,ch.charCodeAt(0)));
      word(0,'RIFF');view.setUint32(4,36+n*2,true);word(8,'WAVEfmt ');view.setUint32(16,16,true);view.setUint16(20,1,true);view.setUint16(22,1,true);
      view.setUint32(24,16000,true);view.setUint32(28,32000,true);view.setUint16(32,2,true);view.setUint16(34,16,true);word(36,'data');view.setUint32(40,n*2,true);
      for(let i=0;i<n;i++){const from=Math.floor(i*step),to=Math.max(from+1,Math.floor((i+1)*step));let sum=0;for(let k=from;k<to;k++)sum+=all[k]||0;
        view.setInt16(44+i*2,Math.max(-1,Math.min(1,sum/(to-from)))*32767,true)}
      return new Blob([view],{type:'audio/wav'})
    }
    let folding=0;
    const fold=()=>{clearTimeout(folding);folding=setTimeout(()=>{if(!audio)$('talkhint').textContent='Type below, or tap the mic to speak.'},4000)};
    async function finish(){
      if(!audio||!audio.node)return;const a=audio;audio=null;
      a.node.disconnect();a.stream.getTracks().forEach(t=>t.stop());const rate=a.context.sampleRate;a.context.close();
      $('mic').classList.remove('on');level(0);
      if(!a.heard){$('talkhint').textContent='I didn’t hear anything';fold();return}
      $('talkhint').textContent='Working it out…';
      const reply=await api('/voice','POST',wav(a.chunks,rate));$('talkhint').textContent=reply||'Type below, or tap the mic to speak.';fold();
    }
    $('mic').onclick=async()=>{
      if(audio){finish();return}
      clearTimeout(folding);
      if(!window.isSecureContext||!navigator.mediaDevices){$('talkhint').textContent='Turn on HTTPS in OpenClick’s Settings on your Mac';return}
      const Context=window.AudioContext||window.webkitAudioContext,a=audio={context:new Context(),chunks:[],heard:false};
      try{a.stream=await navigator.mediaDevices.getUserMedia({audio:{echoCancellation:true,noiseSuppression:true}})}
      catch(e){audio=null;a.context.close();$('talkhint').textContent='Microphone blocked. Allow it for this page.';return}
      await a.context.resume();
      a.node=a.context.createScriptProcessor(4096,1,1);
      const began=Date.now();let quiet=began;
      a.node.onaudioprocess=e=>{const data=e.inputBuffer.getChannelData(0);a.chunks.push(new Float32Array(data));
        let sum=0;for(const v of data)sum+=v*v;const loud=Math.sqrt(sum/data.length);level(loud);
        if(loud>.02){a.heard=true;quiet=Date.now()}
        // Stops by itself: after a pause, after silence, or at 20 seconds.
        const now=Date.now();if((a.heard&&now-quiet>1400)||(!a.heard&&now-began>6000)||now-began>19000)finish()};
      a.context.createMediaStreamSource(a.stream).connect(a.node);a.node.connect(a.context.destination);
      $('mic').classList.add('on');$('talkhint').textContent='Listening… tap to stop';
    };
    const kinds=[['Task:','●'],['Claude:','✦'],['Step','➤'],['Done','✓'],['Error','!']];
    let last='';
    function draw(lines){
      const text=lines.join('|');if(!lines.length||text===last)return;last=text;
      $('feed').replaceChildren(...lines.map(line=>{
        const kind=kinds.find(k=>line.startsWith(k[0]));
        const row=document.createElement('div'),icon=document.createElement('em'),words=document.createElement('span');
        row.className='row';icon.textContent=kind?kind[1]:'i';
        words.textContent=line.startsWith('Task:')||line.startsWith('Claude:')?line.slice(line.indexOf(':')+1).trim():line;
        row.append(icon,words);return row}));
    }
    async function poll(){
      if(!document.hidden){const x=await api('/status','GET');
        if(x!==null){const lines=x.split(String.fromCharCode(10)).filter(Boolean),head=lines.shift()||'Ready';
          if(head!=='Ready')running();if(stopped)show('Stopped','off');else show(head,head==='Ready'?'':'busy');draw(lines)}}
      setTimeout(poll,1500)
    }
    poll();
    </script>
    <script>
    \(MascotScript.js)
    // 3D or flat (your choice is remembered on this phone); the eyes follow your finger.
    (()=>{
    const canvas=$('clicky'),flat=$('hero').querySelector('svg'),toggle=$('style');
    const speak=()=>{$('bubble').textContent='No no!';setTimeout(()=>$('bubble').textContent='',2000);
      if(clip){clip.currentTime=0;clip.play().catch(()=>{})}};
    let clip=null;   // made by the Mac's own voice, fetched once
    fetch('/nono.wav').then(r=>r.ok?r.blob():null).then(b=>{if(b)clip=new Audio(URL.createObjectURL(b))}).catch(()=>{});
    const saved=v=>{try{return v?localStorage.setItem('mascot',v):localStorage.getItem('mascot')}catch(e){return null}};
    let clicky=null,use3D=saved()!=='2d';
    function apply(){
      if(use3D&&!clicky){canvas.hidden=false;clicky=makeClicky(canvas,190,speak)}
      const on=use3D&&!!clicky;canvas.hidden=!on;flat.style.display=on?'none':'';toggle.textContent=on?'Mascot: 3D':'Mascot: 2D'}
    toggle.onclick=()=>{use3D=!use3D;saved(use3D?'3d':'2d');apply()};
    apply();
    let tapped=0;
    flat.onclick=()=>{const t=Date.now();flat.classList.remove('jump','no');void flat.offsetWidth;
      if(t-tapped<450){flat.classList.add('no');speak();tapped=0}else{flat.classList.add('jump');tapped=t}};
    let gaze=[0,0];
    const follow=(x,y)=>{const b=$('hero').getBoundingClientRect(),dx=x-(b.left+b.width/2),dy=(b.top+b.height/2)-y,
      s=Math.max(Math.hypot(dx,dy),220);gaze=[dx/s,dy/s];$('pupils').setAttribute('transform','translate('+gaze[0]*6+' '+(-gaze[1]*6)+')')};
    for(const type of ['pointermove','pointerdown'])addEventListener(type,e=>follow(e.clientX,e.clientY),true);
    addEventListener('touchmove',e=>follow(e.touches[0].clientX,e.touches[0].clientY),{capture:true,passive:true});
    setInterval(()=>{if(!clicky)return;
      if($('mic').classList.contains('on')){clicky.state(gaze[0],gaze[1],'listening');return}const look=document.body.className;
      clicky.state(gaze[0],gaze[1],look==='busy'?'working':look==='off'?'sad':document.activeElement===$('t')?'listening':'idle')},80);
    })();
    </script></body></html>
    """
}
