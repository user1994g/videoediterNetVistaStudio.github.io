// Deterministic unit test of the actual exported WebAudio integration block.
// The DOM/audio adapters are mocks, not browser automation or a second engine.
import {readFileSync} from 'node:fs';
import assert from 'node:assert/strict';
const code=readFileSync(new URL('../assets/game-runtime/main.js',import.meta.url),'utf8');
const start=code.indexOf('  const sounds=new Map()'),end=code.indexOf('  function colour(',start);
assert(start>=0&&end>start);
for(const is2D of [true,false]){
  const actor={id:'actor',kind:'block',visible:true,x:0,y:0,z:0,rules:[{enabled:true,actions:[{kind:'keyboard'}]}]};
  const good={id:'good',kind:'empty',visible:true,x:5,y:0,z:0,rules:[],speaker:{assetID:'valid',volume:1,radius:10,spatial:true,loop:true}};
  const bad={...good,id:'bad',speaker:{...good.speaker,assetID:'broken'}};
  function state(){return {objects:[actor,good,bad],destroyed:new Set(),sounds:{good:{playing:true,generation:1},bad:{playing:true,generation:1}},completeSound(id,generation){if(this.sounds[id]?.generation===generation)this.sounds[id].playing=false;}};}
  const runtime=state(),project={assets:[{id:'valid',path:'good.wav'},{id:'broken',path:'bad.wav'}]},fetches=new Map(),sources=[];
  let enable,removed=0,warnings=0;
  const document={createElement(){return enable={style:{},remove(){removed++;}};},body:{appendChild(){}}};
  class AudioContext {
    async resume(){}
    async decodeAudioData(value){if(value[0]===255)throw Error('Invalid WAV');return {duration:1};}
    createBufferSource(){const source={loop:false,started:false,onended:null,connect(){},disconnect(){},stop(){this.stopped=true;this.onended?.();},start(){this.started=true;}};sources.push(source);return source;}
    createGain(){return {gain:{value:0},connect(){},disconnect(){}};}
    createStereoPanner(){return {pan:{value:0},connect(){},disconnect(){}};}
  }
  const fetch=async path=>{fetches.set(path,(fetches.get(path)??0)+1);return {ok:true,arrayBuffer:async()=>new Uint8Array([path==='bad.wav'?255:1])};};
  const make=new Function('initialRuntime','allObjects','project','is2D','document','AudioContext','fetch','hud','console',
    'let runtime=initialRuntime;'+code.slice(start,end)+';return {updateAudio,stopAudio,voices:sounds,buffers:audioBuffers,failures:audioFailures,setRuntime(value){runtime=value;}};');
  const api=make(runtime,runtime.objects,project,is2D,document,AudioContext,fetch,{}, {warn(){warnings++;},error(){}});
  await enable.onclick();assert.equal(removed,1);assert.equal(api.buffers.size,1);assert.equal(api.failures.size,1);assert.equal(warnings,1);
  for(let generation=1;generation<=100;generation++){runtime.sounds.bad={playing:true,generation};api.updateAudio();assert.equal(runtime.sounds.bad.playing,false);}
  assert.equal(fetches.get('bad.wav'),1);assert.equal(api.voices.size,1);assert.equal(sources.length,1);
  const voice=api.voices.get('good');assert.equal(voice.gain.gain.value,.5);assert.equal(voice.pan.pan.value,.5);
  good.visible=false;api.updateAudio();assert.equal(api.voices.get('good'),voice);assert.equal(voice.gain.gain.value,0);
  good.visible=true;api.updateAudio();assert.equal(api.voices.get('good'),voice);
  const oldEnd=voice.source.onended;api.stopAudio();const next=state();api.setRuntime(next);api.updateAudio();oldEnd();assert.equal(next.sounds.good.playing,true,'Stale completion must not stop new scene sound');
  next.destroyed.add('good');api.updateAudio();assert.equal(api.voices.size,0);
  console.log(`PASS: ${is2D?'2D':'3D'} WebAudio one bad file cannot block good audio, bounded retries, fade/pan, hidden continuity and stale/reset cleanup`);
}
