import {readFile} from 'node:fs/promises';
import {pathToFileURL} from 'node:url';
import assert from 'node:assert/strict';
const folder=process.argv[2],threePath=process.argv[3];
const project=JSON.parse(await readFile(`${folder}/game.json`)),expected=JSON.parse(await readFile(`${folder}/expected.json`));
const {animationPose,deformPositions,spriteFrame}=await import(pathToFileURL(`${folder}/animation.mjs`));
const {GameRuntime}=await import(pathToFileURL(`${folder}/runtime.mjs`));
const obj=project.objects[0],mesh=project.meshes[obj.modelID],binding=project.skinBindings[obj.id];
function close(a,b,tolerance=3e-6) {assert.equal(a.length,b.length);for(let i=0;i<a.length;i++)assert(Math.abs(a[i]-b[i])<tolerance,`index ${i}: ${a[i]} != ${b[i]}`);}
let THREE,createCharacterMesh;
if(threePath) {THREE=await import(pathToFileURL(threePath));({createCharacterMesh}=await import(pathToFileURL(`${folder}/skin-three.mjs`)));}
for(const sample of expected.samples) {
  const pose=animationPose(sample.rig,sample.time,sample.walking);close(pose.flat(),sample.pose.flat(),1e-8);
  close(deformPositions(mesh,binding,sample.rig,pose),sample.positions);
  if(THREE) {
    const geometry=new THREE.BufferGeometry();geometry.setAttribute('position',new THREE.Float32BufferAttribute(mesh.positions,3));
    const character=createCharacterMesh(THREE,geometry,new THREE.MeshBasicMaterial(),sample.rig,binding);
    character.pose(sample.time,sample.walking);character.node.updateMatrixWorld(true);character.node.skeleton.update();
    const positions=[];
    for(let vertex=0;vertex<mesh.positions.length/3;vertex++) {
      const point=new THREE.Vector3(...mesh.positions.slice(vertex*3,vertex*3+3));character.node.applyBoneTransform(vertex,point);positions.push(...point.toArray());
    }
    close(positions,sample.positions);geometry.dispose();character.node.material.dispose();character.node.skeleton.dispose();
  }
}
const runtime=new GameRuntime(project);
for(const step of expected.trace) {runtime.step(new Set(step.keys),.05);assert.deepEqual(runtime.animations,step.animations);assert.deepEqual(Object.keys(runtime.animationTimes).sort(),Object.keys(step.times).sort());for(const id in step.times)assert(Math.abs(runtime.animationTimes[id]-step.times[id])<1e-8);}
const sheet=project.objects[1].spriteSheet;
assert.deepEqual(spriteFrame(sheet,.1,true),{frame:1,x:.5,y:.5,width:.5,height:.5});
assert.equal(spriteFrame(sheet,.7,false).frame,0);assert.equal(spriteFrame(sheet,.5,true).frame,1);
console.log(`PASS: ${expected.samples.length} JS clip/skin samples and 100-frame runtime parity${THREE?'; actual Three.js SkinnedMesh vertex deformation verified':''}`);
