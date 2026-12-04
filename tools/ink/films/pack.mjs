// Pack the founder's default ink icons for the app (19 Nov port). Kept here as the spec of RInkFilms.bin; the motion
// modules it films are the design pipeline's (pipeline/plans/icon-motion-17nov), so packing needs that folder:
//   INK_MODULES=<pipeline>/plans/icon-motion-17nov node tools/ink/films/pack.mjs <app repo>
//
// RInkFilms.bin, raw DEFLATE (Apple's .zlib), little-endian:
//   "INKF", u32 version 1
//   u32 still count; per still: str name, frame
//   u32 film count; per film: str name, str icon, str from, str to (empty for none), u8 kind (RInkTrack.Kind:
//     0 pair, 1 act, 2 arrive, 3 ambient, 4 drive, 5 select), 3 zero bytes of padding, f32 ms, f32 fps (120),
//     u32 frame count (round(ms / 1000 * fps) + 1, spanning the film evenly), then the frames
//   str: u16 byte length, UTF-8
//   frame: u16 clip count, the clip paths; u16 op count; per op: u8 type (0 fill, 1 even-odd fill, 2 stroke),
//     u8 pad, i16 clip index (-1 none), f32 stroke width (grid units), path
//   path: u32 float count, floats: 0 x y move, 1 x y line, 2 x1 y1 x2 y2 x y cubic, 3 close
// The films carry no stroke weight of their own (drawn at 1.75): the app sets the weight.
// The four tab selects packed here are the 19 Nov films; F631 replaces them with their calm versions
// (calm-select.mjs), which this script runs as its last step, so a repack keeps the calm selects.
// Writes:
//   <app>/Retrospect/Retrospect/DesignSystemV2/Ink/RInkFilms.bin  every new still + every motion film, raw DEFLATE
//   <app>/design-system/icons/icons.json + <name>.svg            the new stills (module rest frames, verbatim)
//   port-19nov/films/<film>.json                                 the frames, for the check renders (check-films.mjs)
// A film is the approved module played at app speed: the film's own motion window [t0, t1] (its springs scale with the
// clock, k/s^2 and c/s, so a time-scaled film IS the app timing) sampled at 120 fps over `ms`.
import fs from 'fs';import path from 'path';import zlib from 'zlib';import {createRequire} from 'module';
const require=createRequire(import.meta.url);const HERE=path.dirname(new URL(import.meta.url).pathname),BASE=process.env.INK_MODULES;if(!BASE)throw new Error('set INK_MODULES to pipeline/plans/icon-motion-17nov');
const {load}=await import(path.join(BASE,'coverflow/render-covers.mjs'));const {convert}=require('./svg2ops.cjs');
const DEF=Object.fromEntries(require('./defaults.cjs').map(o=>[o.id,o]));
const APP=process.argv[2];if(!APP)throw new Error('usage: pack.mjs <app repo>');
const FPS=120;
const mod={};function M(id){if(!mod[id]){const o=DEF[id];const f=id==='sunrise'?'sunrise-spring.js':o.js[0];mod[id]=load(path.relative(BASE,path.join(o.dir,f)));mod[id].rel=path.relative(BASE,path.join(o.dir,f))}return mod[id]}
const frameAt=(id,t)=>M(id).M.svg(t,'#000').replace(/<\/svg>\s*<\/svg>/,'</svg>');

// ---- stills: glyph -> [module, time in a rest hold] (pre-motion starters rest after their motion)
const STILLS={
  play:['play-pause',0], pause:['play-pause',2.0], retry:['retry',0], more:['more',0], chapters:['chapters','ship'], download:['download',0],
  'skip-back-15':['skip-back-15',0], 'skip-forward-30':['skip-forward-30',0],
  'chevron-down':['chevron-down',0], 'chevron-right':['chevron-right',0], 'chevron-up-down':['chevron-up-down',0], 'arrow-right':['arrow-right',0],
  drawer:['drawer',0], share:['share',0], 'sign-out':['sign-out',0], external:['external',0], sliders:['sliders',0],
  mic:['mic',0], 'mic-off':['mic-off',0], send:['send',0], check:['check','end'], close:['close',0], search:['search',0], add:['add',0],
  correct:['correct','ship'], keyboard:['keyboard',0], guess:['guess',0], offline:['offline',0], alert:['alert',0],
  journal:['journal','end'], podcasts:['podcasts','end'], goals:['goals',0], you:['you',0], lock:['lock',0], brief:['sunrise','end'],
  calendar:['calendar',0], heart:['heart',0],
};
function stillSVG(g){const [id,t]=STILLS[g];const {M:m,END}=M(id);
  if(t==='ship'){const root=m.svg(0,'#000').match(/^<svg[^>]*>/)[0];return root+m.SHIP+'</svg>'}
  return frameAt(id,t==='end'?END:t)}
const inner=s=>s.replace(/^[\s\S]*?<svg[^>]*>/,'').replace(/<\/svg>\s*$/,'');

// ---- films: [name, icon(glyph), kind, module, t0, t1, ms, from, to]
// kinds as RInkTrack.Kind: 0 pair, 1 act, 2 arrive, 3 ambient, 4 drive, 5 select
const FILMS=[
  ['play/pause','play',0,'play-pause',0.4,1.6,420,'play','pause'],
  ['pause/play','pause',0,'play-pause',2.4,3.6,420,'pause','play'],
  // mic <-> mic-off: no film. The mic-off film (v-2-comp on A2) writes its slash over A2's mic, which is not the picked
  // mic (D, with a foot), so it can't start from the mic still; the app cross-fades until one mic is picked for both.
  ['skip-back-15/act','skip-back-15',1,'skip-back-15',0.4,1.1,380],
  ['skip-forward-30/act','skip-forward-30',1,'skip-forward-30',0.4,1.1,380],
  ['more/act','more',1,'more',0.42,1.8,420],
  ['share/act','share',1,'share',0.4,1.6,420],
  ['sign-out/act','sign-out',1,'sign-out',0.4,1.6,420],
  ['send/act','send',1,'send',0.4,1.6,420],
  ['guess/act','guess',1,'guess',0.4,1.65,450],
  ['add/act','add',1,'add',0.4,1.66,420],
  ['drawer/act','drawer',1,'drawer',0.5,1.7,450],
  ['sliders/act','sliders',1,'sliders',0.4,2.05,420],
  ['journal/select','journal',5,'journal',0.4,1.6,450],
  ['podcasts/select','podcasts',5,'podcasts',0.4,1.6,450],
  ['goals/select','goals',5,'goals',0.4,1.8,560],
  ['you/select','you',5,'you',0.4,2.4,600],
  ['brief/arrive','brief',2,'sunrise',0.43,3.6,900],
  ['offline/arrive','offline',2,'offline',1.613,2.8,420],
  ['alert/arrive','alert',2,'alert',1.717,2.9,450],
  ['check/arrive','check',2,'check',0.4,1.3,400],
  ['lock/arrive','lock',2,'lock',1.619,2.701,450],
  ['mic/ambient','mic',3,'mic',0.35,3.35,1500],
];

const out=[];const u8=v=>out.push(Buffer.from([v]));const u16=v=>{const b=Buffer.alloc(2);b.writeUInt16LE(v);out.push(b)};
const i16=v=>{const b=Buffer.alloc(2);b.writeInt16LE(v);out.push(b)};const u32=v=>{const b=Buffer.alloc(4);b.writeUInt32LE(v);out.push(b)};
const f32=v=>{const b=Buffer.alloc(4);b.writeFloatLE(v);out.push(b)};const str=s=>{const b=Buffer.from(s||'','utf8');u16(b.length);out.push(b)};
const floats=a=>{u32(a.length);const b=Buffer.alloc(4*a.length);a.forEach((v,i)=>b.writeFloatLE(v,4*i));out.push(b)};
function frame(fr){u16(fr.clips.length);for(const c of fr.clips)floats(c);u16(fr.ops.length);for(const o of fr.ops){u8(o.t);u8(0);i16(o.c);f32(o.w);floats(o.p)}}

const FILMDIR=path.join(BASE,'port-19nov','films');fs.mkdirSync(FILMDIR,{recursive:true});
out.push(Buffer.from('INKF'));u32(1);
const stills={};for(const g of Object.keys(STILLS)){stills[g]=stillSVG(g)}
// chevron-left: the chevron-right mirrored (PLAN.md 2.2, right to left)
stills['chevron-left']=stills['chevron-right'].replace(/^(<svg[^>]*>)/,'$1<g transform="matrix(-1 0 0 1 24 0)">').replace(/<\/svg>$/,'</g></svg>');
u32(Object.keys(stills).length);
for(const [g,s] of Object.entries(stills)){str(g);frame(convert(s))}
fs.writeFileSync(path.join(FILMDIR,'_stills.json'),JSON.stringify(stills));
u32(FILMS.length);const summary=[];
for(const [name,icon,kind,id,t0,t1,ms,from,to] of FILMS){
  const n=Math.round(ms/1000*FPS)+1,frames=[];
  for(let i=0;i<n;i++){const t=t0+(t1-t0)*i/(n-1);frames.push(convert(frameAt(id,t)))}
  str(name);str(icon);str(from||'');str(to||'');u8(kind);u8(0);u8(0);u8(0);f32(ms);f32(FPS);u32(n);for(const fr of frames)frame(fr);
  fs.writeFileSync(path.join(FILMDIR,name.replace('/','__')+'.json'),JSON.stringify({name,icon,kind,id,t0,t1,ms,fps:FPS,frames,rel:M(id).rel}));
  summary.push(`${name.padEnd(22)} ${String(n).padStart(4)} frames  ${ms} ms  ${M(id).rel} [${t0}, ${t1}]`);
}
const raw=Buffer.concat(out);const packed=zlib.deflateRawSync(raw,{level:9});
const INK=path.join(APP,'Retrospect/Retrospect/DesignSystemV2/Ink');fs.writeFileSync(path.join(INK,'RInkFilms.bin'),packed);
console.log(summary.join('\n'));console.log(`RInkFilms.bin ${(raw.length/1024).toFixed(0)} KB raw, ${(packed.length/1024).toFixed(0)} KB packed, ${Object.keys(stills).length} stills, ${FILMS.length} films`);

// ---- design-system/icons: icons.json entries and the per-icon svg files (the module rest frames verbatim)
const IJ=path.join(APP,'design-system/icons/icons.json');const J=JSON.parse(fs.readFileSync(IJ,'utf8'));
for(const [g,s] of Object.entries(stills)){if(g==='chevron-left')continue;
  const kind=/stroke="currentColor"|stroke="#000"/.test(s.match(/^<svg[^>]*>/)[0])?'stroke':'fill';
  const desc=J[g]?J[g][2]:`ink drawing, ${STILLS[g][0]} default version (19 Nov)`;
  const body=inner(s).replace(/#000/g,'currentColor');J[g]=[kind,body,desc];
  const root=s.match(/^<svg[^>]*>/)[0].replace(/\sstyle="[^"]*"/,'').replace(/\scolor="[^"]*"/,'').replace(/#000/g,'currentColor').replace('<svg ','<svg width="24" height="24" ');
  fs.writeFileSync(path.join(APP,'design-system/icons',g+'.svg'),root+body+'</svg>\n')}
fs.writeFileSync(IJ,JSON.stringify(J,null,1)+'\n');
console.log('icons.json:',Object.keys(stills).length-1,'stills written');

// ---- F631: swap the four tab selects for their calm films (same INK_MODULES, same app repo)
const {execFileSync}=await import('child_process');
execFileSync(process.execPath,[path.join(HERE,'calm-select.mjs'),APP],{stdio:'inherit',env:process.env});
