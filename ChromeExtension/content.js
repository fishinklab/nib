if (!globalThis.__nibContentLoaded) {
  globalThis.__nibContentLoaded = true;
  const pageKey = url => url?.replace(/^(https:\/\/(?:[\w-]+\.)*douyin\.com\/video\/\d+\/?(?:\?[^#]*)?)#nibtime=\d+(?:\.\d+)?$/, "$1");
  let identity;
  async function identify() {
    const {documentId,hot} = await chrome.runtime.sendMessage({identify:true});
    if (!documentId) throw Error("document_id");
    Nib.start(hot);
    if (!hot) chrome.runtime.sendMessage({ready:true}).catch(() => console.warn("落笔 ready 发送失败"));
    return documentId;
  }
  function documentIdentity() {
    return identity ??= identify().catch(() => {
      identity = undefined;
      console.warn("落笔未取得主文档标识");
      return null;
    });
  }
  chrome.runtime.onMessage.addListener((msg, sender, respond) => {
    documentIdentity().then(documentId => {
      if (msg.probe || !documentId) return respond(documentId);
      if (document.hidden) return respond({reason:"hidden"});
      if (pageKey(msg.url) !== pageKey(location.href)) return respond({reason:"url_changed"});
      if (msg.article) return respond({documentId,markdown:Nib.article()});
      let reason;
      const source = Nib.extract(msg.triggeredAtMs,location.href,code=>{reason=code; return null});
      respond({documentId,source,reason,sampledAtMs:Date.now()});
    }).catch(() => respond({reason:"extract_exception"}));
    return true;
  });
  documentIdentity();
}
