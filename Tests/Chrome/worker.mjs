import vm from "node:vm";
import assert from "node:assert/strict";
import {readFileSync} from "node:fs";
const worker=readFileSync("ChromeExtension/background.js","utf8");
const event=()=>({addListener(fn){this.fire=fn}});
const wait=()=>new Promise(r=>setImmediate(r));
async function profile(storage={}) {
  let reloads=0;
  const sent=[];
  const port={onMessage:event(),onDisconnect:event(),postMessage:m=>sent.push(m)};
  const tab={id:3,windowId:8,active:true,url:"https://example.org/"};
  const window={focused:true,tabs:[tab]};
  const chrome={
    windows:{onFocusChanged:event(),getAll:async()=>[window]},
    runtime:{reload:()=>reloads++,connectNative:name=>{assert.equal(name,"dev.fishink.nib");return port},
      onMessage:event(),onStartup:event(),onInstalled:event()},
    storage:{local:{get:async()=>storage,set:async o=>Object.assign(storage,o)}},
    tabs:{onActivated:event(),onUpdated:event(),sendMessage:async(id,msg,options)=>{
      if(msg.probe)return "doc";
      assert.equal(options.documentId,"doc");
      return {documentId:"doc",source:{canonicalUrl:tab.url},sampledAtMs:Date.now()};
    }}
  };
  vm.runInNewContext(worker,{chrome,crypto,setTimeout,TextEncoder});
  await wait();
  const [hello,focus]=sent;
  assert(hello.message.hello && focus.message.focus._0.focused);
  const target=focus.message.focus._0;
  const request={...hello,requestId:"capture",message:{capture:{_0:{target,triggeredAtMs:Date.now()}}}};
  async function capture(){
    port.onMessage.fire(request);
    await wait();
    return sent.at(-1).message.result._0.status;
  }
  assert.equal(await capture(),"captured");
  request.message.capture._0.target={windowId:-1,tabId:-1,documentId:"",focused:false};
  assert.equal(await capture(),"captured");
  const sample=sent.at(-1).message.result._0.sample;
  assert(sample.focused && sample.documentId==="doc" && sample.tabId===3 && sample.windowId===8);
  const original=chrome.tabs.sendMessage;
  let injections=0, probes=0, hot;
  chrome.tabs.sendMessage=async(...args)=>{
    if(args[1].probe && ++probes===1) throw Error("无接收端");
    return original(...args);
  };
  chrome.scripting={executeScript:async opts=>{
    injections++;
    assert.deepEqual(JSON.parse(JSON.stringify(opts)),{
      target:{tabId:3},files:["extractors.js","content.js"]});
    chrome.runtime.onMessage.fire({identify:true},{frameId:0,tab,documentId:"doc"},r=>hot=r.hot);
  }};
  assert.equal(await capture(),"captured");
  assert.equal(hot,true);
  assert.equal(probes,2);
  probes=0;
  tab.url="chrome://settings/";
  assert.equal(await capture(),"failed");
  assert.equal(injections,1);
  tab.url="http://example.org/";
  probes=0;
  await chrome.tabs.onActivated.fire();
  assert.equal(sent.at(-1).message.focus._0.documentId,"doc");
  assert.equal(injections,2);
  window.focused=false;
  assert.equal(await capture(),"failed");
  request.message.capture._0.target=target;
  window.focused=true;
  tab.id++;
  assert.equal(await capture(),"failed");
  await chrome.windows.onFocusChanged.fire();
  assert.equal(sent.at(-1).message.focus._0.tabId,4);
  const reload={...hello,message:{reload:{}}};
  port.onMessage.fire({...reload,profileId:"other"});
  port.onMessage.fire({...reload,v:2});
  assert.equal(reloads,0);
  port.onMessage.fire(reload);
  assert.equal(reloads,1);
  return hello.profileId;
}
const store={};
const a=await profile(store);
assert.equal(a,await profile(store));
assert.notEqual(a,await profile());
console.log("PASS Worker 持久化、独立资料、窗口和标签二次校验、扩展刷新");

const content=readFileSync("ChromeExtension/content.js","utf8");
const extractors=readFileSync("ChromeExtension/extractors.js","utf8");
const listeners=[];
const document={hidden:false,hasFocus:()=>false};
const location={href:"https://www.douyin.com/video/123#nibtime=1"};
let starts=0;
const context=vm.createContext({document,location,chrome:{runtime:{
  sendMessage:async()=>({documentId:"old",hot:true}),
  onMessage:{addListener:fn=>listeners.push(fn)}
}}});
for(let i=0;i<2;i++){
  vm.runInContext(extractors,context);
  context.Nib.start=hot=>{if(hot)starts++};
  context.Nib.extract=()=>({positionSec:42.75});
  vm.runInContext(content,context);
}
await wait();
assert.equal(starts,1);
assert.equal(listeners.length,1);
const read=url=>new Promise(resolve=>listeners[0]({url,triggeredAtMs:Date.now()},{},resolve));
assert.equal((await read(location.href.split("#")[0])).source.positionSec,42.75);
assert.equal(await read(location.href.replace("=1","=2")).then(r=>r.documentId),"old");
assert.equal((await read("https://www.douyin.com/video/124")).reason,"url_changed");
document.hidden=true;
assert.equal((await read(location.href)).reason,"hidden");
console.log("PASS 无文档焦点、片段差异、隐藏页与跨视频拒绝、重复注入");
document.hidden=false;
location.href="https://example.org/#/B";
const article=url=>new Promise(resolve=>listeners[0]({url,article:true},{},resolve));
context.Nib.article=()=>"B";
assert.equal((await article("https://example.org/#/A")).reason,"url_changed");
assert.equal((await article(location.href)).markdown,"B");
console.log("PASS SPA #/A → #/B 拒抓");
let scans=0, intervals=0;
const events={};
class Video { paused=true; currentTime=1; playbackRate=2; readyState=4; }
const mediaContext=vm.createContext({
  HTMLVideoElement:Video,document:{hidden:false,addEventListener(name,cb){events[name]=cb},querySelectorAll(){scans++;return []},elementFromPoint(){return null}},
  location:{hostname:"www.youtube.com",href:"https://www.youtube.com/watch?v=test"},
  window:{addEventListener(){}},URL,innerWidth:1000,innerHeight:600,
  setInterval(){intervals++},setTimeout(){intervals++}
});
vm.runInContext(extractors,mediaContext);
mediaContext.Nib.start();
const target=new Video();
events.pause({target});
for(let i=0;i<100;i++) events.timeupdate({target});
assert.equal(intervals,0);
assert.equal(scans,0);
console.log("PASS 暂停零定时轮询");
