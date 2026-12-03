const fs=require('fs'),path=require('path');
// The motion modules live in the design pipeline (pipeline/plans/icon-motion-17nov), not in this repo.
const ROOT=process.env.INK_MODULES;if(!ROOT)throw new Error('set INK_MODULES to pipeline/plans/icon-motion-17nov');
const h=fs.readFileSync(ROOT+'/coverflow/coverflow.html','utf8');
const DATA=JSON.parse(h.match(/const DATA=(\[.*?\]);\n/s)[1]);
const OVR={external:'v-10-comp',send:'v-2-comp',share:'v-6-comp','sign-out':'v-10-comp',lock:'v-2-comp',goals:'v-5-comp','play-pause':'v-7-comp',guess:'v-7-comp',calendar:'v-7-comp',offline:'v-4-comp',you:'v-5-comp',podcasts:'v-7-comp',drawer:'v-5-comp',journal:'v-3-comp','mic-off':'v-2-comp'};
const COMP={add:'v-1',alert:'v-1','arrow-right':'v-1',chapters:'v-1',check:'v-1','chevron-down':'v-1','chevron-right':'v-1','chevron-up-down':'v-1',close:'v-1',correct:'v-1',heart:'v-1',external:'v-1',guess:'v-1',journal:'v-1',lock:'v-1',send:'v-1',sliders:'v-1','mic-off':'v-1',offline:'v-1',download:'v-6',goals:'v-2',mic:'v-4','play-pause':'v-3',search:'v-2',share:'v-3'};
const out=[];
for(const d of DATA){const v=d.vers.find(v=>v.def)||d.vers[0];let ver=OVR[d.id]||v.ver; if(ver==='picked')ver=COMP[d.id]+'-comp';
 const dir=d.id==='sunrise'?path.join(ROOT,'sunrise'):path.join(ROOT,'icons',d.id,ver);
 let js=fs.existsSync(dir)?fs.readdirSync(dir).filter(f=>f.endsWith('.js')):[];
 out.push({id:d.id,ver,dir,js,exists:fs.existsSync(dir)});}
module.exports=out;
if(require.main===module)for(const o of out)console.log(o.id.padEnd(16),o.ver.padEnd(10),o.exists?'':'MISSING',o.js.join(' '));
