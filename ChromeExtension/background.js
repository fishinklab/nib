const pageKey = url => url?.replace(/^(https:\/\/(?:[\w-]+\.)*douyin\.com\/video\/\d+\/?(?:\?[^#]*)?)#nibtime=\d+(?:\.\d+)?$/, "$1");
let port, profileId, revision = 0, reportSequence = 0, delay = 250;
function post(message, requestId = crypto.randomUUID()) {
  const packet = {v: 1, requestId, profileId, message, extensionVersion:chrome.runtime.getManifest?.().version};
  if ((message.result || message.snapshotResult) &&
      new TextEncoder().encode(JSON.stringify(packet)).length > 950000)
    packet.message = {error:{_0:"missing_source"}};
  port?.postMessage(packet);
}

async function focusedTab() {
  const windows = (await chrome.windows.getAll({populate:true})).filter(w => w.focused);
  if (windows.length !== 1) return;
  const tabs = windows[0].tabs.filter(t => t.active);
  if (tabs.length === 1) return tabs[0];
}

const injections = new Map();
async function probe(t) {
  const send = () => chrome.tabs.sendMessage(t.id, {probe:true}, {frameId:0});
  try {
    return await send();
  } catch (error) {
    if (!/^https?:\/\//i.test(t.url)) throw error;
    if (!injections.has(t.id)) {
      const injection = Promise.resolve().then(() => chrome.scripting.executeScript({
        target:{tabId:t.id}, files:["extractors.js","content.js"]
      })).then(send).finally(() => injections.delete(t.id));
      injections.set(t.id, injection);
    }
    return injections.get(t.id);
  }
}

let reportedTab;
async function report() {
  const token = ++reportSequence;
  if (!port) return;
  const focus = {focused:false, windowId:-1, tabId:-1, documentId:""};
  try {
    const t = await focusedTab();
    if (token !== reportSequence) return;
    if (t?.id !== reportedTab?.id || t?.windowId !== reportedTab?.windowId ||
        pageKey(t?.url) !== pageKey(reportedTab?.url)) revision++;
    reportedTab = t;
    if (t) {
      focus.focused = true;
      focus.windowId = t.windowId;
      focus.tabId = t.id;
      focus.documentId = await probe(t) || "";
    }
  } catch {
    if (token === reportSequence) post({error:{_0:focus.focused ? "probe_failed" : "windows_failed"}});
  }
  if (token === reportSequence) post({focus:{_0:{...focus,sampledAtMs:Date.now()}}});
}

async function capture(req) {
  const token = revision;
  const {target, triggeredAtMs} = req.message.capture._0;
  const matches = t => token === revision && t &&
    (target.tabId < 0 || t.id === target.tabId) &&
    (target.windowId < 0 || t.windowId === target.windowId);
  let result = {sample:{...target,focused:false,sampledAtMs:Date.now()},status:"failed"};
  let stage = "windows_failed";
  try {
    const t = await focusedTab();
    if (!matches(t) || (reportedTab?.id === t?.id && pageKey(reportedTab?.url) !== pageKey(t?.url))) result.reason = t ? "target_changed" : "no_focus";
    else {
      stage = "probe_failed";
      const documentId = await probe(t);
      if (!documentId || (target.documentId && target.documentId !== documentId)) {
        result.reason = documentId ? "document_changed" : "document_id";
      } else {
        stage = "message_failed";
        const reply = await chrome.tabs.sendMessage(t.id, {triggeredAtMs,url:t.url}, {documentId});
        stage = "windows_failed";
        const after = await focusedTab();
        if (!matches(after) || after.id !== t.id || after.windowId !== t.windowId ||
            pageKey(after.url) !== pageKey(t.url)) result.reason = "target_changed";
        else if (!reply?.source || reply.documentId !== documentId)
          result.reason = reply?.reason || "missing_source";
        else result = {status:"captured",sourceUrl:t.url,source:reply.source,reason:reply.reason,sample:{
          focused:true,windowId:t.windowId,tabId:t.id,documentId,sampledAtMs:reply.sampledAtMs}};
      }
    }
  } catch { result.reason = stage; }
  post({result:{_0:result}}, req.requestId);
}

function connect() {
  if (port || !profileId) return;
  const p = port = chrome.runtime.connectNative("dev.fishink.nib");
  p.onDisconnect.addListener(() => {
    console.warn("落笔 Native Host 已断开",chrome.runtime.lastError?.message);
    port = null;
    reportSequence++;
    revision++;
    setTimeout(connect, delay);
    delay = Math.min(10000,delay*2);
  });
  p.onMessage.addListener(req => {
    if (req.v !== 1 || req.profileId !== profileId || p !== port) return;
    delay = 250;
    if (req.message.reload) return chrome.runtime.reload();
    if (req.message.hello) report();
    if (req.message.snapshot) snapshot(req);
    if (req.message.capture) capture(req);
  });
  post({hello:{}});
  report();
}

chrome.windows.onFocusChanged.addListener(() => { revision++; return report(); });
// 浮窗收起时 Chrome 会重新获得窗口焦点，只有切换标签才使截图失效。
let activation = 0;
chrome.tabs.onActivated.addListener(() => { activation++; return report(); });
chrome.tabs.onUpdated.addListener((id, change, tab) => {
  if (!tab.active) return;
  if (change.url && id === reportedTab?.id &&
      pageKey(change.url) === pageKey(reportedTab.url) &&
      change.status === undefined) return;
  if (change.url || change.status === "complete") report();
});
chrome.runtime.onMessage.addListener((msg, sender, respond) => {
  if (msg.identify && sender.frameId === 0) respond({documentId:sender.documentId,hot:injections.has(sender.tab?.id)});
  if (msg.ready && sender.tab?.active) report();
});
chrome.runtime.onStartup.addListener(connect);
chrome.runtime.onInstalled.addListener(connect);
(async () => {
  const saved = await chrome.storage.local.get("profileId");
  profileId = saved.profileId || crypto.randomUUID();
  if (!saved.profileId) await chrome.storage.local.set({profileId});
  connect();
})();

async function jpeg(windowId) {
  const url=await chrome.tabs.captureVisibleTab(windowId,{format:"jpeg",quality:72});
  const encoded=url.split(",")[1];
  if(encoded.length<660000) return encoded;
  const bitmap=await createImageBitmap(await (await fetch(url)).blob());
  try {
    for(let w=Math.min(1280,bitmap.width);w>=64;w=Math.floor(w*0.7)) {
      const canvas=new OffscreenCanvas(w,Math.max(1,Math.round(bitmap.height*w/bitmap.width)));
      canvas.getContext("2d").drawImage(bitmap,0,0,w,canvas.height);
      const blob=await canvas.convertToBlob({type:"image/jpeg",quality:0.65});
      if(blob.size<495000) return (await blob.bytes()).toBase64();
    }
    throw Error();
  } finally { bitmap.close(); }
}

async function snapshot(req) {
  const {windowId,tabId,documentId,sourceUrl,videoId}=req.message.snapshot._0;
  const token=activation;
  const check=async()=>{
    const [tab]=await chrome.tabs.query({windowId,active:true});
    if(tab?.id!==tabId || pageKey(tab.url)!==pageKey(sourceUrl) ||
       await probe(tab)!==documentId || token!==activation) throw Error();
  };
  const sample=async()=>{
    const r=await chrome.tabs.sendMessage(tabId,{url:sourceUrl,triggeredAtMs:Date.now(),article:!videoId},{documentId});
    if(r?.documentId!==documentId || (r.source?.videoId??r.source?.awemeId)!==videoId) throw Error();
    return r;
  };
  try {
    await check();
    const {source,markdown}=await sample();
    const result={markdown};
    if(videoId) {
      await check();
      result.jpeg=await jpeg(windowId);
      await sample();
      Object.assign(result,{title:source.title,author:source.author,positionSec:source.positionSec});
    } else if(!markdown) throw Error();
    await check();
    if(new TextEncoder().encode(JSON.stringify(result)).length>(videoId?720000:590000)) throw Error();
    post({snapshotResult:{_0:result}},req.requestId);
  } catch { post({snapshotResult:{_0:{}}},req.requestId); }
}
