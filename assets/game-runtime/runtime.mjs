// NetVista event/action interpreter. Keep semantics aligned with GameRuntime.swift.
export class GameRuntime {
  constructor(project) {
    this.project=project; this.activeSceneID=project.activeSceneID??null; this.requestedSceneID=null;
    this.objects = JSON.parse(JSON.stringify(project.objects)); this.dimension = project.dimension;
    this.variables = Object.create(null); this.animations = {}; this.animationSpeeds = {}; this.animationTimes = {}; this.previousKeys = new Set();
    this.score = 0; this.elapsed = 0; this.started = false; this.destroyed = new Set(); this.contacts = new Set();
    this.dialogues={}; this.sounds={}; this.onceFired=new Set();
  }
  completeSound(id,generation){if(this.sounds[id]?.generation===generation)this.sounds[id].playing=false;}
  consumeSceneRequest() {
    const id=this.requestedSceneID;this.requestedSceneID=null;
    const level=(this.project.scenes??[]).find(scene=>scene.id===id);
    if(!level)return false;
    const score=this.score,variables=this.variables;
    const fresh=new GameRuntime({...this.project,objects:level.objects,activeSceneID:level.id});
    Object.assign(this,fresh);this.score=score;this.variables=variables;
    return true;
  }
  overlaps(a,b) { const radius=axis=>(a.size*(a[axis]??1)+b.size*(b[axis]??1))/2; return Math.abs(a.x-b.x)<radius('scaleX') && Math.abs(a.y-b.y)<radius('scaleY') && (this.dimension==='2D'||Math.abs(a.z-b.z)<radius('scaleZ')); }
  move(o,dx,dy,dz) {
    for(const [axis,delta] of [['x',dx],['y',dy],['z',dz]]) {
      if(axis==='z'&&this.dimension==='2D') continue;
      const next={...o,[axis]:Math.max(-10000,Math.min(10000,o[axis]+delta))};
      if(!this.objects.some(b=>b.id!==o.id&&b.solid&&b.visible&&!this.destroyed.has(b.id)&&this.overlaps(next,b))) o[axis]=next[axis];
    }
  }
  step(keys,seconds) {
    const dt=Number.isFinite(seconds)?Math.max(0,Math.min(.05,seconds)):0, old=this.elapsed;
    for(const id of Object.keys(this.animations)) this.animationTimes[id]=(this.animationTimes[id]??0)+dt;
    this.elapsed+=dt; const contacts=new Set();
    for(const [id,dialogue] of Object.entries(this.dialogues))if(dialogue.expiresAt<=this.elapsed||this.destroyed.has(id))delete this.dialogues[id];
    if(!this.started)for(const o of this.objects)if(o.speaker?.autoplay&&o.speaker.assetID)this.sounds[o.id]={generation:1,playing:true};
    for(const owner of this.objects) {
      if(this.destroyed.has(owner.id)) continue;
      for(const rule of owner.rules) {
        if(this.destroyed.has(owner.id)) break;
        if(!rule.enabled) continue;
        const token=owner.id+rule.id; let fire=false;
        switch(rule.event) {
          case 'start': fire=!this.started; break;
          case 'update': fire=true; break;
          case 'keyHeld': fire=keys.has(rule.key); break;
          case 'keyPressed': fire=keys.has(rule.key)&&!this.previousKeys.has(rule.key); break;
          case 'timer': fire=Math.floor(this.elapsed/rule.interval)>Math.floor(old/rule.interval); break;
          case 'once': fire=this.elapsed+1e-9>=rule.interval&&!this.onceFired.has(token);if(fire)this.onceFired.add(token);break;
          case 'touch': {
            const other=this.objects.find(o=>o.id===rule.otherID);
            const touching=other&&other.id!==owner.id&&!this.destroyed.has(other.id)&&owner.visible&&other.visible&&this.overlaps(owner,other);
            if(touching) contacts.add(token); fire=touching&&!this.contacts.has(token); break;
          }
        }
        if(!fire) continue;
        const graph=rule.graph;
        const pending=graph?graph.wires.filter(w=>w.from===rule.id).map(w=>w.to):rule.actions.map(a=>a.id), visited=new Set();
        while(pending.length) {
          const id=pending.shift(); if(visited.has(id))continue; visited.add(id);
          const a=rule.actions.find(a=>a.id===id); if(!a)continue; let branch=null;
          const o=this.objects.find(o=>o.id===(a.targetID??owner.id)); if(!o||this.destroyed.has(o.id)) continue;
          switch(a.kind) {
            case 'loadScene':
              if((this.project.scenes??[]).some(level=>level.id===a.text)){this.requestedSceneID=a.text;return;}
              break;
            case 'keyboard': {
              const x=Number(keys.has('d')||keys.has('right'))-Number(keys.has('a')||keys.has('left'));
              const y=Number(keys.has('w')||keys.has('up'))-Number(keys.has('s')||keys.has('down'));
              const d=a.value*dt/Math.max(1,Math.hypot(x,y)); this.move(o,x*d,this.dimension==='2D'?y*d:0,this.dimension==='3D'?-y*d:0); break;
            }
            case 'move': this.move(o,a.x*dt,a.y*dt,a.z*dt); break;
            case 'position': o.x=a.x; o.y=a.y; o.z=a.z; break;
            case 'rotate': o.rotation=(o.rotation+a.value*dt)%360; break;
            case 'scale': o.size=Math.max(.01,Math.min(1000,a.value)); break;
            case 'opacity': o.opacity=Math.max(0,Math.min(1,a.value)); break;
            case 'show': o.visible=true; break;
            case 'hide': o.visible=false; break;
            case 'destroy': this.destroyed.add(o.id);delete this.dialogues[o.id];delete this.sounds[o.id];break;
            case 'dialogue': if(a.text?.trim())this.dialogues[o.id]={text:a.text,expiresAt:this.elapsed+Math.max(.1,Math.min(3600,a.value))};break;
            case 'playSound': if(o.speaker?.assetID&&!this.sounds[o.id]?.playing)this.sounds[o.id]={generation:(this.sounds[o.id]?.generation??0)+1,playing:true};break;
            case 'stopSound': if(this.sounds[o.id])this.sounds[o.id].playing=false;break;
            case 'score': this.score+=a.value; break;
            case 'ifKey': branch=a.text==='movement'?['w','a','s','d','up','down','left','right'].some(k=>keys.has(k)):keys.has(a.text??'space'); break;
            case 'ifScore': branch=this.score>=a.value; break;
            case 'ifTouch': branch=o.id!==owner.id&&owner.visible&&o.visible&&this.overlaps(owner,o); break;
            case 'setVariable': this.variables[a.text??'health']=a.value; break;
            case 'addVariable': this.variables[a.text??'health']=(this.variables[a.text??'health']??0)+a.value; break;
            case 'ifVariable': branch=(this.variables[a.text??'health']??0)>=a.value; break;
            case 'walk':
            case 'spriteAnimation': {
              const animation=a.kind==='walk'?'walk':'sprite';
              if(this.animations[o.id]!==animation)this.animationTimes[o.id]=dt;
              this.animations[o.id]=animation;this.animationSpeeds[o.id]=Math.max(.01,Math.min(10,a.value));break;
            }
            case 'stopAnimation': delete this.animations[o.id]; delete this.animationSpeeds[o.id]; delete this.animationTimes[o.id]; break;
          }
          if(graph){const port=branch===null?'next':branch?'yes':'no'; pending.unshift(...graph.wires.filter(w=>w.from===a.id&&w.port===port).map(w=>w.to));}
        }
      }
    }
    for(const id of this.destroyed){delete this.dialogues[id];delete this.sounds[id];}
    this.contacts=contacts; this.started=true; this.previousKeys=new Set(keys);
  }
}
