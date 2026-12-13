import {readFile} from 'node:fs/promises';
import {pathToFileURL} from 'node:url';
import assert from 'node:assert/strict';
for(const dimension of ['2D','3D']) {
  const folder=`${process.argv[2]}/${dimension}-js`;
  const project=JSON.parse(await readFile(`${folder}/game.json`));
  const {GameRuntime}=await import(pathToFileURL(`${folder}/runtime.mjs`));
  let runtime=new GameRuntime(project);
  runtime.step(new Set(),.05);assert.equal(runtime.score,3);assert.equal(runtime.variables.health,10);
  runtime.step(new Set(['e']),.05);assert.equal(runtime.requestedSceneID,project.scenes[1].id);assert.equal(runtime.score,3,'Old-scene actions must stop after requesting a level');
  assert(runtime.consumeSceneRequest());assert.equal(runtime.activeSceneID,project.scenes[1].id);assert.equal(runtime.elapsed,0);
  assert.equal(runtime.score,3);assert.equal(runtime.variables.health,10);assert.equal(runtime.objects[0].name,'Other level');
  assert.equal(runtime.destroyed.size,0);assert.deepEqual(runtime.animationTimes,{});
  runtime.step(new Set(),.05);assert.equal(runtime.score,10,'New level Start events must fire');
  runtime.step(new Set(['space']),.05);assert(runtime.consumeSceneRequest());assert.equal(runtime.activeSceneID,project.scenes[0].id);
  runtime.step(new Set(),.05);assert.equal(runtime.score,13);assert.equal(runtime.objects[0].name,'Current level edit');
  runtime.requestedSceneID='missing';assert(!runtime.consumeSceneRequest());assert.equal(runtime.objects[0].name,'Current level edit');
  runtime=new GameRuntime(project);assert.equal(runtime.score,0);runtime.step(new Set(),.05);assert.equal(runtime.score,3);
  console.log(`PASS: ${dimension} JavaScript level transitions, first-request short circuit, preserved global values, fresh Start/animation state and restart`);
}
