// F631 (3 Dec): the tab icons' calm select. Re-films the four tab select motions and swaps only those four films inside
// RInkFilms.bin; every other still and film stays byte for byte as packed (pack.mjs holds the format).
//   INK_MODULES=<pipeline>/plans/icon-motion-17nov node tools/ink/films/calm-select.mjs <app repo>
//   INK_FILMDIR=<folder> also writes each film's frames as JSON, for check renders.
//   pack.mjs runs this as its last step, so a full repack keeps the calm selects.
//
// Why: the 19 Nov select films redraw the whole icon on every tab change (podcasts from a dot, goals and you through a
// dot), so up to 100% of the ink leaves the glass. The calm select never takes the icon away. It plays only the last,
// settling part of the same approved motion: from the still the icon draws back a little along its own film (the dip),
// turns, and comes forward again through the film's one overshoot to rest. Every frame is the approved module at an
// exact time, sampled at 120 fps over motion.duration.tabSelect, so nothing repeats and nothing is blended.
//
// Per film, in frames of the 19 Nov film (`filmed` ms at 120 fps over [t0, t1]):
//   rest     the earliest frame that is the still to within anti-aliasing: the dip starts here
//   turn     how far back the dip goes: the icon is whole here, and about a quarter of its ink differs from the still
//   settled  the frame where the film has landed: the forward leg ends here, then the still
// journal has no path: its film only writes its two lines (11% of its ink), so it is re-filmed straight at the new length.
import fs from 'fs';import path from 'path';import zlib from 'zlib';import {createRequire} from 'module';
const require=createRequire(import.meta.url);const HERE=path.dirname(new URL(import.meta.url).pathname),BASE=process.env.INK_MODULES;if(!BASE)throw new Error('set INK_MODULES to pipeline/plans/icon-motion-17nov');
const {load}=await import(path.join(BASE,'coverflow/render-covers.mjs'));const {convert}=require('./svg2ops.cjs');
const DEF=Object.fromEntries(require('./defaults.cjs').map(o=>[o.id,o]));
const APP=process.argv[2];if(!APP)throw new Error('usage: calm-select.mjs <app repo>');
const FPS=120,MS=600 /* motion.duration.tabSelect */,DIP=140 /* motion.duration.fast */;
const mod={};const M=id=>mod[id]||(mod[id]=load(path.relative(BASE,path.join(DEF[id].dir,DEF[id].js[0]))));
const frameAt=(id,t)=>convert(M(id).M.svg(t,'#000').replace(/<\/svg>\s*<\/svg>/,'</svg>'));
// [name, module, t0, t1, filmed ms, calm path]
const SELECTS=[
  ['journal/select','journal',0.4,1.6,450,null],
  ['podcasts/select','podcasts',0.4,1.6,450,{rest:36,turn:21,settled:43}],
  ['goals/select','goals',0.4,1.8,560,{rest:48,turn:45,settled:58}],
  ['you/select','you',0.4,2.4,600,{rest:62,turn:53,settled:64}],
];
// the dip eases out (it answers the finger at once and slows into the turn); the forward leg starts from rest at the
// turn, eases in over the dip's own length, then runs at the film's pace
const easeOut=u=>Math.sin(Math.PI/2*u);const A=DIP/(MS-DIP);const easeIn=u=>u<A?u*u/(2*A)/(1-A/2):(u-A/2)/(1-A/2);
function times([, , t0,t1,filmed,calm]){const n=Math.round(MS/1000*FPS)+1,last=Math.round(filmed/1000*FPS),at=f=>t0+(t1-t0)*f/last,out=[];
  for(let k=0;k<n;k++){const ms=k/(n-1)*MS;
    if(!calm)out.push(at(last*k/(n-1)));
    else if(k===0||k===n-1)out.push(t1);
    else if(ms<DIP)out.push(at(calm.rest+(calm.turn-calm.rest)*easeOut(ms/DIP)));
    else out.push(at(calm.turn+(calm.settled-calm.turn)*easeIn((ms-DIP)/(MS-DIP))))}
  return out}

// ---- read the packed file, keeping every record's bytes
const BIN=path.join(APP,'Retrospect/Retrospect/DesignSystemV2/Ink/RInkFilms.bin');const raw=zlib.inflateRawSync(fs.readFileSync(BIN));
let o=0;const u16=()=>{const v=raw.readUInt16LE(o);o+=2;return v},u32=()=>{const v=raw.readUInt32LE(o);o+=4;return v},str=()=>{const n=u16();const s=raw.toString('utf8',o,o+n);o+=n;return s};
const skipPath=()=>{const n=u32();o+=4*n},skipFrame=()=>{for(let c=u16();c>0;c--)skipPath();for(let p=u16();p>0;p--){o+=8;skipPath()}};
if(raw.toString('utf8',0,4)!=='INKF')throw new Error('not an INKF file');o=4;if(u32()!==1)throw new Error('unknown version');
for(let n=u32();n>0;n--){str();skipFrame()}
const head=raw.subarray(0,o);const films=[];
for(let n=u32();n>0;n--){const start=o,name=str(),icon=str();str();str();const kind=raw[o];o+=12;for(let c=u32();c>0;c--)skipFrame();films.push({name,icon,kind,bytes:raw.subarray(start,o)})}
if(o!==raw.length)throw new Error('trailing bytes');

// ---- write the four selects again
const W=[];const u8=v=>W.push(Buffer.from([v]));const w16=v=>{const b=Buffer.alloc(2);b.writeUInt16LE(v);W.push(b)};
const i16=v=>{const b=Buffer.alloc(2);b.writeInt16LE(v);W.push(b)};const w32=v=>{const b=Buffer.alloc(4);b.writeUInt32LE(v);W.push(b)};
const f32=v=>{const b=Buffer.alloc(4);b.writeFloatLE(v);W.push(b)};const wstr=s=>{const b=Buffer.from(s||'','utf8');w16(b.length);W.push(b)};
const floats=a=>{w32(a.length);const b=Buffer.alloc(4*a.length);a.forEach((v,i)=>b.writeFloatLE(v,4*i));W.push(b)};
function frame(fr){w16(fr.clips.length);for(const c of fr.clips)floats(c);w16(fr.ops.length);for(const p of fr.ops){u8(p.t);u8(0);i16(p.c);f32(p.w);floats(p.p)}}
const FILMDIR=process.env.INK_FILMDIR;if(FILMDIR)fs.mkdirSync(FILMDIR,{recursive:true});
const parts=[head];{const b=Buffer.alloc(4);b.writeUInt32LE(films.length);parts.push(b)}
for(const film of films){const sel=SELECTS.find(s=>s[0]===film.name);if(!sel){parts.push(film.bytes);continue}
  if(film.kind!==5)throw new Error(film.name+' is not a select');
  const ts=times(sel),frames=ts.map(t=>frameAt(sel[1],t));W.length=0;
  wstr(film.name);wstr(film.icon);wstr('');wstr('');u8(5);u8(0);u8(0);u8(0);f32(MS);f32(FPS);w32(frames.length);for(const fr of frames)frame(fr);
  parts.push(Buffer.concat(W));
  if(FILMDIR)fs.writeFileSync(path.join(FILMDIR,film.name.replace('/','__')+'.json'),JSON.stringify({name:film.name,icon:film.icon,kind:5,id:sel[1],ms:MS,fps:FPS,calm:sel[5],times:ts,frames}));
  console.log(`${film.name.padEnd(18)} ${frames.length} frames  ${MS} ms  ${sel[5]?'calm '+JSON.stringify(sel[5]):'straight'}`)}
const out=Buffer.concat(parts);fs.writeFileSync(BIN,zlib.deflateRawSync(out,{level:9}));
console.log(`RInkFilms.bin ${(out.length/1024).toFixed(0)} KB raw, ${films.length} films (4 selects re-filmed, the rest untouched)`);
