const siteBaseUrl = "https://hanime1.me";
const sourceName = "Hanime1";
const userAgent = "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36";
const watchPageCache = new Map();
const watchPageCacheMs = 120000;

function attr(node, name) {
  return node && node.attrs ? node.attrs[name] || "" : "";
}

function hasClass(node, name) {
  return attr(node, "class").split(/\s+/).includes(name);
}

function select(root, matches) {
  const found = [];
  const pending = root ? [root] : [];
  while (pending.length > 0) {
    const node = pending.pop();
    if (matches(node)) {
      found.push(node);
    }
    const children = node.children || [];
    for (let index = children.length - 1; index >= 0; index--) {
      pending.push(children[index]);
    }
  }
  return found;
}

function text(node) {
  if (!node || node.tag === "script" || node.tag === "style") {
    return "";
  }
  return (node.text || "") + (node.children || []).map(text).join("");
}

function clean(value) {
  return String(value || "").replace(/\s+/g, " ").trim();
}

function httpUrl(raw, base) {
  if (typeof raw !== "string" || raw.trim() === "" || raw.length > 8192) {
    return null;
  }
  try {
    const parsed = host.parseUrl(host.resolveUrl(base || siteBaseUrl + "/", raw.trim()));
    return (parsed.scheme === "https" || parsed.scheme === "http") && parsed.hostname && !parsed.userInfo ? parsed : null;
  } catch (error) {
    return null;
  }
}

function siteUrl(raw, base) {
  const parsed = httpUrl(raw, base);
  return parsed && parsed.scheme === "https" && (!parsed.port || parsed.port === "443") &&
    ["hanime1.me", "www.hanime1.me"].includes(parsed.hostname.toLowerCase()) ? parsed : null;
}

function queryValue(query, name) {
  for (const part of String(query || "").split("&")) {
    const separator = part.indexOf("=");
    try {
      const key = decodeURIComponent((separator < 0 ? part : part.slice(0, separator)).replace(/\+/g, " "));
      if (key === name) {
        return decodeURIComponent((separator < 0 ? "" : part.slice(separator + 1)).replace(/\+/g, " "));
      }
    } catch (error) {
      return "";
    }
  }
  return "";
}

function numericId(value) {
  return typeof value === "string" && /^[1-9][0-9]{0,19}$/.test(value);
}

function videoId(raw) {
  const parsed = siteUrl(raw);
  const id = parsed && parsed.path === "/watch" ? queryValue(parsed.query, "v") : "";
  return numericId(id) ? id : "";
}

function watchUrl(id) {
  if (!numericId(id)) {
    throw new Error("Hanime1 视频 ID 无效");
  }
  return siteBaseUrl + "/watch?v=" + id;
}

function genreValue(category) {
  if (typeof category !== "string" || !category.startsWith("genre:") || category.length > 800) {
    return "";
  }
  try {
    const genre = decodeURIComponent(category.slice(6));
    return genre.length > 0 && genre.length <= 80 && !/[\x00-\x1f\x7f]/.test(genre) &&
      "genre:" + encodeURIComponent(genre) === category ? genre : "";
  } catch (error) {
    return "";
  }
}

function validCategory(category) {
  return category === "" || genreValue(category) !== "";
}

function fetchPage(address, noCache, cacheKey) {
  let body = "";
  if (cacheKey && noCache !== true) {
    try {
      const cachedBody = host.cacheGet(cacheKey);
      if (typeof cachedBody === "string") body = cachedBody;
    } catch (error) {
      body = "";
    }
  }
  if (!body) {
    let response = null;
    let lastError = null;
    for (let attempt = 0; attempt < 2; attempt++) {
      try {
        response = host.fetchText({ url: address, referer: siteBaseUrl + "/", userAgent, noCache: noCache === true });
        lastError = null;
        break;
      } catch (error) {
        lastError = error;
      }
    }
    if (!response) {
      throw lastError || new Error("Hanime1 页面请求失败");
    }
    const requested = siteUrl(address);
    const actual = siteUrl(response.url || address);
    if (!actual || actual.path !== requested.path) {
      throw new Error("Hanime1 页面发生跳转，请在站点确认访问权限");
    }
    for (const key of ["v", "query", "genre", "page"]) {
      const expected = queryValue(requested.query, key) || (key === "page" ? "1" : "");
      const received = queryValue(actual.query, key) || (key === "page" ? "1" : "");
      if (expected !== received) {
        throw new Error("Hanime1 返回的页面与请求不一致");
      }
    }
    body = response.body || "";
    if (cacheKey && body && body.length <= 900000) {
      try {
        host.cacheSet(cacheKey, body, watchPageCacheMs);
      } catch (error) {
        // 缓存写入失败不影响本次解析
      }
    }
  }
  return host.parseHtml(body);
}

function categories(force) {
  const root = fetchPage(siteBaseUrl + "/search", force);
  const found = [];
  const seen = new Set();
  for (const anchor of select(root, (node) => node.tag === "a" &&
    (hasClass(node, "nav-desktop-items") || hasClass(node, "home-genre-tabs")))) {
    const parsed = siteUrl(attr(anchor, "href"));
    const genre = parsed && parsed.path === "/search" ? queryValue(parsed.query, "genre") : "";
    const id = "genre:" + encodeURIComponent(genre);
    if (genreValue(id) === "" || seen.has(id)) {
      continue;
    }
    seen.add(id);
    found.push({ id, name: genre });
  }
  if (found.length === 0) {
    throw new Error("Hanime1 未返回可识别的分类，请确认页面结构或访问权限");
  }
  return found;
}

function drama(id, title, cover, intro, tags) {
  return {
    id: host.dramaId(id), source: host.source, sourceId: id,
    title, name: title, cover, coverUrl: cover, intro: intro || "", desc: intro || "",
    tags: Array.isArray(tags) ? tags : [],
    channelName: sourceName, totalEpisode: 1, episodeCount: 1,
  };
}

function coverUrl(raw) {
  const parsed = httpUrl(raw);
  return parsed ? parsed.href : "";
}

function listing(page, params) {
  if (!Number.isInteger(page) || page < 1 || page > 100000) {
    throw new Error("Hanime1 页码无效");
  }
  const query = Object.assign({}, params, { page: String(page) });
  const address = siteBaseUrl + "/search?" + Object.keys(query)
    .map((key) => encodeURIComponent(key) + "=" + encodeURIComponent(query[key])).join("&");
  const root = fetchPage(address, false);
  const scope = select(root, (node) => attr(node, "id") === "home-rows-wrapper" && hasClass(node, "search-rows-wrapper"))[0];
  if (!scope) {
    throw new Error("Hanime1 未返回搜索列表，请确认页面结构或访问权限");
  }
  const items = [];
  const seen = new Set();
  const cards = select(scope, (node) => hasClass(node, "video-item-container") ||
    (node.tag === "a" && (node.children || []).some((child) => hasClass(child, "home-rows-videos-div") && hasClass(child, "search-videos"))));
  for (const card of cards) {
    const portrait = card.tag === "a";
    const anchor = portrait ? card : select(card, (node) => node.tag === "a" && hasClass(node, "video-link") && videoId(attr(node, "href")) !== "")[0];
    const id = videoId(attr(anchor, "href"));
    if (id === "" || seen.has(id)) {
      continue;
    }
    const titleNode = select(anchor, (node) => hasClass(node, portrait ? "home-rows-videos-title" : "title"))[0];
    const title = clean(text(titleNode)) || clean(attr(card, "title"));
    if (!title) {
      throw new Error("Hanime1 视频卡片缺少标题，请确认页面结构");
    }
    const image = select(anchor, (node) => node.tag === "img" && (portrait || hasClass(node, "main-thumb")))[0];
    const cover = coverUrl(attr(image, "data-src")) || coverUrl(attr(image, "data-original")) || coverUrl(attr(image, "src"));
    seen.add(id);
    items.push(drama(id, title, cover));
  }
  let hasMore = false;
  for (const anchor of select(root, (node) => node.tag === "a" && hasClass(node, "page-link"))) {
    const parsed = siteUrl(attr(anchor, "href"), address);
    if (!parsed || parsed.path !== "/search" ||
      queryValue(parsed.query, "query") !== (params.query || "") ||
      queryValue(parsed.query, "genre") !== (params.genre || "")) {
      continue;
    }
    const next = queryValue(parsed.query, "page");
    if (/^[1-9][0-9]{0,5}$/.test(next) && Number(next) > page) {
      hasMore = true;
    }
  }
  if (items.length === 0 && (hasMore || select(scope, (node) => node.tag === "a" && videoId(attr(node, "href")) !== "").length > 0)) {
    throw new Error("Hanime1 列表中存在视频或下一页，但未解析到有效卡片");
  }
  return { items, hasMore };
}

function catalogPage(page, category) {
  if (!validCategory(category)) {
    throw new Error("Hanime1 分类无效");
  }
  return listing(page, category === "" ? {} : { genre: genreValue(category) });
}

function search(page, query) {
  const keyword = clean(query);
  if (!keyword) {
    return { items: [], hasMore: false };
  }
  if (keyword.length > 200 || /[\x00-\x1f\x7f]/.test(keyword)) {
    throw new Error("Hanime1 搜索词无效");
  }
  return listing(page, { query: keyword });
}

function detailPage(id, fresh) {
  // 详情页会先拉取一次观看页（标题/封面/简介/正片），紧接着预加载播放时
  // resolveMedia 会再次解析同一个观看页。短时间内复用同一份 HTML，避免
  // 进入详情后还要重复等待「获取播放列表/播放地址」。
  const now = Date.now();
  const key = String(id);
  const cached = watchPageCache.get(key);
  let root;
  let player;
  let metadata;
  let title;
  if (fresh !== true && cached && now - cached.at < watchPageCacheMs) {
    root = cached.root;
    player = cached.player;
    metadata = cached.metadata;
    title = cached.title;
  } else {
    root = fetchPage(watchUrl(id), fresh === true, "watch:" + key);
    metadata = {};
    for (const node of select(root, (entry) => entry.tag === "meta")) {
      const keyName = attr(node, "property") || attr(node, "name");
      if (keyName.startsWith("og:") || keyName === "keywords") {
        metadata[keyName] = attr(node, "content");
      }
    }
    const ogUrl = metadata["og:url"];
    if (ogUrl && videoId(ogUrl) !== id) {
      throw new Error("Hanime1 详情与请求的视频 ID 不一致");
    }
    player = select(root, (node) => node.tag === "video" && attr(node, "id") === "player")[0] ||
      select(root, (node) => node.tag === "video")[0];
    const titleNode = select(root, (node) => attr(node, "id") === "shareBtn-title")[0];
    title = clean(text(titleNode)) || clean(metadata["og:title"]);
    if (!player || !title) {
      throw new Error("Hanime1 详情缺少播放器或标题，请在站点确认访问权限");
    }
    if (watchPageCache.size >= 12) {
      const oldest = watchPageCache.keys().next().value;
      if (oldest !== undefined) watchPageCache.delete(oldest);
    }
    watchPageCache.set(key, { at: now, root, player, metadata, title });
  }
  return { root, player, metadata, title };
}

function metadataTags(raw) {
  const found = [];
  const seen = new Set();
  for (const part of String(raw || "").split(/[,，]/)) {
    const tag = clean(part);
    if (!tag || tag.length > 40 || seen.has(tag) || found.length >= 24) {
      continue;
    }
    seen.add(tag);
    found.push(tag);
  }
  return found;
}

function detail(sourceId) {
  const page = detailPage(sourceId, true);
  const cover = coverUrl(page.metadata["og:image"]) || coverUrl(attr(page.player, "poster"));
  return {
    drama: drama(
      sourceId,
      page.title,
      cover,
      clean(page.metadata["og:description"]),
      metadataTags(page.metadata.keywords || page.metadata["og:keywords"]),
    ),
    chapters: [{
      id: host.chapterId(sourceId, "1"), source: host.source, title: "正片", currentEpisode: 1,
      videoUrl: watchUrl(sourceId), referer: siteBaseUrl + "/",
    }],
  };
}

function mediaQuality(...values) {
  for (const value of values) {
    const textValue = clean(value);
    if (/^[1-9][0-9]{1,3}$/.test(textValue)) {
      const number = Number(textValue);
      if (number >= 144 && number <= 4320) {
        return number;
      }
    }
    const match = textValue.match(/\b(4320|2160|1440|1080|720|480|360)\b/);
    if (match) {
      return Number(match[1]);
    }
  }
  return 0;
}

function resolveMedia(task) {
  const prefix = host.source + ":";
  const id = typeof task.dramaId === "string" && task.dramaId.startsWith(prefix) ? task.dramaId.slice(prefix.length) : "";
  if (!numericId(id) || !task.chapter || videoId(task.chapter.videoUrl) !== id) {
    throw new Error("Hanime1 播放任务与视频 ID 不一致，请重新获取详情");
  }
  const page = detailPage(id, false);
  const seconds = Number(page.metadata["og:video:duration"]);
  const durationMs = Number.isFinite(seconds) && seconds > 0 && seconds <= 86400 ? Math.round(seconds * 1000) : 0;
  const variants = [];
  const seen = new Set();
  const candidates = [];
  for (const source of select(page.player, (node) => node.tag === "source")) {
    candidates.push({ node: source, raw: attr(source, "src") || attr(source, "data-src") });
  }
  if (attr(page.player, "src")) {
    candidates.push({ node: page.player, raw: attr(page.player, "src") });
  }
  if (candidates.length === 0) {
    // 页面播放器结构偶有变化（脚本写入 / 懒加载）：回退为扫描页面上的 src 与 data-src。
    for (const node of select(page.root, (entry) => entry && entry.attrs && (entry.attrs.src || entry.attrs["data-src"]))) {
      candidates.push({ node, raw: attr(node, "src") || attr(node, "data-src") });
    }
  }
  if (candidates.length === 0) {
    // 最后兜底：从内联脚本文字里提取 MP4 地址。
    const scriptText = select(page.root, (entry) => entry.tag === "script").map(text).join("\n");
    const matches = scriptText.match(/https?:\/\/[^\s"'<>\\]+\.mp4(?:\?[^\s"'<>\\]*)?/gi) || [];
    for (const raw of matches.slice(0, 12)) {
      candidates.push({ node: null, raw: raw.replace(/\\\//g, "/") });
    }
  }
  for (const { node, raw } of candidates) {
    let parsed = httpUrl(raw);
    if (!parsed) continue;
    if (parsed.scheme === "http" && (!parsed.port || parsed.port === "80")) {
      parsed = httpUrl(parsed.href.replace(/^http:\/\//i, "https://"));
      if (!parsed || parsed.scheme !== "https") continue;
    }
    const type = node ? attr(node, "type").toLowerCase() : "";
    const looksMp4 = /\.mp4$/i.test(parsed.path) || type.includes("video/mp4");
    if (!(parsed.scheme === "https" || parsed.scheme === "http") || !looksMp4 || seen.has(parsed.href)) {
      continue;
    }
    const quality = mediaQuality(
      node ? attr(node, "size") : "",
      node ? attr(node, "data-quality") : "",
      node ? attr(node, "label") : "",
      parsed.href,
    );
    seen.add(parsed.href);
    variants.push({ url: parsed.href, referer: watchUrl(id), quality, durationMs });
  }
  if (variants.length === 0) {
    throw new Error("Hanime1 未返回支持的 MP4 地址，请确认访问权限或媒体域名是否变化");
  }
  variants.sort((left, right) => right.quality - left.quality);
  return Object.assign({}, variants[0], { variants });
}

module.exports = { validCategory, categories, catalogPage, search, detail, resolveMedia };
