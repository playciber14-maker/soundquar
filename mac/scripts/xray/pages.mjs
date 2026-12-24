// Run: node scripts/xray/pages.mjs [names]   (from the project folder; writes Resources/xray/pages/*.png and pages.json)
// The still X-rays of the pages of "На рёбрах": the dancing skeleton, the hand of genres, the skull of Settings, ribs of History,
// vertebrae, small bones. Every picture is one grey channel: how much light the bone stops (0...1), without grain. The app adds the
// grain and the colour of the film (Design/Ribs/RibsFilm.swift). What moves or comes off after New Year is a picture of its own; two
// pictures of one film add up as 1-(1-a)(1-b), the same as if they had been taken together.
import fs from 'node:fs';import zlib from 'node:zlib';import {fileURLToPath} from 'node:url';import {isMainThread,Worker,workerData,parentPort} from 'node:worker_threads';
import {clamp} from './kit.mjs';
import {Film,hand,skull,teeth,knee,antlers,ball,wire} from './xray.mjs';
const OUT='Resources/xray/pages/';
/* ---------- grey PNG ---------- */
const Tb=new Uint32Array(256).map((_,n)=>{let c=n;for(let k=0;k<8;k++)c=c&1?0xedb88320^(c>>>1):c>>>1;return c>>>0});
const crc=b=>{let c=0xffffffff;for(const v of b)c=Tb[(c^v)&255]^(c>>>8);return(c^0xffffffff)>>>0};
const chunk=(t,d)=>{const l=Buffer.alloc(4);l.writeUInt32BE(d.length);const td=Buffer.concat([Buffer.from(t,'latin1'),d]);const c=Buffer.alloc(4);c.writeUInt32BE(crc(td));return Buffer.concat([l,td,c])};
const png=(W,H,px)=>{const st=W+1,raw=Buffer.alloc(st*H);for(let j=0;j<H;j++){raw[j*st]=j?2:0;for(let i=0;i<W;i++)raw[j*st+1+i]=(px[j*W+i]-(j?px[(j-1)*W+i]:0))&255}
 const ih=Buffer.alloc(13);ih.writeUInt32BE(W,0);ih.writeUInt32BE(H,4);ih[8]=8;ih[9]=0;return Buffer.concat([Buffer.from([137,80,78,71,13,10,26,10]),chunk('IHDR',ih),chunk('IDAT',zlib.deflateSync(raw,{level:9})),chunk('IEND',Buffer.alloc(0))])};
/** saves a film; `crop` keeps only the part with something on it and remembers where it was */
const save=(name,f,gain,crop=false)=>{f.blur(1);const{W,H,s}=f,v=new Uint8Array(W*H);let x0=1e9,y0=1e9,x1=-1,y1=-1;
 for(let o=0;o<W*H;o++){v[o]=Math.round(255*clamp(1-Math.exp(-gain*(f.d[o]+f.soft[o]))));if(v[o]>1){const i=o%W,j=(o-i)/W;if(i<x0)x0=i;if(i>x1)x1=i;if(j<y0)y0=j;if(j>y1)y1=j}}
 if(!crop){x0=0;y0=0;x1=W-1;y1=H-1}const w=x1-x0+1,h=y1-y0+1,p=new Uint8Array(w*h);for(let j=0;j<h;j++)p.set(v.subarray((y0+j)*W+x0,(y0+j)*W+x0+w),j*w);
 fs.writeFileSync(OUT+name+'.png',png(w,h,p));const r=q=>Math.round(q*100)/100;return[name,[r(x0/s),r(y0/s),r(w/s),r(h/s)]]};
/* ---------- drawing ---------- */
/** the same drawing calls, moved, turned and scaled */
const put=(f,ox,oy,s,rot=0,cx=0,cy=0,flip=1,skip)=>{const c=Math.cos(rot),n=Math.sin(rot);const q=(x,y)=>{const u=(x-cx)*s*flip,v=(y-cy)*s;return[ox+u*c-v*n,oy+u*n+v*c]};
 const t={tube(P,o={}){if(skip&&skip(P))return t;f.tube(P.map(p=>[...q(p[0],p[1]),p[2]*s]),{...o,k:(o.k??1)/s});return t},
  bone(a,b,r0,rm,r1,o={}){if(skip&&skip([a,b]))return t;f.bone(q(...a),q(...b),r0*s,rm*s,r1*s,{...o,k:(o.k??1)/s});return t},
  ell(x,y,rx,ry,r=0,o={}){if(skip&&skip([[x,y]],true))return t;f.ell(...q(x,y),rx*s,ry*s,(r*flip)+rot,{...o,depth:o.depth??Math.min(rx,ry)});return t},
  flesh(P,k=.14){if(skip&&skip(P))return t;f.flesh(P.map(p=>[...q(p[0],p[1]),p[2]*s]),k/s);return t},fn(){return t}};return t};
const vert=(f,x,y,w,h,k=1)=>{f.tube([[x-w*.42,y,h*.44],[x+w*.42,y,h*.44]],{cort:.3,trab:.5,k:9*k/(h*.44)});for(const s of[-1,1]){f.ell(x+s*w*.3,y-h*.06,w*.13,h*.23,0,{shell:.42,inner:.1,depth:4*k});f.bone([x+s*w*.45,y],[x+s*w*.78,y-h*.1],h*.16,h*.11,h*.15,{k:5*k/(h*.15)})}f.ell(x,y+h*.3,w*.12,h*.34,0,{depth:3.4*k})};
const foot=(f)=>{f.ell(0,3,9,6,0,{shell:.16,inner:.7,depth:7});f.ell(-3,12,6.5,5,.2,{shell:.18,inner:.6,depth:6});f.ell(6,12,6,4.6,-.2,{shell:.18,inner:.6,depth:6});for(let i=0;i<4;i++)f.ell(-8+i*5.3,20+Math.abs(i-1.5),3,3.3,0,{shell:.24,inner:.5,depth:4.6});
 for(let i=0;i<5;i++){const x0=-10+i*4.9,x1=-15+i*7.3,l=[25,27,26,24,21][i],y0=24+Math.abs(i-2)*.8;const w=i?1:1.5;f.bone([x0,y0],[x1,y0+l*.72],2.3*w,1.3*w,2.2*w,{cort:.42,trab:.3});const e=[x1+(i-1.5)*.7,y0+l*.72+2.5];f.bone(e,[e[0]+(i-1.5)*.6,e[1]+7.5],1.9*w,1.05*w,1.6*w,{cort:.42,trab:.3});f.bone([e[0]+(i-1.5)*.7,e[1]+9.3],[e[0]+(i-1.5)*.9,e[1]+13],1.5*w,.9*w,1.2*w,{cort:.42,trab:.3})}
 f.flesh([[0,-6,14],[-1,14,16],[-1,34,20],[0,48,19]],.12)};
const cage=(f,x,y,k,tilt=0)=>{const t=put(f,x,y,k,tilt,50,10);for(let i=0;i<10;i++){const y0=8+i*7.3,W=13+21*Math.pow(clamp((i+.7)/7),.62)-(i>7?(i-7)*3:0);for(const s of[-1,1]){const P=[];for(let q=0;q<=12;q++){const u=q/12;P.push([50+s*(4+(W-4)*Math.sin(u*Math.PI/2)),y0-2.4*Math.sin(u*Math.PI*.55)+12*Math.pow(u,2.2),1.75+.3*u])}t.tube(P,{cort:.42,trab:.28,k:2.2});if(i<7){const A=[];for(let q=0;q<=10;q++){const u=q/10;A.push([50+s*(W-(W-5-i*.6)*Math.pow(u,1.15)),y0+10+9*u-7*u*u,2-.3*u])}t.tube(A,{cort:.36,trab:.26,k:1.35})}}}
 t.bone([50,14],[50,60],3.6,2.6,2.2,{cort:.4,trab:.4,k:.8});for(const s of[-1,1]){t.tube([[50+s*4,8,2.6],[50+s*14,4,1.8],[50+s*26,5,2],[50+s*37,1,2.6]],{cort:.4,trab:.4,k:1.4});t.ell(50+s*31,24,7,17,-s*.3,{shell:.13,inner:.4,depth:2.6})}t.flesh([[50,6,26],[50,40,33],[50,74,28]],.05)};
/* ---------- the dancing skeleton, 400 × 750 (the joints are 24 lower on the film) ---------- */
const UP=24,J={sho:[268,238],shoL:[143,236],elbL:[74,196],wriL:[86,102],elb:[336,300],wri:[286,372],hipL:[172,440],hip:[240,440],kneL:[150,548],ankL:[176,652],kne:[312,520],ank:[258,606]};
const SK=[400,750,2],headAt=f=>put(put(f,0,UP,1),205,150,.98,.09,50,52,1,P=>P.some(p=>p[1]>112));
const limbs=f=>{const B=(a,b,r0,rm,r1)=>f.bone(a,b,r0,rm,r1,{cort:.36,trab:.32,k:1.05*7/Math.max(rm,4)*.55});
 return{limb(a,b,r,two){if(!two){B(a,b,r*1.9,r,r*2);return}const d=Math.atan2(b[1]-a[1],b[0]-a[0]),n=[-Math.sin(d)*r*1.25,Math.cos(d)*r*1.25];B([a[0]+n[0],a[1]+n[1]],[b[0]+n[0],b[1]+n[1]],r*1.15,r*.72,r*1.3);B([a[0]-n[0],a[1]-n[1]],[b[0]-n[0],b[1]-n[1]],r*1.35,r*.7,r*.95)},F:(a,b,r0,r1,k=.075)=>f.flesh([[...a,r0],[...b,r1]],k)}};
const wrist=P=>P.every(p=>p[1]>103);
const body=F0=>{const f=put(F0,0,UP,1);for(let i=0;i<4;i++)vert(f,203-i*.5,206+i*9,17,8,.8);cage(f,203,240,1.75,-.03);for(let i=0;i<11;i++)vert(f,203+Math.sin(i*.35)*2.5,246+i*15.5,22+i*.7,13,.75);
 {const x=205,y=428;for(const s of[-1,1]){f.ell(x+s*36,y-10,30,25,s*.55,{shell:.1,inner:.42,depth:7});f.ell(x+s*20,y+26,12,10,s*.4,{shell:.34,inner:.04,depth:9});f.ell(x+s*37,y+12,11,11,0,{shell:.2,inner:.6,depth:6});f.bone([x+s*31,y+8],[x+s*5,y+17],5,3.6,4.5,{k:1.5})}for(let i=0;i<4;i++)vert(f,x,y-14+i*9,24-i*5,8,.8);f.flesh([[x-30,y,42],[x+30,y,42]],.045)}
 const{limb,F}=limbs(f);limb(J.shoL,J.elbL,6);limb(J.sho,J.elb,6);limb(J.elb,J.wri,5,1);limb(J.hipL,J.kneL,8.5);limb(J.kneL,J.ankL,6.5,1);limb(J.hip,J.kne,8.5);limb(J.kne,J.ank,6.5,1);
 for(const p of[J.shoL,J.sho])f.ell(...p,11,11,0,{shell:.14,inner:.6,depth:6});for(const p of[J.hipL,J.hip])f.ell(...p,12,12,0,{shell:.12,inner:.7,depth:6});for(const p of[J.kneL,J.kne])f.ell(p[0],p[1]-3,9,10,0,{shell:.14,inner:.7,depth:4});
 F(J.shoL,J.elbL,20,16);F(J.sho,J.elb,20,16);F(J.elb,J.wri,17,12);F(J.hipL,J.kneL,34,24);F(J.kneL,J.ankL,25,15);F(J.hip,J.kne,34,24);F(J.kne,J.ank,25,15);
 hand(put(f,283,377,.62,-2.45,49,104,1,wrist));foot(put(f,177,660,1,-.12));foot(put(f,253,612,1,.55));f.ell(214,300,20,26,.5,{depth:3.2})};
const arm=F0=>{const f=put(F0,0,UP,1),{limb,F}=limbs(f);limb(J.elbL,J.wriL,5,1);F(J.elbL,J.wriL,17,12);hand(put(f,86,98,.72,.03,49,104,-1,wrist))};
/** the bone nearest to a point of the skeleton's film: which genre a place belongs to. The order is the order of `RibsSkeleton.Bone` */
const BONES=[['handL',[[72,190],[86,102],[90,34]],24],['head',[[204,120],[205,152]],46],['ribs',[[160,252],[150,345]],26],['heart',[[204,250],[205,400]],20],['kneL',[[150,556],[172,640]],26],['kne',[[244,448],[308,516]],36],
 ['elbL',[[136,234],[84,202]],22],['jaw',[[205,196],[204,238]],26],['hipL',[[166,434],[150,540]],36],['wri',[[272,240],[336,300],[286,372],[262,424]],26],['ankL',[[177,664],[180,712]],26],['ank',[[306,528],[258,606],[226,652]],26],['ribs',[[248,252],[260,345]],26]];
const segd=(P,x,y)=>{let b=1e9;for(let i=0;i<P.length-1;i++){const[a,c]=[P[i],P[i+1]],dx=c[0]-a[0],dy=c[1]-a[1],t=clamp(((x-a[0])*dx+(y-a[1])*dy)/(dx*dx+dy*dy));b=Math.min(b,Math.hypot(x-a[0]-dx*t,y-a[1]-dy*t))}return b};
const boneAt=(x,y)=>{let b=1.25,k=0;const names=[...new Set(BONES.map(q=>q[0]))];for(const[n,P,r]of BONES){const d=segd(P,x,y-UP)/r;if(d<b){b=d;k=names.indexOf(n)+1}}return k};
/* ---------- the hand of genres, 280 × 400 ---------- */
const FING=[[[36,90],[22,76],[13.5,63],[8.8,52]],[[41,85],[34,60],[29.6,41],[25.8,18]],[[48,84],[46,57],[45,35.5],[44.7,10]],[[54.5,85],[57.5,60],[60.5,39.5],[63.3,15]],[[60,87],[67.5,66],[73,50.5],[78.5,31]]];
const seg=(P,x,y)=>{let b=1e9,l=0,at=0,L=0;for(let i=0;i<P.length-1;i++)L+=Math.hypot(P[i+1][0]-P[i][0],P[i+1][1]-P[i][1]);for(let i=0;i<P.length-1;i++){const[a,c]=[P[i],P[i+1]],dx=c[0]-a[0],dy=c[1]-a[1],q=dx*dx+dy*dy,t=clamp(((x-a[0])*dx+(y-a[1])*dy)/q),d=Math.hypot(x-a[0]-dx*t,y-a[1]-dy*t);if(d<b){b=d;at=(l+t*Math.sqrt(q))/L}l+=Math.sqrt(q)}return[b,at]};
const finger=(x,y)=>{let b=1e9,k=5,at=0;FING.forEach((P,i)=>{const[d,t]=seg(P,x,y);if(d<b){b=d;k=i;at=t}});return b<7?[k,at]:[5,0]};
/* ---------- the skull of Settings, 330 × 712 ---------- */
const JAW=(P,one)=>{const y=P.map(p=>p[1]),a=Math.min(...y),b=Math.max(...y);return !one&&P[0].length&&a>=51.9&&b>=71.9&&!(a>=69.9&&b<=79.6)&&b<100};
const NECK=(P,one)=>P.some(p=>p[1]>=100);
const SKULL=[330,712,2],face=(f,skip)=>put(f,165,384,3.15,0,50,60,1,skip);
/* ---------- a play in History: the vertebra is at y = 40 of a film 300 wide, the spine at x = 96, the longest rib ends at 274 ---------- */
const CX=96,Y0=40,rib=(f,s,cart)=>{const w=s>0?178:126*.95,P=[];for(let q=0;q<=18;q++){const u=q/18;P.push([CX+s*(18+(w-18)*Math.sin(u*Math.PI/2)),Y0-9*Math.sin(u*Math.PI*.6)+20*Math.pow(u,2.3),6.4-1.9*u])}f.tube(P,{cort:.42,trab:.26,k:1.25});
 if(cart){const A=[];for(let q=0;q<=10;q++){const u=q/10;A.push([CX+s*(w-(w-46)*Math.pow(u,1.1)),Y0+19+18*u-6*u*u,5-.6*u])}f.tube(A,{cort:.32,trab:.24,k:.3})}};
/** a long bone lying in a strip of film */
const strip=(f,w,h)=>f.bone([h*.36,h*.5],[w-h*.36,h*.5],h*.34,h*.15,h*.36,{cort:.4,trab:.34,k:7/(h*.2)}).ell(h*.3,h*.36,h*.16,h*.16,0,{shell:.2,inner:.7,depth:4}).ell(w-h*.3,h*.36,h*.17,h*.17,0,{shell:.2,inner:.7,depth:4}).flesh([[0,h*.5,h*.46],[w,h*.5,h*.46]],.05);
const fish=f=>{f.tube([[52,60,2.6],[215,60,1.5]],{cort:1,k:2});for(let i=0;i<15;i++){const x=66+i*10,l=30*Math.sin(Math.PI*(i+2.5)/18);for(const s of[-1,1])f.tube([[x,60,1.2],[x+5,60+s*l*.6,1],[x+11,60+s*l,.5]],{cort:1,k:4});f.ell(x,60,2.6,3.6,0,{shell:.3,inner:.4,depth:5})}f.ell(38,60,24,22,0,{shell:.12,inner:.35,depth:6});f.ell(30,54,5,5,0,{shell:.3,depth:9});f.tube([[15,68,1.3],[26,70,1.3],[34,67,1]],{cort:1,k:4});for(const s of[-1,1])for(let i=0;i<4;i++)f.tube([[214,60,1.3],[230,60+s*(6+i*5),1],[246,60+s*(10+i*8),.5]],{cort:1,k:3});f.flesh([[36,60,32],[110,60,38],[200,60,14],[236,60,34]],.07)};
const film=(name,[w,h,s=2],gain,draw,crop)=>()=>{const f=new Film(w,h,s);draw(f);return save(name,f,gain,crop)};
const JOBS={
 'skeleton':film('skeleton',SK,.125,body),'skeleton-head':film('skeleton-head',SK,.125,f=>skull(headAt(f)),true),'skeleton-horns':film('skeleton-horns',SK,.125,f=>antlers(headAt(f),0,0,1),true),
 'skeleton-arm':film('skeleton-arm',SK,.125,arm,true),'skeleton-spark':film('skeleton-spark',SK,.125,f=>wire(put(f,0,UP,1),[[92,66],[97,30],[102,-10]],1.1,9),true),
 'skeleton-map':()=>{const W=400,H=750,p=new Uint8Array(W*H);for(let j=0;j<H;j++)for(let i=0;i<W;i++)p[j*W+i]=boneAt(i+.5,j+.5);fs.writeFileSync(OUT+'skeleton-map.png',png(W,H,p));return['skeleton-map',[0,0,W,H]]},
 'hand':film('hand',[280,400],.15,f=>hand(f,0,14,2.75)),'hand-ball':film('hand-ball',[280,400],.15,f=>{ball(f,132,262,40,1,{bands:2});wire(f,[[132,221],[122,196],[117,170],[124,158],[132,168],[136,196],[132,221]],.9,6)},true),
 'hand-map':()=>{const W=560,H=800,p=new Uint8Array(W*H);for(let j=0;j<H;j++)for(let i=0;i<W;i++){const[k,at]=finger((i+.5)/2/2.75,((j+.5)/2-14)/2.75);p[j*W+i]=k<5&&at>0?1+k*50+Math.round(at*49):0}fs.writeFileSync(OUT+'hand-map.png',png(W,H,p));return['hand-map',[0,0,280,400]]},
 'skull':film('skull',SKULL,.09,f=>{skull(face(f,(P,o)=>JAW(P,o)||NECK(P,o)));cage(f,165,668,3.3);for(let i=0;i<5;i++)f.ell(165,636+i*28,30-i,13,0,{shell:.25,inner:.6,depth:13})}),
 'skull-jaw':film('skull-jaw',SKULL,.09,f=>skull(face(f,(P,o)=>!JAW(P,o))),true),'skull-horns':film('skull-horns',SKULL,.09,f=>antlers(face(f),0,0,1),true),
 'fish':film('fish',[260,120],.16,fish),'chest':film('chest',[160,150],.12,f=>{cage(f,80,52,1.7);for(let i=0;i<11;i++)vert(f,80,40+i*13,20,11,.8)}),
 'b0':film('b0',[200,200],.12,f=>{cage(f,100,24,2.5);for(let i=0;i<12;i++)vert(f,100,10+i*17,28,14,.8)}),'b1':film('b1',[200,200],.17,f=>hand(f,8,2,1.85)),'b2':film('b2',[200,200],.1,f=>skull(f,16,14,1.68)),
 'b3':film('b3',[200,200],.12,f=>knee(f,8,0,1.85)),'b4':film('b4',[200,200],.17,f=>teeth(f,-22,26,1.25,4)),'b5':film('b5',[200,200],.14,f=>foot(put(f,100,34,2.5))),
 'vert':film('vert',[80,60,3],.16,f=>vert(f,40,30,40,36,1.15),true),'day':film('day',[60,60,3],.2,f=>vert(f,30,30,26,52,.7),true),
 'spine':film('spine',[300,60],.13,f=>vert(f,CX,30,26,12,.8),true),
 'row-l':film('row-l',[300,120],.13,f=>{vert(f,CX,Y0,38,24,1);vert(f,CX,Y0+26,34,15,.75);rib(f,-1,true)},true),'row-l-end':film('row-l-end',[300,120],.13,f=>{vert(f,CX,Y0,38,24,1);vert(f,CX,Y0+26,34,15,.75);rib(f,-1,false)},true),
 'row-r':film('row-r',[300,120],.13,f=>rib(f,1,true),true),'row-r-end':film('row-r-end',[300,120],.13,f=>rib(f,1,false),true),
 'strip':film('strip',[250,26,3],.17,f=>strip(f,250,26)),
 'on':film('on',[64,30,3],.2,f=>{f.bone([14,15],[44,15],5,3,5,{k:2});f.ell(47,15,11,11,0,{shell:.22,inner:.6,depth:9})}),'off':film('off',[64,30,3],.2,f=>{f.bone([20,15],[50,15],5,3,5,{k:1.6});f.ell(17,15,11,11,0,{shell:.22,inner:.5,depth:6})}),
};
if(isMainThread){fs.mkdirSync(OUT,{recursive:true});const only=process.argv.slice(2),q=only.length?only:Object.keys(JOBS),t=Date.now(),J0=OUT+'pages.json',meta=fs.existsSync(J0)?JSON.parse(fs.readFileSync(J0)):{};
 const next=()=>{const n=q.shift();if(!n)return;const w=new Worker(new URL(import.meta.url),{workerData:n});w.on('message',([k,v])=>meta[k]=v);w.on('error',e=>{console.log(n,e.message);process.exitCode=1});w.on('exit',next)};for(let i=0;i<5;i++)next();
 process.on('exit',()=>{fs.writeFileSync(J0,JSON.stringify(Object.fromEntries(Object.entries(meta).sort(([a],[b])=>a<b?-1:1))));console.log((Date.now()-t)/1000+'s',Object.keys(meta).length,'pictures')})}
else parentPort.postMessage(JOBS[workerData]());
