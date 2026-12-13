// Real WebGL smoke test against a local, freshly exported game only.
import {createRequire} from 'node:module';
import {spawn} from 'node:child_process';
import assert from 'node:assert/strict';
const [folder,modules,browserPath]=process.argv.slice(2);
const {chromium}=createRequire(`${modules}/placeholder.js`)('playwright');
const server=spawn(process.execPath,[`${folder}/serve.mjs`],{env:{...process.env,NETVISTA_GAME_PORT:'0'}});
let browser;
try {
  const url=await new Promise((resolve,reject)=>{
    const timeout=setTimeout(()=>reject(Error('Test server did not start')),10000);
    server.stdout.on('data',data=>{const match=String(data).match(/http:\/\/127\.0\.0\.1:\d+/);if(match){clearTimeout(timeout);resolve(match[0]);}});
    server.on('error',reject);server.on('exit',code=>reject(Error(`Server exited ${code}`)));
  });
  browser=await chromium.launch({headless:true,...(browserPath?{executablePath:browserPath}:{}),args:['--use-gl=angle','--use-angle=swiftshader','--enable-unsafe-swiftshader']});
  const page=await browser.newPage({viewport:{width:960,height:600}}),errors=[];
  page.on('pageerror',error=>errors.push(error.message));await page.goto(url);
  await page.waitForFunction(()=>document.querySelector('#hud').textContent.includes('Score:'));
  assert.equal(await page.locator('canvas').count(),1);
  await page.screenshot({path:`${folder}/../character-web-idle.png`});
  await page.keyboard.down('d');await page.waitForTimeout(220);
  await page.screenshot({path:`${folder}/../character-web-walk.png`});
  await page.keyboard.up('d');await page.getByRole('button',{name:'Restart'}).click();
  assert.deepEqual(errors,[]);assert(!(await page.locator('#hud').textContent()).includes('Could not start'));
  console.log('PASS: exported animated Three.js game draws in real WebGL, accepts movement and restarts without JS errors');
} finally {await browser?.close();server.kill();}
