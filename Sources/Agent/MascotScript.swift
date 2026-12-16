/// Clicky in 3D, shared by the Mac window and the phone page. The shape is computed by the graphics
/// chip, so there is no model file. No backslashes, so it stays readable inside Swift.
/// `makeClicky(canvas, points, saidNo)` returns `{state(x, y, mood), poke()}`, or null without WebGL.
enum MascotScript {
    static let js = """
    function makeClicky(canvas,points,saidNo){
      const gl=canvas.getContext('webgl',{premultipliedAlpha:true,antialias:true});
      if(!gl)return null;
      const vertex='attribute vec2 p;void main(){gl_Position=vec4(p,0.,1.);}';
      const fragment=`
      precision highp float;
      uniform vec2 size,look;uniform float turn,lift,squash,eyeL,eyeR,smile,open,hand,swing,finger;
      float ell(vec3 p,vec3 r){float k=length(p/r);return (k-1.)*min(min(r.x,r.y),r.z);}
      float cap(vec3 p,vec3 a,vec3 b,float r){vec3 q=p-a,e=b-a;return length(q-e*clamp(dot(q,e)/dot(e,e),0.,1.))-r;}
      mat2 rot(float a){return mat2(cos(a),-sin(a),sin(a),cos(a));}
      float arrow(vec3 p){
        vec2 q=p.xy;vec2 v[7];
        v[0]=vec2(0.,.42);v[1]=vec2(0.,0.);v[2]=vec2(.09,.09);v[3]=vec2(.16,-.07);v[4]=vec2(.23,-.03);v[5]=vec2(.16,.13);v[6]=vec2(.29,.14);
        float d=dot(q-v[0],q-v[0]),s=1.;
        for(int i=0;i<7;i++){vec2 a=v[i],b=i==0?v[6]:v[0];
          for(int k=0;k<7;k++){if(k==i-1)b=v[k];}
          vec2 e=b-a,w=q-a,c=w-e*clamp(dot(w,e)/dot(e,e),0.,1.);d=min(d,dot(c,c));
          bvec3 t=bvec3(q.y>=a.y,q.y<b.y,e.x*w.y>e.y*w.x);if(all(t)||all(not(t)))s=-s;}
        vec2 o=vec2(s*sqrt(d),abs(p.z)-.035);return min(max(o.x,o.y),0.)+length(max(o,0.))-.015;
      }
      vec3 local(vec3 p){p.y-=lift-.12;p.y+=.72;p.y/=squash;p.xz/=2.-squash;p.y-=.72;
        p.xz*=rot(turn+look.x*.35);p.yz*=rot(-look.y*.22);return p;}
      vec2 pick(vec2 a,float d,float m){return d<a.x?vec2(d,m):a;}
      float soft(float a,float b,float k){float h=clamp(.5+.5*(b-a)/k,0.,1.);return mix(b,a,h)-k*h*(1.-h);}
      // A chubby cartoon glove: short round fingers that spread or curl into a fist ("finger"), pink cuff.
      vec3 wrist(vec3 p){p-=vec3(-1.01,-.15+lift*.5,.45);p.x=-p.x;p.xy*=rot(swing);return p;}
      float glove(vec3 w){
        vec3 p=wrist(w);
        float d=ell(p-vec3(0.,.02,0.),vec3(.19,.18,.14));
        d=soft(d,cap(p,vec3(0.,-.17,0.),vec3(0.,-.07,0.),.1),.07);
        d=soft(d,cap(p,vec3(-.085,.12,0.),vec3(-.105,.37,0.),.084),.04);                     // pointing finger
        d=soft(d,cap(p,vec3(.035,.14,.02),mix(vec3(.05,.37,0.),vec3(.035,.085,.14),finger),.082),.018);
        d=soft(d,cap(p,vec3(.13,.08,.02),mix(vec3(.22,.29,0.),vec3(.125,.015,.125),finger),.072),.018);
        d=soft(d,cap(p,mix(vec3(-.14,-.04,.04),vec3(-.14,-.04,.09),finger),mix(vec3(-.27,.08,.04),vec3(-.01,-.02,.18),finger),.074),.022);
        return d+(1.-hand)*1.5;
      }
      float cuff(vec3 w){vec3 p=wrist(w)-vec3(0.,-.22,0.);return ell(p,vec3(.15,.075,.14))+(1.-hand)*1.5;}
      vec2 map(vec3 w){
        vec3 p=local(w);
        vec2 r=vec2(ell(p,vec3(.78,.72,.74)),1.);
        vec3 l=p-vec3(-.22,.76,.02);l.xy*=rot(.5);r=pick(r,ell(l,vec3(.27,.09,.16)),2.);
        r=pick(r,arrow(p-vec3(.06,.8,0.)),3.);
        float lid=p.x<0.?eyeL:eyeR;
        vec3 e=vec3(abs(p.x)-.27,p.y-.06,p.z-.63);
        r=pick(r,ell(e,vec3(.155,max(.19*lid,.018),.13)),4.);
        vec3 u=vec3(abs(p.x)-.27+.02*sign(p.x)-sign(p.x)*look.x*.06,p.y-.05-look.y*.07,p.z-.75);
        r=pick(r,ell(u,vec3(.075,max(.085*lid,.008),.05)),5.);
        r.x*=.75;
        r=pick(r,glove(w),6.);
        r=pick(r,cuff(w),7.);
        return r;
      }
      vec3 normal(vec3 p){vec2 e=vec2(.004,0.);return normalize(vec3(map(p+e.xyy).x-map(p-e.xyy).x,map(p+e.yxy).x-map(p-e.yxy).x,map(p+e.yyx).x-map(p-e.yyx).x));}
      void main(){
        vec2 uv=(2.*gl_FragCoord.xy-size)/size.y;
        vec3 o=vec3(0.,.12,4.2),d=normalize(vec3(uv*.34,-1.));
        float t=2.5,m=0.;
        for(int i=0;i<90;i++){vec2 h=map(o+d*t);if(h.x<.002){m=h.y;break;}t+=h.x;if(t>6.)break;}
        float ground=clamp(1.-length(vec2(uv.x*1.5,(uv.y+.82)*7.)),0.,1.)*.38*clamp(1.-lift*1.3,.2,1.);
        if(m==0.){gl_FragColor=vec4(0.,0.,0.,ground);return;}
        vec3 w=o+d*t,n=normal(w),p=local(w),key=normalize(vec3(-.5,.8,.7));
        vec3 c=m==1.?mix(vec3(.91,.36,.17),vec3(1.,.66,.31),clamp(p.y*.7+.55,0.,1.)):m==2.?vec3(.35,.72,.25):m==5.?vec3(.13,.09,.08):m==7.?vec3(1.,.42,.56):vec3(.99);
        if(m==1.&&p.z>0.){
          if(length(vec2(abs(p.x)-.45,p.y+.17))<.1)c=mix(c,vec3(1.,.55,.5),.65);
          float line=-.25+(p.x*p.x-.015)*2.4*smile;
          if(open>.05){if(length(vec2(p.x/.13,(p.y+.29)/(.14*open)))<1.)c=vec3(.3,.08,.06);}
          else if(abs(p.x)<.17&&abs(p.y-line)<.028)c=vec3(.16,.1,.08);
        }
        float light=max(dot(n,key),0.),rim=pow(1.-max(dot(n,-d),0.),3.),shine=pow(max(dot(reflect(d,n),key),0.),24.);
        c=c*(.55+.55*light)+vec3(1.,.6,.5)*rim*(m==6.?.1:.28)+shine*(m==5.?.9:.3);
        if(m==6.){c=mix(vec3(.93,.74,.72),c,smoothstep(.0,.6,dot(n,-d)));}   // warm soft edges show the fingers
        gl_FragColor=vec4(c,1.);
      }`;
      const program=gl.createProgram();
      for(const [type,code] of [[gl.VERTEX_SHADER,vertex],[gl.FRAGMENT_SHADER,fragment]]){
        const shader=gl.createShader(type);gl.shaderSource(shader,code);gl.compileShader(shader);
        if(!gl.getShaderParameter(shader,gl.COMPILE_STATUS)){console.error(gl.getShaderInfoLog(shader));return null}
        gl.attachShader(program,shader)}
      gl.linkProgram(program);if(!gl.getProgramParameter(program,gl.LINK_STATUS))return null;
      gl.useProgram(program);
      gl.bindBuffer(gl.ARRAY_BUFFER,gl.createBuffer());gl.bufferData(gl.ARRAY_BUFFER,new Float32Array([-1,-1,3,-1,-1,3]),gl.STATIC_DRAW);
      const at=gl.getAttribLocation(program,'p');gl.enableVertexAttribArray(at);gl.vertexAttribPointer(at,2,gl.FLOAT,false,0,0);
      const names=['size','look','turn','lift','squash','eyeL','eyeR','smile','open','hand','swing','finger'],u={};
      names.forEach(n=>u[n]=gl.getUniformLocation(program,n));
      const side=Math.round(points*Math.min(window.devicePixelRatio||1,2));canvas.width=canvas.height=side;gl.viewport(0,0,side,side);
      gl.uniform2f(u.size,side,side);
      const now=()=>performance.now()/1000,gestures=['wave','wink','hop','spin','surprise','wiggle'];
      let mood='idle',target=[0,0],look=[0,0],act='',began=-10,tapped=-10,busySince=now(),next=now()+5,turnCount=0;
      function play(name){act=name;began=now();busySince=began}
      function poke(){const t=now();
        if(t-tapped<.45){tapped=-10;play('no');if(saidNo)saidNo();return}
        tapped=t;play(['jump','wink','wave','spin','surprise'][turnCount++%5])}
      canvas.addEventListener('click',e=>{e.stopPropagation();poke()});
      function frame(){
        requestAnimationFrame(frame);
        if(document.hidden)return;
        const t=now();
        look[0]+=(target[0]-look[0])*.18;look[1]+=(target[1]-look[1])*.18;
        let lift=Math.sin(t*2)*.025,squash=1+Math.sin(t*4)*.012,turn=Math.sin(t*.8)*.12;
        let blink=t%3.5<.14?.1:1,left=blink,right=blink,smile=1,open=0,hand=0,swing=0,finger=0;
        if(mood==='listening'){squash+=.02;turn=.18;left=right=Math.min(1.12,blink*1.12);smile=.7}
        if(mood==='working'){lift=Math.sin(t*6)*.05;squash=1+Math.sin(t*12)*.02;smile=.2;turn=Math.sin(t*3)*.25}
        if(mood==='happy'){smile=1.5}
        if(mood==='sad'){smile=-1.2;lift=-.05;left=right=blink*.7}
        if(mood==='idle'&&t-busySince>60){left=right=.06;smile=.5;lift=Math.sin(t*1.2)*.03}   // dozing
        else if(mood==='idle'&&t>next){next=t+6+Math.random()*5;const keep=busySince;play(gestures[Math.floor(Math.random()*gestures.length)]);busySince=keep}
        const a=t-began;
        if(act==='jump'&&a<1.3){
          if(a<.14)squash=1-.32*Math.sin(a/.14*Math.PI/2);
          else if(a<.74){const k=(a-.14)/.6;lift=Math.sin(k*Math.PI)*.34;squash=1+.14*Math.cos(k*Math.PI*2)*(1-k);smile=1.6}
          else{const k=a-.74;squash=1-.2*Math.exp(-k*9)*Math.cos(k*22)}}
        if(act==='hop'&&a<.8){lift=Math.abs(Math.sin(a/.4*Math.PI))*.16;smile=1.3}
        if(act==='spin'&&a<.9){turn=a/.9*Math.PI*2;lift=Math.sin(a/.9*Math.PI)*.2;left=right=.08;smile=1.5}
        if(act==='wink'&&a<.7){right=.07;smile=1.4;turn=-.2}
        if(act==='wave'&&a<1.6){hand=1;swing=Math.sin(a*12)*.45;smile=1.4}
        if(act==='surprise'&&a<.9){left=right=1.2;open=1;lift=.06;squash=1.06}
        if(act==='wiggle'&&a<1){turn=Math.sin(a*20)*.35*(1-a);smile=1.3}
        if(act==='no'&&a<2){hand=1;finger=1;swing=Math.sin(a*13)*.4;turn=-Math.sin(a*13)*.28;smile=-.5;left=right=.65}
        gl.uniform2f(u.look,look[0],look[1]);
        const values={turn,lift,squash,eyeL:left,eyeR:right,smile,open,hand,swing,finger};
        for(const k in values)gl.uniform1f(u[k],values[k]);
        gl.drawArrays(gl.TRIANGLES,0,3);
      }
      requestAnimationFrame(frame);
      return {poke:poke,state(x,y,m){
        if(Math.abs(x-target[0])+Math.abs(y-target[1])>.02)busySince=now();
        target=[x,y];
        if(m&&m!==mood){mood=m;busySince=now();if(m==='happy')play('jump')}}};
    }
    """
}
