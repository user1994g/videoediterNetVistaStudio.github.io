import {animationPose} from './animation.mjs';

// Explicit ZYX matches native SceneKit matrix tests (Rz * Ry * Rx), avoiding
// the default Three XYZ convention when more than one axis is animated.
export function createCharacterMesh(THREE,geometry,material,rig,binding) {
  geometry.setAttribute('skinIndex',new THREE.Uint16BufferAttribute(binding.indices,4));
  geometry.setAttribute('skinWeight',new THREE.Float32BufferAttribute(binding.weights,4));
  const node=new THREE.SkinnedMesh(geometry,material), bones=[];
  rig.joints.forEach(joint=>{
    const bone=new THREE.Bone(), parent=joint.parent==null?null:rig.joints[joint.parent];
    bone.name=joint.name;bone.position.set(joint.x-(parent?.x??0),joint.y-(parent?.y??0),joint.z-(parent?.z??0));
    (joint.parent==null?node:bones[joint.parent]).add(bone);bones.push(bone);
  });
  node.updateMatrixWorld(true);node.bind(new THREE.Skeleton(bones));
  // The bind-pose sphere can otherwise incorrectly hide a moving arm or leg.
  node.frustumCulled=false;
  return {node,bones,pose(time,walking){
    animationPose(rig,time,walking).forEach((rotation,index)=>bones[index].rotation.set(...rotation.map(v=>v*Math.PI/180),'ZYX'));
  }};
}
