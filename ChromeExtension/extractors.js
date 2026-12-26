globalThis.Nib ??= (() => {
  const feed = '[data-e2e="feed-active-video"]';
  const detail = '[data-e2e="video-detail"]';
  const info = '[data-e2e="detail-video-info"]';
  const ids = '[data-e2e-vid],[data-aweme-id],[data-e2e-aweme-id]';
  const author = '[data-e2e="feed-video-nickname"],[data-e2e="feed-video-author"],[data-e2e="video-author-name"],a[href*="/user/"]';
  const description = '[data-e2e="video-desc"],[data-e2e="video-description"],[data-e2e="feed-video-desc"],[class*="video-info-detail"]';
  let beats = new WeakMap();
  let last, cancelJump;
  const clean = s => s?.replace(/\s+/g," ").trim();
  // 逗号选择器按 DOM 顺序返回，头像链接往往早于真正的作者名。
  function text(el, ...selectors) {
    for (const selector of selectors) {
      for (const node of el.querySelectorAll(selector)) {
        const value = clean(node.textContent);
        if (value) return value;
      }
    }
  }
  const platform = host => /(^|\.)douyin\.com$/.test(host) ? "dy" :
    /(^|\.)youtube\.com$/.test(host) ? "yt" : "";
  function beat(v, event) {
    const old = beats.get(v);
    const blocked = event==="waiting" || event==="seeking" || event==="emptied" ||
      (old?.blocked && !["playing","seeked"].includes(event));
    const b = {blocked,time:v.currentTime,wall:Date.now(),rate:v.playbackRate,paused:v.paused || blocked || v.seeking || v.readyState<3,src:v.currentSrc};
    beats.set(v,b);
    return b;
  }
  function position(v, trigger) {
    const old = beats.get(v), now = beat(v);
    if (now.paused) return now.time;
    if (old && !old.paused && old.src === now.src && old.wall <= trigger &&
        trigger-old.wall < 300 && old.rate === now.rate &&
        Math.abs(old.time+(now.wall-old.wall)*old.rate/1000-now.time)<0.04)
      return Math.max(0,old.time+(trigger-old.wall)*old.rate/1000);
    return now.time;
  }
  function active() {
    const x = innerWidth/2, y = innerHeight/2;
    const hit = document.elementFromPoint(x,y);
    const full = document.fullscreenElement;
    const choices = [];
    for (const v of document.querySelectorAll("video")) {
      if (full && !full.contains(v)) continue;
      const r = v.getBoundingClientRect();
      if (!v.checkVisibility({opacityProperty:true,visibilityProperty:true})) continue;
      const width = Math.min(innerWidth,r.right)-Math.max(0,r.left);
      const height = Math.min(innerHeight,r.bottom)-Math.max(0,r.top);
      if (width<=0 || height<=0) continue;
      const center = r.left<=x && r.right>x && r.top<=y && r.bottom>y;
      choices.push({v, rank:[+!!v.closest(feed), +(hit===v), +center,
        width*height, beats.get(v)?.wall || 0, +!v.paused]});
    }
    function compare(a,b) {
      for (let i=0;i<a.rank.length;i++) if (a.rank[i]!==b.rank[i]) return b.rank[i]-a.rank[i];
      return 0;
    }
    choices.sort(compare);
    if (choices.length>1 && !compare(...choices)) return;
    return choices[0]?.v;
  }
  function container(v) {
    const item = v.closest(feed) || v.closest(detail);
    if (item) return item;
    for (let el=v.parentElement;el;el=el.parentElement) {
      if (el.querySelectorAll("video").length>1) break;
      if (el.querySelector(author) && el.querySelector(description)) return el;
    }
    return v.closest(ids) || v.parentElement;
  }
  function dyId(v, root, url) {
    const local = new Set();
    const add = id => { if (/^\d+$/.test(id)) local.add(id); };
    // 详情页还包含相关作品、评论与隐藏的预载播放器，仅取主作品信息。
    const main = root.matches(detail) ? root.querySelector(info) : root;
    if (!main) return;
    for (const el of [v.closest(ids),root,main,...main.querySelectorAll(ids)]) {
      add(el?.getAttribute("data-e2e-aweme-id"));
      add(el?.getAttribute("data-e2e-vid"));
      add(el?.getAttribute("data-aweme-id"));
    }
    if (!local.size) for (const a of main.querySelectorAll('a[href*="/video/"]'))
      add(new URL(a.href).pathname.match(/^\/video\/(\d+)/)?.[1]);
    const modal = url.searchParams.get("modal_id");
    const path = url.pathname.match(/^\/video\/(\d+)\/?$/)?.[1];
    if (local.size>1) return;
    const id = [...local][0];
    if (id && (modal || path) && id !== (modal || path)) return;
    if (id) return id;
    // 用户主页下方可能还有预加载视频，只将弹窗作品号绑定到前景播放器。
    if (url.pathname.startsWith("/user/") && /^\d+$/.test(modal)) {
      const r = v.getBoundingClientRect();
      const hit = document.elementFromPoint(
        (Math.max(0,r.left)+Math.min(innerWidth,r.right))/2,
        (Math.max(0,r.top)+Math.min(innerHeight,r.bottom))/2);
      if (hit === v || (root !== document.body && hit && root.contains(hit))) return modal;
      return;
    }
    // 多播放器推荐流不能单凭地址栏推断当前作品。
    if (document.querySelectorAll("video").length===1)
      return /^\d+$/.test(modal || path) ? modal || path : undefined;
  }
  function snapshot(url) {
    const v = active();
    if (!v) return;
    const dy = platform(url.hostname)==="dy";
    const root = dy ? container(v) : v.closest("ytd-reel-video-renderer,ytd-shorts-video-renderer,ytd-watch-flexy") || document;
    const id = dy ? dyId(v,root,url) : url.searchParams.get("v") || url.pathname.split("/")[2];
    const rendered = root.getAttribute?.("video-id");
    if (!id || (rendered && rendered!==id)) return;
    return {v,root,id,src:v.currentSrc};
  }
  const same = (a,b) => a && b && a.id===b.id && a.v===b.v && a.root===b.root && a.src===b.src;
  function matchesLast(a) {
    return last && same({...last,v:last.v.deref(),root:last.root.deref()},a);
  }
  function remember(a) {
    if (a && !matchesLast(a))
      last={v:new WeakRef(a.v),root:new WeakRef(a.root),id:a.id,src:a.src,at:Date.now()};
  }
  function clip(value, limit) {
    if (!value) return value;
    const bytes = new Uint8Array(limit);
    const {read} = new TextEncoder().encodeInto(value,bytes);
    return value.slice(0,read);
  }
  function extract(trigger, href=location.href, fail=()=>null) {
    if (href.length>16000) return fail("url_changed");
    const result = collect(trigger,href,fail);
    if (!result) return result;
    for (const key of ["title","author","quote"]) result[key]=clip(result[key],16000);
    for (const key of ["canonicalUrl","originalUrl","videoId","awemeId"])
      if (result[key]?.length>16000) return fail("url_changed");
    return result;
  }
  function collect(trigger, href, fail) {
    const url = new URL(href), site = platform(url.hostname);
    const quote = window.getSelection()?.toString().trim() || undefined;
    const source = {sourceApp:"Chrome",quote};
    const shorts = url.pathname.startsWith("/shorts/");
    if (!(site==="yt" && (shorts || url.pathname==="/watch")) &&
        !(site==="dy" && (url.pathname==="/" || url.pathname.startsWith("/video/") ||
          url.searchParams.has("modal_id") || document.querySelector(feed)))) {
      const canonical = document.querySelector('link[rel="canonical"]')?.href;
      return {...source,title:clean(document.title),canonicalUrl:
        !url.hash && canonical && new URL(canonical).origin===url.origin ? canonical : url.href};
    }
    const a = snapshot(url);
    if (!a) return fail("video_identity");
    if (a.v.readyState<1 || a.v.seeking) return fail("video_not_ready");
    if (last && (last.at>trigger || !matchesLast(a))) {
      // 旧播放器已被 SPA 替换时，本次拒抓，后续按键可重新确认新播放器。
      if (!matchesLast(a)) remember(a);
      return fail("video_changed");
    }
    const {v,root,id} = a;
    const sec = position(v,trigger);
    if (!Number.isFinite(sec) || sec<0) return fail("invalid_time");
    source.positionSec = sec;
    if (site==="dy") {
      source.awemeId=id;
      if (root.matches(detail)) {
        source.author=text(root,'[data-e2e="user-info"] a[href*="/user/"]');
        source.title=text(root,info+" h1",info+" "+'[data-e2e="video-desc"]');
      } else {
        source.author=text(root,'[data-e2e="feed-video-nickname"],[data-e2e="feed-video-author"],[data-e2e="video-author-name"]',author);
        source.title=text(root,'[data-e2e="video-desc"]',description);
      }
      source.canonicalUrl="https://www.douyin.com/video/"+id+"#nibtime="+sec;
    } else {
      if (!/^[\w-]+$/.test(id) || v.closest(".ad-showing")) return fail("invalid_video_or_ad");
      source.videoId=id;
      source.title=text(root,"h1 yt-formatted-string,h1,.ytShortsVideoTitleViewModelShortsVideoTitle") ||
        clean(document.title.replace(/ - YouTube$/,""));
      source.author=text(root,'#owner #channel-name a','#owner #channel-name yt-formatted-string',
        'ytd-channel-name a','a[href^="/@"]');
      if (shorts) source.originalUrl=url.href;
      source.canonicalUrl="https://www.youtube.com/watch?v="+id+"&t="+Math.floor(sec)+"s";
    }
    if (!same(a,snapshot(url))) return fail("video_changed");
    // 仅当播放器和作品号已交叉核实，才允许缺失的展示字段单独降级。
    if (!source.title && (site==="yt" || root.matches(detail)))
      source.title=clean(document.title.replace(/ - (YouTube|抖音)$/,""));
    if (site==="dy" && source.title)
      source.title=source.title.replace(/(?:\s*(?:\.{3}|…+)?\s*(?:展开|收起))+$/u,"").trimEnd();
    if (!source.author || !source.title) fail("metadata_incomplete");
    return source;
  }
  function jump(href=location.href) {
    cancelJump?.();
    const url=new URL(href);
    const id=url.pathname.match(/^\/video\/(\d+)\/?$/)?.[1];
    const match=url.hash.match(/^#nibtime=(\d+(?:\.\d+)?)$/);
    if (!id || !match || platform(url.hostname)!=="dy") return;
    const target=Number(match[1]), start=Date.now(), original=location.href;
    let timer, attempts=0, sent, player;
    function stop() {
      clearTimeout(timer);
      for (const type of ["loadedmetadata","seeked","playing"]) document.removeEventListener(type,seek,true);
      if (cancelJump===stop) cancelJump=undefined;
    }
    function seek() {
      clearTimeout(timer);
      const now=Date.now();
      if (document.hidden || location.href!==original || now-start>10000) return stop();
      const a=snapshot(url);
      if (a?.id===id && a.v.readyState>=1 && !a.v.seeking && target<=a.v.duration) {
        const v=a.v;
        const elapsed=player?.deref()===v ? (now-sent)/1000 : 0;
        const delta=v.currentTime-target;
        if (delta>=-0.1 && delta<=0.15+elapsed*Math.max(0,v.playbackRate)) return stop();
        if (++attempts>5) return stop();
        player=new WeakRef(v);
        sent=now;
        v.currentTime=target;
      }
      // 尚未就绪或已暂停时只等媒体事件，不在后台轮询播放器。
      if (a?.id===id && !a.v.paused && attempts>0) timer=setTimeout(seek,400);
    }
    for (const type of ["loadedmetadata","seeked","playing"]) document.addEventListener(type,seek,true);
    cancelJump=stop;
    seek();
  }
  function start(hot = false) {
    if (!platform(location.hostname)) return;
    let previous=location.href;
    function route() {
      if (previous===location.href) return;
      previous=location.href;
      jump();
    }
    // timeupdate 是播放器自身的心跳，常规采样只读事件目标，不遍历 DOM。
    for (const type of ["play","pause","playing","waiting","seeking","seeked","ratechange","timeupdate","loadedmetadata","emptied"])
      document.addEventListener(type,e=>{
        const v=e.target;
        if (document.hidden || !(v instanceof HTMLVideoElement)) return;
        beat(v,type);
        route();
        if (type==="pause") cancelJump?.();
        if (["play","playing","loadedmetadata","seeked"].includes(type)) remember(snapshot(new URL(location.href)));
      },true);
    function reset() {
      cancelJump?.();
      last=undefined;
      beats=new WeakMap();
    }
    document.addEventListener("visibilitychange",()=>document.hidden ? reset() : route());
    window.addEventListener("pagehide",reset);
    window.addEventListener("hashchange",route);
    window.addEventListener("popstate",route);
    if (!hot) jump();
  }
  function article() {
    const skip="script,style,noscript,nav,header,footer,aside,form,iframe,svg,button,template,[hidden],[aria-hidden=true],[role=navigation],[role=banner],[role=dialog],.advertisement,.sidebar,.comments";
    let nodes=12000, chars=120000;
    const root=document.createElement("div");
    function copy(from,to,depth) {
      if (depth>=48) return;
      for (let n=from.firstChild;n && nodes>0 && chars>0;n=n.nextSibling) {
        nodes--;
        if (n.nodeType===3) {
          const value=n.data.slice(0,chars);
          chars-=value.length;
          to.append(value);
        } else if (n.nodeType===1 && !n.matches(skip)) {
          const child=document.createElement(/^(article|main|section|div|p|h[1-6]|a|ul|ol|li|tr|figure|blockquote|br|pre)$/.test(n.localName)?n.localName:"span");
          if (n.getAttribute("role")==="main") child.setAttribute("role","main");
          to.append(child);
          copy(n,child,depth+1);
        }
      }
    }
    copy(document.body,root,0);
    const cleanText=n=>n.textContent.replace(/\s+/g," ").trim();
    let main;
    for(const selector of ["article","main",'[role="main"]',"section,div"]) {
      let best=0;
      for(const n of root.querySelectorAll(selector)) {
        const length=cleanText(n).length;
        const links=[...n.querySelectorAll("a")].reduce((s,a)=>s+cleanText(a).length,0);
        const score=(length-links)/Math.sqrt(1+n.childElementCount*0.03);
        if(score>best) { main=n; best=score; }
      }
      if(main) break;
    }
    function render(n) {
      if(n.nodeType===3) return n.data.replace(/\s+/g," ");
      if(n.nodeType!==1) return "";
      const tag=n.localName;
      if(tag==="br") return "\n";
      if(tag==="pre") {
        const fence="\x60".repeat(Math.max(3,...Array.from(n.textContent.matchAll(/\x60+/g),m=>m[0].length+1)));
        return "\n\n"+fence+"\n"+n.textContent+"\n"+fence+"\n\n";
      }
      const body=Array.from(n.childNodes,render).join("");
      const text=body.trim();
      if(!text) return body;
      if(/^h[1-6]$/.test(tag)) return "\n\n"+"#".repeat(+tag[1])+" "+text+"\n\n";
      if(tag==="li") return (n.parentElement.localName==="ol"?"1. ":"- ")+text.replaceAll("\n","\n  ")+"\n";
      if(tag==="blockquote") return "\n\n> "+text.replaceAll("\n","\n> ")+"\n\n";
      return /^(p|div|section|ul|ol|tr|figure)$/.test(tag)?"\n\n"+text+"\n\n":body;
    }
    return render(main||root).trim().replace(/\n[ \t]*\n(?:[ \t]*\n)+/g,"\n\n").slice(0,40000).replace(/[\uD800-\uDBFF]$/,"");
  }
  return {article,start,extract,jump,position,beat};
})();
