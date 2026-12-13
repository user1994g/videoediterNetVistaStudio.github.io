import {GameRuntime} from './runtime.mjs';
import {spriteFrame} from './animation.mjs';
import {createCharacterMesh} from './skin-three.mjs';
const hud=document.querySelector('#hud');
try {
  const THREE=await import('three');
  const response=await fetch('./game.json'); if(!response.ok) throw Error('Cannot load game.json');
  const project=await response.json(), is2D=project.dimension==='2D'; document.title=project.name;
  let runtime=new GameRuntime(project);
  const renderer=new THREE.WebGLRenderer({antialias:true}); renderer.setPixelRatio(Math.min(devicePixelRatio,2)); document.body.appendChild(renderer.domElement);
  const scene=new THREE.Scene(); scene.background=new THREE.Color('#171b23');
  const camera=is2D?new THREE.OrthographicCamera(-10.5,10.5,6.5,-6.5,.1,1000):new THREE.PerspectiveCamera(45,1,.1,30000);
  camera.position.set(0,is2D?0:15,is2D?100:17); camera.lookAt(0,0,0);
  scene.add(new THREE.AmbientLight(0xffffff,1.5)); const sun=new THREE.DirectionalLight(0xffffff,2); sun.position.set(-4,12,8); scene.add(sun);
  const loader=new THREE.TextureLoader(), textures=new Map();
  const allObjects=(project.scenes?.length?project.scenes.flatMap(level=>level.objects):project.objects);
  // Author text is never HTML: labels and dialogue use textContent only.
  const presentation=document.createElement('div');presentation.setAttribute('aria-label','Game screen interface');
  Object.assign(presentation.style,{position:'fixed',inset:'0',pointerEvents:'none',overflow:'hidden'});document.body.appendChild(presentation);
  const screenNodes=new Map(),dialogueNodes=new Map();
  const sounds=new Map(),audioBuffers=new Map(),audioFailures=new Map();let audioContext=null,audioReady=false,audioWarning='';
  function stopAudio(){for(const voice of sounds.values()){voice.source.onended=null;try{voice.source.stop();}catch{}voice.source.disconnect();voice.gain.disconnect();voice.pan.disconnect();}sounds.clear();}
  if(allObjects.some(o=>o.speaker?.assetID)){
    const enable=document.createElement('button');enable.textContent='Enable game audio';enable.style.top='60px';document.body.appendChild(enable);
    enable.onclick=async()=>{enable.disabled=true;enable.textContent='Loading audio…';try{
      audioContext??=new AudioContext();await audioContext.resume();
      for(const id of new Set(allObjects.map(o=>o.speaker?.assetID).filter(Boolean))){
        if(audioBuffers.has(id)||audioFailures.has(id))continue;
        try{const asset=project.assets.find(a=>a.id===id);if(!asset)throw Error('Missing audio asset');const response=await fetch(asset.path);if(!response.ok)throw Error('Cannot read '+asset.path);
          audioBuffers.set(id,await audioContext.decodeAudioData(await response.arrayBuffer()));
        }catch(error){audioWarning='Speaker unavailable: '+error.message;audioFailures.set(id,audioWarning);console.warn(audioWarning);}
      }audioReady=true;enable.remove();
    }catch(error){enable.disabled=false;enable.textContent='Retry game audio';hud.textContent='Audio unavailable: '+error.message;console.error(error);}};
  }
  function listener(){return runtime.objects.find(o=>o.visible&&!runtime.destroyed.has(o.id)&&(o.rules??[]).some(r=>r.enabled&&r.actions.some(a=>a.kind==='keyboard'&&(!a.targetID||a.targetID===o.id))))??{x:0,y:0,z:0};}
  function updateAudio(){
    if(!audioReady)return;const ear=listener();
    for(const [id,voice] of sounds)if(!runtime.sounds[id]?.playing||runtime.destroyed.has(id)){voice.source.onended=null;try{voice.source.stop();}catch{}voice.source.disconnect();voice.gain.disconnect();voice.pan.disconnect();sounds.delete(id);}
    for(const o of runtime.objects){const wanted=runtime.sounds[o.id],speaker=o.speaker;if(!speaker?.assetID||!wanted?.playing||runtime.destroyed.has(o.id))continue;
      if(audioFailures.has(speaker.assetID)){runtime.completeSound(o.id,wanted.generation);continue;}
      let voice=sounds.get(o.id);if(voice&&voice.generation!==wanted.generation){voice.source.onended=null;try{voice.source.stop();}catch{}voice.source.disconnect();voice.gain.disconnect();voice.pan.disconnect();sounds.delete(o.id);voice=null;}
      if(!voice){const buffer=audioBuffers.get(speaker.assetID);if(!buffer)continue;const source=audioContext.createBufferSource(),gain=audioContext.createGain(),pan=audioContext.createStereoPanner();source.buffer=buffer;source.loop=speaker.loop;source.connect(gain);gain.connect(pan);pan.connect(audioContext.destination);
        const ownerRuntime=runtime,generation=wanted.generation;voice={source,gain,pan,generation};sounds.set(o.id,voice);source.onended=()=>{if(runtime===ownerRuntime)runtime.completeSound(o.id,generation);if(sounds.get(o.id)===voice){sounds.delete(o.id);source.disconnect();gain.disconnect();pan.disconnect();}};source.start();
      }
      const dx=o.x-ear.x,dy=o.y-ear.y,dz=is2D?0:o.z-ear.z,distance=Math.hypot(dx,dy,dz),attenuation=speaker.spatial?Math.max(0,1-distance/speaker.radius):1;
      voice.gain.gain.value=o.visible?Math.max(0,Math.min(1,speaker.volume*attenuation)):0;voice.pan.pan.value=speaker.spatial?Math.max(-1,Math.min(1,dx/speaker.radius)):0;
    }
  }
  function colour(hex,alpha=1){const n=parseInt(hex.slice(1),16);return `rgba(${n>>16},${n>>8&255},${n&255},${alpha})`;}
  function updatePresentation(){
    const scale=innerHeight/720,visibleScreens=new Set(),visibleDialogues=new Set();
    for(const o of runtime.objects){if(!o.visible||runtime.destroyed.has(o.id)||!o.screen)continue;visibleScreens.add(o.id);let node=screenNodes.get(o.id);
      if(!node){node=document.createElement('div');node.setAttribute('role','note');screenNodes.set(o.id,node);presentation.appendChild(node);}const screen=o.screen;node.textContent=screen.text;
      Object.assign(node.style,{position:'absolute',left:screen.x*100+'%',top:screen.y*100+'%',width:screen.width*100+'%',height:screen.height*100+'%',boxSizing:'border-box',padding:'8px 10px',whiteSpace:'pre-wrap',overflow:'hidden',overflowWrap:'anywhere',fontSize:Math.max(8,Math.min(160,screen.fontSize*scale))+'px',lineHeight:'1.2',color:screen.textColour,background:colour(screen.backgroundColour,screen.backgroundOpacity),borderRadius:'8px',opacity:o.opacity});
    }
    const lines=runtime.objects.filter(o=>runtime.dialogues[o.id]&&!runtime.destroyed.has(o.id)).slice(-3),panelHeight=Math.min(128,Math.max(74,innerHeight*.18));
    for(let row=0;row<lines.length;row++){const o=lines[row],id=o.id,dialogue=runtime.dialogues[id];visibleDialogues.add(id);let node=dialogueNodes.get(id);
      if(!node){node=document.createElement('div');node.setAttribute('role','status');dialogueNodes.set(id,node);presentation.appendChild(node);}node.textContent=o.name+'\n'+dialogue.text;
      Object.assign(node.style,{position:'absolute',left:'8%',width:'84%',height:panelHeight+'px',top:Math.max(8,innerHeight-(lines.length-row)*(panelHeight+10))+'px',padding:'8px 10px',boxSizing:'border-box',whiteSpace:'pre-wrap',overflow:'hidden',overflowWrap:'anywhere',fontSize:Math.max(8,Math.min(160,25*Math.max(600,innerHeight)/720))+'px',lineHeight:'1.2',color:'#ffffff',background:'rgba(22,27,36,.94)',borderRadius:'8px'});
    }
    for(const [id,node] of screenNodes)if(!visibleScreens.has(id)){node.remove();screenNodes.delete(id);}for(const [id,node] of dialogueNodes)if(!visibleDialogues.has(id)){node.remove();dialogueNodes.delete(id);}
  }
  for(const id of new Set(allObjects.map(o=>o.imageID).filter(Boolean))) {
    const asset=project.assets.find(a=>a.id===id); const texture=await loader.loadAsync(asset.path); texture.colorSpace=THREE.SRGBColorSpace; textures.set(id,texture);
  }
  const nodes=new Map(), characters=new Map();
  function buildLevel() {
    stopAudio();
    for(const node of nodes.values()) {
      scene.remove(node);node.geometry.dispose();node.material.map?.dispose();node.material.dispose();node.skeleton?.dispose();
    }
    nodes.clear();characters.clear();
    for(const obj of runtime.objects) {
    const flat=is2D||obj.kind==='sprite'; let geometry;
    if(obj.modelID) {
      const mesh=project.meshes[obj.modelID]; geometry=new THREE.BufferGeometry();
      geometry.setAttribute('position',new THREE.Float32BufferAttribute(mesh.positions,3)); geometry.setAttribute('uv',new THREE.Float32BufferAttribute(mesh.uv,2)); geometry.computeVertexNormals();
    } else if(flat) geometry=obj.kind==='coin'?new THREE.CircleGeometry(.5,32):new THREE.PlaneGeometry(1,1);
    else geometry=obj.kind==='coin'?new THREE.SphereGeometry(.5,24,16):new THREE.BoxGeometry(1,1,1);
    // Each sprite has its own texture transform, even when sharing one image.
    const texture=textures.get(obj.imageID)?.clone();if(texture)texture.needsUpdate=true;
    if(texture&&obj.characterSettings){texture.magFilter=THREE.NearestFilter;texture.minFilter=THREE.NearestFilter;}
    const material=new (obj.characterSettings?THREE.MeshLambertMaterial:flat||obj.kind==='model'?THREE.MeshBasicMaterial:THREE.MeshLambertMaterial)({color:obj.colour??(obj.imageID?0xffffff:obj.kind==='coin'?0xf5c45c:0x589fd8),map:texture,transparent:true,alphaTest:.01,side:THREE.DoubleSide});
    let node;
    if(obj.rig) {
      const character=createCharacterMesh(THREE,geometry,material,obj.rig,project.skinBindings[obj.id]);
      characters.set(obj.id,character);node=character.node;
    } else node=new THREE.Mesh(geometry,material);
    if(obj.kind==='empty')node.visible=false;scene.add(node);nodes.set(obj.id,node);
    }
  }
  buildLevel();
  const keys=new Set(), map={ArrowUp:'up',ArrowDown:'down',ArrowLeft:'left',ArrowRight:'right',' ':'space'};
  addEventListener('keydown',e=>{if(e.target instanceof HTMLButtonElement)return;const k=map[e.key]||e.key.toLowerCase();if(['up','down','left','right','space','w','a','s','d','e'].includes(k)){e.preventDefault();keys.add(k);}});
  addEventListener('keyup',e=>keys.delete(map[e.key]||e.key.toLowerCase())); addEventListener('blur',()=>keys.clear());
  document.querySelector('#restart').onclick=e=>{runtime=new GameRuntime(project);keys.clear();buildLevel();e.target.blur();};
  function resize(){const aspect=innerWidth/innerHeight;renderer.setSize(innerWidth,innerHeight);if(is2D){const h=Math.max(13,21/aspect);camera.top=h/2;camera.bottom=-h/2;camera.left=-h*aspect/2;camera.right=h*aspect/2;}else camera.aspect=aspect;camera.updateProjectionMatrix();}
  addEventListener('resize',resize);resize();let previous=performance.now();
  renderer.setAnimationLoop(now=>{const dt=(now-previous)/1000;previous=now;if(!document.hidden)runtime.step(keys,dt);
    if(runtime.consumeSceneRequest()){keys.clear();buildLevel();}
    runtime.objects.forEach((obj,index)=>{
      const node=nodes.get(obj.id);node.position.set(obj.x,obj.y,is2D?index*.001:obj.z);node.scale.set(obj.size*(obj.scaleX??1),obj.size*(obj.scaleY??1),obj.size*(obj.scaleZ??1));node.rotation.set(0,is2D?0:obj.rotation*Math.PI/180,is2D?obj.rotation*Math.PI/180:0);node.material.opacity=obj.opacity;node.visible=obj.visible&&!runtime.destroyed.has(obj.id)&&obj.kind!=='empty';
      const time=(runtime.animationTimes[obj.id]??runtime.elapsed)*(runtime.animationSpeeds[obj.id]??1);
      characters.get(obj.id)?.pose(time,runtime.animations[obj.id]==='walk');
      if(obj.spriteSheet&&node.material.map) {
        const frame=spriteFrame(obj.spriteSheet,time,runtime.animations[obj.id]==='sprite');
        node.material.map.repeat.set(frame.width,frame.height);node.material.map.offset.set(frame.x,frame.y);
      }
    });
    const level=project.scenes?.find(level=>level.id===runtime.activeSceneID);
    hud.textContent=project.name+(level?' · '+level.name:'')+'\nScore: '+Number(runtime.score.toFixed(2))+(audioWarning?'\n'+audioWarning:'');renderer.render(scene,camera);updatePresentation();updateAudio();
  });
  addEventListener('visibilitychange',()=>{if(!audioContext)return;if(document.hidden)audioContext.suspend();else if(audioReady)audioContext.resume().catch(error=>console.warn('Resume game audio after returning to the page',error));});
  addEventListener('pagehide',()=>{stopAudio();audioContext?.close();});
} catch(error) { hud.textContent='Could not start the game.\n'+error.message+'\nSee README.md for setup instructions.'; console.error(error); }
