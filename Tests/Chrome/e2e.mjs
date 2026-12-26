// stdout/stdin 只传测试触发信号和 Swift 从临时 Markdown 回读的元数据。
import assert from "node:assert/strict";
import {spawn,execFileSync} from "node:child_process";
import {mkdirSync,writeFileSync,readFileSync} from "node:fs";
import {resolve,dirname,basename} from "node:path";
import {createInterface} from "node:readline";
import {setTimeout as wait} from "node:timers/promises";
import {once} from "node:events";

const dir=process.argv[2];
assert.equal(dirname(dir),resolve(process.env.NIB_TEST_DIR || "/tmp"));
assert.match(basename(dir),/^nib-e2e-profile-[\da-f-]+$/i);
const id="fdpoalagnkkkjlcknbdipkapdihcdobg", ext=resolve("ChromeExtension");
const version=JSON.parse(readFileSync(ext+"/manifest.json")).version;
const env={...process.env,NIB_TEST_SOCKET:dir+"/bridge.sock"};
const live=process.env.NIB_E2E_LIVE;
const replies=createInterface({input:process.stdin})[Symbol.asyncIterator]();
const host=process.env.NIB_E2E_HOST;
assert(host?.startsWith("/"));
mkdirSync(dir+"/NativeMessagingHosts");
writeFileSync(dir+"/NativeMessagingHosts/dev.fishink.nib.json",JSON.stringify({
  name:"dev.fishink.nib",description:"落笔验收",type:"stdio",path:host,
  allowed_origins:["chrome-extension://"+id+"/"]
}));
const chrome=spawn("/Applications/Google Chrome.app/Contents/MacOS/Google Chrome",[
  "--headless=new","--use-mock-keychain","--no-first-run","--no-default-browser-check","--disable-background-networking",
  "--mute-audio","--autoplay-policy=no-user-gesture-required","--remote-debugging-pipe",
  "--enable-unsafe-extension-debugging","--user-data-dir="+dir,
  ...live?[]:["--no-proxy-server","--host-resolver-rules=MAP * ~NOTFOUND"],"about:blank"
],{stdio:["ignore","ignore","pipe","pipe","pipe"],env});
chrome.stderr.on("data",data=>{
  for(const line of String(data).split("\n")) if(/extension|native.messaging|host not found/i.test(line)) console.error(line.slice(0,400));
});
const exited=once(chrome,"exit");
let seq=0,buffer="",body="";
const pending=new Map();
function call(method,params={},sessionId){
  const id=++seq;
  return new Promise((resolve,reject)=>{
    const timer=setTimeout(()=>reject(Error(method+" timeout")),15000);
    pending.set(id,msg=>{
      clearTimeout(timer);
      pending.delete(id);
      if(msg.error) reject(Error(method+": "+msg.error.message)); else resolve(msg.result);
    });
    chrome.stdio[3].write(JSON.stringify({method,params,sessionId,id})+"\0");
  });
}
chrome.stdio[4].setEncoding("utf8").on("data",chunk=>{
  buffer+=chunk;
  while(buffer.includes("\0")){
    const i=buffer.indexOf("\0");
    const msg=JSON.parse(buffer.slice(0,i));
    buffer=buffer.slice(i+1);
    pending.get(msg.id)?.(msg);
    if(msg.method==="Fetch.requestPaused") call("Fetch.fulfillRequest",{
      requestId:msg.params.requestId,responseCode:200,
      responseHeaders:[{name:"Content-Type",value:"text/html; charset=utf-8"}],
      body:Buffer.from(body).toString("base64")
    },msg.sessionId);
  }
});
const status=()=>JSON.parse(execFileSync("Scripts/bridge-status.sh",[],{env}));
async function until(fn,label){
  for(let i=0;i<100;i++){
    const value=await fn();
    if(value) return value;
    await wait(120);
  }
  throw Error(label+" "+JSON.stringify(status()));
}
const dy="7123456789012345678", yt="jNQXAC9IVRw";
const urls={
  article:"https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Global_Objects/Array/map",
  watch:"https://www.youtube.com/watch?v="+yt,
  shorts:"https://www.youtube.com/shorts/N-BGhufXAd8",
  feed:"https://www.douyin.com/",
  detail:"https://www.douyin.com/video/"+dy,
  modal:"https://www.douyin.com/user/example?modal_id="+dy
};
const webm=live?"":execFileSync("ffmpeg",["-loglevel","error","-f","lavfi","-i",
  "color=black:s=64x64:r=10:d=15","-c:v","libvpx","-f","webm","pipe:1"]).toString("base64");
function checkFile(saved,ext){
  assert(saved.snapshot?.endsWith("."+ext));
  const data=readFileSync(dir+"/notes/"+saved.snapshot);
  const month=readFileSync(dir+"/notes/"+new Date().toLocaleDateString("sv-SE").slice(0,7)+".md","utf8");
  assert(month.includes('"snapshot":"'+saved.snapshot+'"') && month.includes("- 快照：[离线快照]("+saved.snapshot+")"));
  console.error(saved.snapshot,data.length,"bytes");
  return data;
}
function fixture(kind){
  if(kind==="article") return '<title>阅读</title><nav>噪音</nav><article><h2>正文</h2><p>内容</p><script>/*噪音*/</script><ul><li>列表</li></ul><blockquote>引用</blockquote><pre>code()</pre><aside>噪音</aside></article>';
  const player='<video style="width:65vw;height:55vh" muted src="data:video/webm;base64,'+webm+'"></video>';
  const channel='<a href="/@test"></a><div id="owner"><div id="channel-name"><a href="/@test">作者</a></div></div>';
  const start='<p>选中的引文</p><video hidden></video>';
  if(kind==="detail") return start+'<div data-e2e="video-detail">'+player+
    '<div data-e2e="detail-video-info" data-e2e-aweme-id="'+dy+'"><h1>作品</h1></div>'+
    '<div data-e2e="user-info"><a href="/user/abc"></a><a href="/user/abc">作者</a></div>'+
    '<a href="/video/123">无关的推荐</a></div>';
  if(kind==="feed"||kind==="modal") return start+'<div data-e2e="feed-active-video" data-e2e-vid="'+dy+'">'+
    player+'<div data-e2e="feed-video-nickname">作者</div><div data-e2e="video-desc">作品</div></div>';
  const tag=kind==="watch"?"ytd-watch-flexy":"ytd-reel-video-renderer";
  return start+"<"+tag+">"+player+channel+"<h1>作品</h1></"+tag+">";
}
try {
  console.error((await call("Browser.getVersion")).product,dir);

  const target=(await call("Target.getTargets")).targetInfos.find(t=>t.type==="page");
  const {sessionId}=await call("Target.attachToTarget",{targetId:target.targetId,flatten:true});
  const page=(method,params)=>call(method,params,sessionId);
  const evaluate=async expression=>(await page("Runtime.evaluate",{expression,returnByValue:true})).result.value;
  if(!live){
    // 在一次性无头实例内通过 Chrome 自己的开关启用加载已解压扩展的开发者模式。
    await page("Page.navigate",{url:"chrome://extensions/"});
    const toggle='document.querySelector("extensions-manager")?.shadowRoot?.querySelector("extensions-toolbar")?.shadowRoot?.querySelector("#devMode")';
    await until(()=>evaluate("!!"+toggle),"临时开发者模式开关");
    await evaluate("if(!"+toggle+".checked) "+toggle+".click()");
    await until(()=>evaluate(toggle+".checked"),"临时开发者模式");
    await page("Page.navigate",{url:"about:blank"});
  }
  assert.equal((await call("Extensions.loadUnpacked",{path:ext})).id,id);
  if(!live) await page("Fetch.enable",{patterns:[{urlPattern:"https://*"}]});
  for(const kind of live?live.split(","):Object.keys(urls)){
    const url=urls[kind];
    assert(url);
    if(!live) body=fixture(kind);
    if(live && kind==="feed"){
      await page("Page.navigate",{url:urls.detail});
      await until(()=>evaluate('[...document.querySelectorAll("a")].some(a=>a.innerText.trim()==="推荐")'),"公开页推荐入口");
      await wait(3500);
      await evaluate('[...document.querySelectorAll("a")].find(a=>a.innerText.trim()==="推荐").click()');
      await until(()=>evaluate('location.pathname==="/" && !!document.querySelector("[data-e2e=feed-active-video]")'),"推荐流未就绪，请检查是否需要登录");
    } else await page("Page.navigate",{url});
    if(kind==="article"){
      await until(()=>evaluate('!!document.querySelector("article,main") && document.readyState!=="loading"'),"文章");
      await wait(600);
      if(!live) await evaluate('(()=>{const n=document.createElement("aside");n.textContent="文".repeat(350000);document.body.append(n);getSelection().selectAllChildren(n)})()');
      process.stdout.write("article\n");
      const saved=JSON.parse((await replies.next()).value);
      if(!live){
        assert.equal(saved.quote,"文".repeat(5333));
        console.error("PASS 350000 字经 Host 落盘",Buffer.byteLength(saved.quote),"bytes");
        await evaluate('location.hash="/A"');
        await wait(350);
        process.stdout.write("defer\n");
        assert.equal((await replies.next()).value,"saved");
        await evaluate('location.hash="/B"; document.querySelector("article").textContent="错误页面"');
        process.stdout.write("switched\n");
        assert.equal((await replies.next()).value,"discarded");
        console.error("PASS SPA 旧路由快照丢弃");
      }
      const text=checkFile(saved,"md").toString();
      assert(!/<script|噪音/i.test(text));
      if(live) assert(text.includes("map()") && text.length>1500);
      else for(const item of ["## 正文","- 列表","> 引用","code()"]) assert(text.includes(item));
      continue;
    }
    if(!live){
      await until(()=>evaluate('document.querySelector("video[src]")?.readyState>=2'),kind);
      await evaluate('document.querySelector("video[src]").currentTime=4.25; getSelection().selectAllChildren(document.querySelector("p")); true');
    }
    const media='[...document.querySelectorAll("video")].find(v=>v.offsetWidth>100 && v.readyState>=2 && !v.seeking && v.currentTime>0.5)';
    await until(()=>evaluate('!!'+media),kind+" 播放器未就绪");
    await wait(live?1600:400);
    if(live && kind==="detail"){
      // 仅关闭隔离游客窗口的公开登录提示，避免遮住验收画面。
      const dialog='[...document.querySelectorAll("article,div")].find(n=>n.innerText?.startsWith("登录后免费畅享高清视频") && n.offsetWidth>500 && n.offsetWidth<innerWidth)';
      const close=await evaluate(`(()=>{const d=${dialog}; if(!d)return null; const r=d.getBoundingClientRect();return {x:r.right-32,y:r.top+32}})()`);
      if(close){
        for(const type of ["mousePressed","mouseReleased"]) await page("Input.dispatchMouseEvent",{type,...close,button:"left",clickCount:1});
        await page("Input.dispatchMouseEvent",{type:"mouseMoved",x:3,y:390});
        await wait(900);
      }
      assert(!await evaluate('document.body.innerText.includes("登录后免费畅享高清视频")'),"登录提示遮挡画面");
    }
    await until(()=>{
      const s=status(),p=s.profiles[0];
      return s.connected===1 && p.focused && p.documentReady && p.version===version;
    },"等待 hello/focus");
    if(!live && kind==="detail"){
      const stamp=status().profiles[0].focusAtMs;
      execFileSync("Scripts/reload-extension.sh",[],{env});
      await until(()=>{
        const p=status().profiles[0];
        return p?.focusAtMs>stamp && p.documentReady;
      },"等待热刷新旧页重新注入");
    }
    if(!live && kind==="modal"){
      const {windowId}=await call("Browser.getWindowForTarget",{targetId:target.targetId});
      await call("Browser.setWindowBounds",{windowId,bounds:{windowState:"fullscreen"}});
      await wait(200);
      assert.equal((await call("Browser.getWindowBounds",{windowId})).bounds.windowState,"fullscreen");
    }
    const feedId=kind==="feed" ? await evaluate('document.querySelector("[data-e2e=feed-active-video]").dataset.e2eVid') : null;
    if(kind==="feed") assert.match(feedId,/^\d+$/);
    const quote=live ? await evaluate(`(()=>{
      const el=document.querySelector('[data-e2e=feed-active-video] [data-e2e=video-desc], [data-e2e=detail-video-info] h1, ytd-watch-metadata h1');
      if(!el) return "";
      getSelection().selectAllChildren(el);
      return getSelection().toString().trim();
    })()`) : "选中的引文";
    if(!live && kind==="watch"){
      await page("Emulation.setDeviceMetricsOverride",{width:1920,height:1080,deviceScaleFactor:1,mobile:false});
      await evaluate(`(()=>{
        const c=document.createElement("canvas");
        c.width=1920;c.height=1080;c.style="position:fixed;inset:0;z-index:-1";
        const ctx=c.getContext("2d",{alpha:false}),img=ctx.createImageData(c.width,c.height);
        for(let i=0;i<img.data.length;i+=4){
          img.data[i]=Math.random()*256;img.data[i+1]=Math.random()*256;img.data[i+2]=Math.random()*256;img.data[i+3]=255;
        }
        ctx.putImageData(img,0,0);document.body.append(c);
      })()`);
      await wait(200);
      const original=await page("Page.captureScreenshot",{format:"jpeg",quality:72});
      assert(original.data.length>700000);
      console.error("大图原始 Base64 长度",original.data.length);
    }
    const before=await evaluate(media+"?.currentTime");
    process.stdout.write("capture\n");
    const saved=JSON.parse((await replies.next()).value);
    if(!live && kind==="watch") await page("Emulation.clearDeviceMetricsOverride");
    const jpg=checkFile(saved,"jpg");
    assert(jpg.length>100 && jpg.length<500000 && jpg.readUInt16BE()===0xffd8 && jpg.readUInt16BE(jpg.length-2)===0xffd9);
    assert(saved.snapshotPositionSec>0 && saved.snapshotAuthor && saved.snapshotTitle);
    const {lastCapture}=status();
    console.error(kind,lastCapture,saved.sourceApp,saved.videoId,saved.positionSec,saved.author,saved.sourceUrl);
    if(quote) assert.equal(saved.quote,quote);
    assert.equal(lastCapture.status,"captured");
    assert.equal(saved.sourceStatus,"captured");
    assert.equal(saved.sourceApp,"Chrome");
    assert(saved.title && saved.author && saved.videoId && saved.positionSec>0);
    assert(Math.abs(saved.positionSec-before)<0.5);
    if(!live){
      assert.equal(saved.title,"作品");
      assert.equal(saved.author,"作者");
      assert.equal(saved.positionSec,4.25);
    }
    if(kind==="watch"||kind==="shorts"){
      assert.equal(saved.videoId,kind==="watch"?yt:"N-BGhufXAd8");
      assert.equal(saved.sourceUrl,"https://www.youtube.com/watch?v="+saved.videoId+"&t="+Math.floor(saved.positionSec)+"s");
    }else{
      assert.equal(saved.videoId,feedId??dy);
      assert.equal(saved.sourceUrl,"https://www.douyin.com/video/"+saved.videoId+"#nibtime="+saved.positionSec);
    }
  }
  if(!live){
    process.stdout.write("defer\n");
    assert.equal((await replies.next()).value,"saved");
    const switched=await call("Target.createTarget",{url:"about:blank"});
    await wait(300);
    process.stdout.write("switched\n");
    assert.equal((await replies.next()).value,"discarded");
    console.error("PASS 保存后切走标签页丢弃快照");
    await call("Target.closeTarget",switched);
    await wait(400);
    const second=await call("Target.createTarget",{newWindow:true,url:"about:blank"});
    await until(()=>!status().profiles[0]?.documentReady,"双窗口切出播放器");
    process.stdout.write("reject\n");
    assert.equal((await replies.next()).value,"rejected");
    const rejected=status().lastCapture;
    assert.equal(rejected.status,"failed");
    assert(["no_focus","probe_failed","target_changed"].includes(rejected.reason));
    console.error("PASS 全屏捕获、旧页热刷新、切出播放器拒抓",rejected.reason);
    await call("Target.closeTarget",second);
  }
} finally {
  process.stdin.destroy();
  await call("Browser.close").catch(()=>chrome.kill());
  await exited;
}
