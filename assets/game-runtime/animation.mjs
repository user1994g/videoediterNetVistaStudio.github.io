// NetVista's data-only clip sampler. Angles are bind-relative degrees. Matrix
// order is verified against live SceneKit joint transforms: Rz * Ry * Rx.
const tracks = new WeakMap();
function clipTracks(clip) {
  if (!tracks.has(clip)) {
    const result = new Map();
    for (const key of clip.keyframes ?? []) {
      if (!result.has(key.joint)) result.set(key.joint, []);
      result.get(key.joint).push(key);
    }
    for (const values of result.values()) values.sort((a,b) => a.time-b.time);
    tracks.set(clip,result);
  }
  return tracks.get(clip);
}

export function sampleClip(rig,clip,time) {
  const safeTime=Number.isFinite(time)?time:0;
  const t = clip.loop ? ((safeTime % clip.duration)+clip.duration)%clip.duration : Math.max(0,Math.min(clip.duration,safeTime));
  const indexed = clipTracks(clip);
  return rig.joints.map((_,joint) => {
    const values = indexed.get(joint) ?? [];
    if (!values.length) return [0,0,0];
    const first = values[0], last = values[values.length-1];
    if (values.length===1) return [first.x,first.y,first.z];
    let a,b,at,bt;
    if (t<first.time || t>last.time) {
      if (!clip.loop) { const held=t<first.time?first:last; return [held.x,held.y,held.z]; }
      a=last;b=first;at=last.time;bt=first.time+clip.duration;
      if(t<first.time)at-=clip.duration,bt-=clip.duration;
    } else {
      const i=values.findIndex(v=>v.time>=t);
      if (i===0) return [first.x,first.y,first.z];
      a=values[i-1];b=values[i];at=a.time;bt=b.time;
    }
    const amount=bt>at?Math.max(0,Math.min(1,(t-at)/(bt-at))):0;
    return ['x','y','z'].map(axis=>a[axis]+(b[axis]-a[axis])*amount);
  });
}

export function animationPose(rig,time,walking) {
  const clips=rig.clips??[];
  if(clips.length) {
    const clip=walking?(clips.find(c=>c.id===rig.activeClipID)??clips[0]):clips.find(c=>c.name.toLowerCase()==='idle');
    return clip?sampleClip(rig,clip,time):rig.joints.map(()=>[0,0,0]);
  }
  const swing=walking?Math.sin(time*rig.speed*Math.PI*2)*rig.stride:0;
  return rig.joints.map(j=>{
    const sign=j.name.startsWith('Left')?1:-1;
    const x=j.name.includes('thigh')?swing*sign:j.name.includes('knee')?Math.max(0,-swing*sign)*.7:j.name.includes('arm')?-swing*sign:0;
    return [x,0,walking&&j.name.includes('arm')?-sign*90:0];
  });
}

export function spriteFrame(sheet,time,animated) {
  const frame=animated?Math.floor(Math.max(0,time)*sheet.fps)%sheet.frames:0;
  return {frame,x:(frame%sheet.columns)/sheet.columns,y:1-(Math.floor(frame/sheet.columns)+1)/sheet.rows,width:1/sheet.columns,height:1/sheet.rows};
}

const multiply=(a,b)=>Array.from({length:16},(_,i)=>{
  const row=Math.floor(i/4),col=i%4;
  return a[row*4]*b[col]+a[row*4+1]*b[col+4]+a[row*4+2]*b[col+8]+a[row*4+3]*b[col+12];
});

export function skinMatrices(rig,rotations) {
  const global=[];
  return rig.joints.map((joint,i)=>{
    const [x,y,z]=rotations[i].map(v=>v*Math.PI/180);
    const cx=Math.cos(x),sx=Math.sin(x),cy=Math.cos(y),sy=Math.sin(y),cz=Math.cos(z),sz=Math.sin(z);
    const parent=joint.parent==null?null:rig.joints[joint.parent];
    const local=[cz*cy,cz*sy*sx-sz*cx,cz*sy*cx+sz*sx,joint.x-(parent?.x??0),sz*cy,sz*sy*sx+cz*cx,sz*sy*cx-cz*sx,joint.y-(parent?.y??0),-sy,cy*sx,cy*cx,joint.z-(parent?.z??0),0,0,0,1];
    const world=joint.parent==null?local:multiply(global[joint.parent],local);global.push(world);
    const result=world.slice();
    for(let row=0;row<3;row++)result[row*4+3]-=world[row*4]*joint.x+world[row*4+1]*joint.y+world[row*4+2]*joint.z;
    return result;
  });
}

// Reference CPU skinning used by parity tests. Renderers use native skinning.
export function deformPositions(mesh,binding,rig,rotations) {
  const matrices=skinMatrices(rig,rotations),result=[];
  for(let v=0;v<mesh.positions.length/3;v++) {
    const p=mesh.positions.slice(v*3,v*3+3),out=[0,0,0];
    for(let k=0;k<4;k++) {
      const weight=binding.weights[v*4+k];if(!weight)continue;
      const m=matrices[binding.indices[v*4+k]];
      for(let axis=0;axis<3;axis++)out[axis]+=weight*(m[axis*4]*p[0]+m[axis*4+1]*p[1]+m[axis*4+2]*p[2]+m[axis*4+3]);
    }
    result.push(...out);
  }
  return result;
}
