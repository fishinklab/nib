import {spawn,execFileSync} from "node:child_process";
import {readFileSync,writeFileSync,mkdtempSync} from "node:fs";
import {pathToFileURL} from "node:url";
import assert from "node:assert/strict";
import {createHash,createPublicKey} from "node:crypto";
const manifest=JSON.parse(readFileSync("ChromeExtension/manifest.json"));
const key=Buffer.from(manifest.key,"base64");
assert.equal(createPublicKey({key,type:"spki",format:"der"}).asymmetricKeyDetails.modulusLength,2048);
const id=createHash("sha256").update(key).digest("hex").slice(0,32).replace(/./g,c=>"abcdefghijklmnop"[parseInt(c,16)]);
assert(readFileSync("Scripts/install-host.sh","utf8").includes("id="+id));
console.log("PASS RSA-2048",id);
const dir=mkdtempSync((process.env.NIB_TEST_DIR || "/tmp")+"/nib-dom-");
execFileSync("ffmpeg",["-loglevel","error","-f","lavfi","-i","color=black:s=64x64:r=10:d=6","-c:v","libvpx","-f","webm",dir+"/movie.webm"]);
const video=readFileSync(dir+"/movie.webm");
const script=readFileSync("ChromeExtension/extractors.js","utf8");
async function run(){
  const ok=(condition,label)=>{if(!condition)throw Error(label);console.log(label)};
  const extract=Nib.extract;
  document.body.innerHTML="<article><nav>噪音</nav><p>"+"中".repeat(50000)+"</p></article>";
  ok(Nib.article()==="中".repeat(40000),"阅读正文去噪与四万字截断");
  document.body.innerHTML="<article>开头"+"<i></i>".repeat(13000)+"尾部</article>";
  ok(Nib.article()==="开头","巨型 DOM 节点预算");
  document.title="  标题   示例 ";
  document.body.innerHTML="<p> 首行\n次行 </p>";
  getSelection().selectAllChildren(document.querySelector("p"));
  const page=extract(Date.now(),"https://example.org/read");
  ok(page.title==="标题 示例" && page.canonicalUrl==="https://example.org/read" && page.quote==="首行 次行","网页引文");
  document.body.innerHTML='<h1>标题</h1><a href="/@author">频道</a><video></video>';
  const v=document.querySelector("video");
  const prop=(name,value)=>Object.defineProperty(v,name,{value,configurable:true});
  prop("readyState",4);prop("paused",false);prop("currentTime",10.25);prop("playbackRate",2);
  const now=Date.now;
  Date.now=()=>1000;
  Nib.beat(v);
  Date.now=()=>1100;prop("currentTime",10.45);
  const yt=extract(1025,"https://www.youtube.com/watch?v=abc");
  ok(Math.abs(yt.positionSec-10.3)<1e-6 && yt.canonicalUrl.endsWith("watch?v=abc&t=10s") && yt.author==="频道","YouTube 心跳倍速校正");
  Nib.beat(v,"waiting");
  Date.now=()=>1200;
  ok(Nib.position(v,1150)===10.45,"缓冲期间零回推");
  prop("paused",true);
  const short=extract(1025,"https://www.youtube.com/shorts/xyz");
  ok(short.positionSec===10.45 && short.originalUrl.endsWith("/xyz") && short.canonicalUrl.endsWith("watch?v=xyz&t=10s"),"Shorts 暂停");
  Date.now=now;
  const id="7891234567891234567",url="https://www.douyin.com/";
  document.body.innerHTML='<video hidden></video><video style="width:0"></video><video style="opacity:0;position:absolute"></video><article data-e2e="feed-active-video" data-e2e-vid="'+id+'"><b data-e2e="feed-video-author">作者</b><p data-e2e="video-description">作品</p></article>';
  const item=document.querySelector("article");
  item.append(v);
  v.style="position:fixed;inset:0;width:100vw;height:100vh";
  const dy=extract(now()-100,url);
  ok(dy.awemeId===id && dy.author==="作者" && dy.positionSec===10.45 && dy.canonicalUrl===url+"video/"+id+"#nibtime=10.45","抖音隐藏预载与暂停");
  for (const suffix of ["展开","收起","...展开"," … 收起","...展开 收起"]) {
    item.querySelector("p").textContent="展开方法"+suffix;
    ok(extract(now(),url)?.title==="展开方法","抖音去尾"+suffix);
  }
  item.querySelector("p").textContent="作品";
  item.removeAttribute("data-e2e");
  const modal=url+"user/test?from=profile&modal_id=7123456789012345678";
  ok(extract(now(),modal)===null,"弹窗作品号冲突拒抓");
  item.removeAttribute("data-e2e-vid");
  prop("paused",false);
  const playing=extract(now(),modal);
  ok(playing?.awemeId==="7123456789012345678" && Math.abs(playing.positionSec-10.45)<0.05 &&
    playing.canonicalUrl.startsWith(url+"video/7123456789012345678#nibtime="),"用户主页弹窗播放秒数");
  item.dataset.e2eVid=id;
  ok(extract(now(),url)?.awemeId===id,"视口回退");
  Object.defineProperty(v,"currentTime",{get(){item.dataset.e2eVid="123";return 2}});
  ok(extract(now(),url)===null,"切条拒抓");
  item.dataset.e2eVid=id;
  document.body.replaceChildren(item);
  const real=document.createElement("video");
  v.replaceWith(real);
  Nib.jump(url+"video/"+id+"#nibtime=2.4");
  real.src=window.sample;
  await new Promise((resolve,reject)=>{
    real.addEventListener("seeked",resolve,{once:true});
    real.onerror=()=>reject(Error("媒体加载失败"));
    setTimeout(()=>reject(Error("没有跳转")),4000);
  });
  await new Promise(resolve=>setTimeout(resolve,400));
  ok(Math.abs(real.currentTime-2.4)<0.05,"#nibtime 真实 WebM 回跳");
  for (const rate of [1.5,2]) {
    real.muted=true;
    real.playbackRate=rate;
    let seeks=0;
    const count=()=>seeks++;
    real.addEventListener("seeking",count);
    await real.play();
    Nib.jump(url+"video/"+id+"#nibtime=1");
    await new Promise(resolve=>setTimeout(resolve,750));
    real.pause();
    real.removeEventListener("seeking",count);
    ok(seeks===1 && real.currentTime>1.65,rate+"x 只跳一次");
  }
}
const html=dir+"/test.html";
writeFileSync(html,`<!doctype html><meta charset="utf-8"><body><script>
window.sample="data:video/webm;base64,${video.toString("base64")}";
${script}
let checks=[];
console.log=s=>checks.push(s);
(${run})().then(()=>document.body.textContent="PASS "+checks.join(", ")).catch(e=>document.body.textContent="FAIL "+e.stack);
</script>`);
const chrome=spawn("/Applications/Google Chrome.app/Contents/MacOS/Google Chrome",
  ["--headless=new","--use-mock-keychain","--no-first-run","--no-default-browser-check","--disable-background-networking",
   "--user-data-dir="+dir+"/profile","--remote-debugging-pipe","about:blank"],
  {stdio:["ignore","ignore","ignore","pipe","pipe"]});
let seq=0,buffer="";
const pending=new Map();
chrome.stdio[4].setEncoding("utf8").on("data",chunk=>{
  buffer+=chunk;
  while(buffer.includes("\0")){
    const i=buffer.indexOf("\0");
    const msg=JSON.parse(buffer.slice(0,i));
    buffer=buffer.slice(i+1);
    pending.get(msg.id)?.(msg);
  }
});
function call(method,params={},sessionId){
  const id=++seq;
  return new Promise((resolve,reject)=>{
    const timeout=setTimeout(()=>reject(Error(method)),8000);
    pending.set(id,msg=>{
      clearTimeout(timeout);
      pending.delete(id);
      if(msg.error) reject(Error(msg.error.message));else resolve(msg.result);
    });
    chrome.stdio[3].write(JSON.stringify({method,params,sessionId,id})+"\0");
  });
}
try {
  const {targetId}=await call("Target.createTarget",{url:"about:blank"});
  const {sessionId}=await call("Target.attachToTarget",{targetId,flatten:true});
  await call("Page.navigate",{url:pathToFileURL(html).href},sessionId);
  let status;
  for(let i=0;i<100;i++){
    await new Promise(r=>setTimeout(r,75));
    status=(await call("Runtime.evaluate",{expression:"document.body?.innerText"},sessionId)).result.value;
    if(/^(PASS|FAIL) /.test(status))break;
  }
  console.log(status);
  assert(status?.startsWith("PASS "));
} finally {
  await call("Browser.close");
}
