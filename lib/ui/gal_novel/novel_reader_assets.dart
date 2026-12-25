/// EPUB 阅读页注入的 CSS / JS。全部离线运行，不依赖外部 CDN。
const String kNovelReaderCss = r'''
:root {
  --reader-bg: #CCE8CF;
  --reader-fg: #203126;
  --reader-font-size: 19px;
  --reader-line-height: 1.85;
  --translation-color: #2B6CB0;
  --translation-font: inherit;
  --reader-safe-top: 0px;
  --reader-safe-left: 0px;
  --reader-safe-right: 0px;
}
* { box-sizing: border-box; }
html, body {
  margin: 0;
  padding: 0;
  background: var(--reader-bg);
  color: var(--reader-fg);
  font-family: "Noto Serif CJK SC", "Source Han Serif SC", "Songti SC",
    "STSong", "Microsoft YaHei", "PingFang SC", serif;
  font-size: var(--reader-font-size);
  line-height: var(--reader-line-height);
  -webkit-text-size-adjust: 100%;
  word-break: break-word;
}
body {
  padding: calc(16px + var(--reader-safe-top, 0px))
    calc(20px + var(--reader-safe-right, 0px))
    150px
    calc(20px + var(--reader-safe-left, 0px));
  min-height: 100vh;
}
#epub-root {
  max-width: 860px;
  margin: 0 auto;
}
#epub-root .epub-chapter {
  display: block;
}
#epub-root p, #epub-root div, #epub-root li, #epub-root blockquote {
  margin: 0 0 0.72em;
}
#epub-root h1, #epub-root h2, #epub-root h3,
#epub-root h4, #epub-root h5, #epub-root h6 {
  line-height: 1.35;
  margin: 1.1em 0 0.6em;
}
#epub-root img, #epub-root svg, #epub-root image {
  max-width: 100%;
  height: auto;
  display: block;
  margin: 18px auto;
}
#epub-root table { max-width: 100%; }
#epub-root pre, #epub-root code { white-space: pre-wrap; }
#epub-root a { color: inherit; }

.epub-translation {
  display: block;
  margin: 2px 0 0.78em;
  padding: 2px 0 2px 10px;
  border-left: 2px solid var(--translation-color);
  color: var(--translation-color);
  font-family: var(--translation-font, inherit);
  opacity: 0.94;
  font-size: 0.92em;
  line-height: 1.65;
  white-space: pre-wrap;
  cursor: default;
  -webkit-user-select: text;
  user-select: text;
}
.epub-translation.is-error {
  opacity: 0.78;
  cursor: pointer;
  text-decoration: underline dotted;
}

.epub-ann-mark { cursor: pointer; }
.epub-ann-highlight {
  background: rgba(255, 224, 66, 0.58);
  color: inherit;
  padding: 0 1px;
  border-radius: 2px;
}
.epub-ann-underline {
  text-decoration: underline;
  text-decoration-color: #e53935;
  text-decoration-thickness: 2px;
  text-underline-offset: 3px;
}
.epub-ann-note {
  background: rgba(255, 193, 7, 0.36);
  border-bottom: 2px dashed #e65100;
}
.epub-ann-summary {
  background: rgba(76, 175, 80, 0.35);
  border-bottom: 2px solid #2e7d32;
}

/* 上一张图片固定在屏幕上方 1/4 区域 */
#sticky-prev {
  position: fixed;
  left: var(--reader-safe-left, 0px);
  right: var(--reader-safe-right, 0px);
  top: var(--reader-safe-top, 0px);
  height: 25vh;
  z-index: 60;
  display: flex;
  align-items: center;
  justify-content: center;
  padding: 6px 14px;
  background: var(--reader-bg);
  box-shadow: 0 8px 22px rgba(0, 0, 0, 0.16);
  transform: translateY(-102%);
  opacity: 0;
  transition: transform 0.24s cubic-bezier(0.22, 0.61, 0.36, 1), opacity 0.18s ease;
  pointer-events: none;
}
#sticky-prev.visible {
  transform: translateY(0);
  opacity: 1;
}
#sticky-prev #sticky-prev-toggle {
  position: absolute;
  top: 8px;
  right: 12px;
  z-index: 2;
  display: inline-flex;
  align-items: center;
  justify-content: center;
  gap: 4px;
  height: 32px;
  min-width: 0;
  margin: 0;
  padding: 0 10px;
  border: 1px solid rgba(15, 23, 42, 0.16);
  border-radius: 999px;
  background: rgba(255, 255, 255, 0.94);
  color: #1f2937;
  font-family: -apple-system, BlinkMacSystemFont, "PingFang SC", "Microsoft YaHei", sans-serif;
  font-size: 12px;
  font-weight: 600;
  line-height: 1;
  letter-spacing: normal;
  text-transform: none;
  box-shadow: 0 2px 8px rgba(0, 0, 0, 0.18);
  -webkit-appearance: none;
  appearance: none;
  -webkit-tap-highlight-color: transparent;
  touch-action: manipulation;
  cursor: pointer;
  pointer-events: auto;
}
#sticky-prev:not(.visible) #sticky-prev-toggle { pointer-events: none; }
#sticky-prev #sticky-prev-toggle svg {
  display: block;
  width: 13px;
  height: 13px;
  transition: transform 0.18s ease;
  transform: rotate(180deg);
}
#sticky-prev.collapsed {
  left: auto;
  right: calc(10px + var(--reader-safe-right, 0px));
  top: calc(8px + var(--reader-safe-top, 0px));
  width: auto;
  height: auto;
  padding: 0;
  background: transparent;
  box-shadow: none;
  transform: translateY(-16px);
}
#sticky-prev.collapsed.visible {
  transform: translateY(0);
  opacity: 1;
}
#sticky-prev.collapsed #sticky-prev-img,
#sticky-prev.collapsed #sticky-prev-stack { display: none; }
#sticky-prev.collapsed #sticky-prev-toggle {
  position: static;
  height: 34px;
  padding: 0 11px;
  background: rgba(255, 255, 255, 0.96);
}
#sticky-prev.collapsed #sticky-prev-toggle svg { transform: rotate(0deg); }
#sticky-prev #sticky-prev-img {
  display: block;
  max-width: 100%;
  max-height: calc(25vh - 12px);
  width: auto;
  height: auto;
  object-fit: contain;
  border-radius: 4px;
}
/* 同一场景由背景 + 立绘 / SVG 多图层组成时，在悬浮区按原位置叠放 */
#sticky-prev #sticky-prev-stack {
  display: none;
  position: relative;
  flex: 0 0 auto;
  overflow: hidden;
  border-radius: 4px;
}
#sticky-prev.is-stack #sticky-prev-img { display: none; }
#sticky-prev.is-stack #sticky-prev-stack { display: block; }
#sticky-prev #sticky-prev-stack img {
  position: absolute;
  display: block;
  margin: 0;
  padding: 0;
  max-width: none;
  max-height: none;
  width: auto;
  height: auto;
  border-radius: 0;
}

/* EPUB 内嵌音频：手动播放卡片（适配手机点按） */
.epub-audio-card {
  display: flex;
  align-items: center;
  gap: 10px;
  width: 100%;
  max-width: 560px;
  margin: 12px auto;
  padding: 8px 10px;
  border-radius: 12px;
  background: rgba(128, 128, 128, 0.14);
  border: 1px solid rgba(128, 128, 128, 0.24);
  box-shadow: 0 2px 8px rgba(0, 0, 0, 0.06);
  color: var(--reader-fg);
  text-align: left;
  vertical-align: middle;
  box-sizing: border-box;
  -webkit-tap-highlight-color: transparent;
  user-select: none;
  -webkit-user-select: none;
}
.epub-audio-card.is-error {
  border-color: rgba(214, 72, 68, 0.58);
}
.epub-audio-play {
  flex: 0 0 auto;
  width: 32px;
  height: 32px;
  border-radius: 50%;
  border: 0;
  padding: 0;
  margin: 0;
  display: flex;
  align-items: center;
  justify-content: center;
  background: linear-gradient(135deg, #45b886, #2c8a60);
  color: #fff;
  box-shadow: 0 2px 6px rgba(44, 138, 96, 0.24);
  cursor: pointer;
  font-family: inherit;
  transition: transform 0.12s ease;
}
.epub-audio-play:active { transform: scale(0.94); }
.epub-audio-icon-play {
  display: block;
  width: 0;
  height: 0;
  border-style: solid;
  border-width: 6px 0 6px 9px;
  border-color: transparent transparent transparent #fff;
  margin-left: 2px;
}
.epub-audio-icon-pause {
  display: none;
  width: 9px;
  height: 12px;
  border-left: 3px solid #fff;
  border-right: 3px solid #fff;
  box-sizing: border-box;
}
.epub-audio-spinner {
  display: none;
  width: 14px;
  height: 14px;
  box-sizing: border-box;
  border: 2px solid rgba(255, 255, 255, 0.38);
  border-top-color: #fff;
  border-radius: 50%;
  animation: epub-audio-spin 0.8s linear infinite;
}
@keyframes epub-audio-spin {
  to { transform: rotate(360deg); }
}
.epub-audio-card[data-state="playing"] .epub-audio-icon-play { display: none; }
.epub-audio-card[data-state="playing"] .epub-audio-icon-pause { display: block; }
.epub-audio-card[data-state="loading"] .epub-audio-icon-play { display: none; }
.epub-audio-card[data-state="loading"] .epub-audio-spinner { display: block; }
.epub-audio-body {
  flex: 1 1 auto;
  min-width: 0;
  display: block;
}
.epub-audio-top {
  display: flex;
  align-items: center;
  gap: 8px;
  min-width: 0;
}
.epub-audio-badge {
  flex: 0 0 auto;
  padding: 2px 7px;
  border-radius: 999px;
  background: rgba(59, 167, 118, 0.18);
  color: #2c8a60;
  font-size: 11px;
  font-weight: 700;
  line-height: 1.5;
  white-space: nowrap;
}
.epub-audio-name {
  flex: 1 1 auto;
  min-width: 0;
  overflow: hidden;
  text-overflow: ellipsis;
  white-space: nowrap;
  font-size: 0.88em;
  font-weight: 600;
  line-height: 1.4;
}
.epub-audio-progress {
  display: block;
  position: relative;
  height: 28px;
  margin: 0;
  cursor: pointer;
  touch-action: manipulation;
}
.epub-audio-rail {
  display: block;
  position: absolute;
  left: 0;
  right: 0;
  top: 11px;
  height: 6px;
  border-radius: 999px;
  background: rgba(128, 128, 128, 0.28);
}
.epub-audio-fill {
  display: block;
  position: absolute;
  left: 0;
  top: 0;
  bottom: 0;
  width: 0%;
  border-radius: 999px;
  background: linear-gradient(90deg, #45b886, #2c8a60);
}
.epub-audio-thumb {
  display: block;
  position: absolute;
  top: 50%;
  left: 0%;
  width: 14px;
  height: 14px;
  margin-left: -7px;
  margin-top: -7px;
  border-radius: 50%;
  background: #fff;
  border: 2px solid #2f9569;
  box-sizing: border-box;
  box-shadow: 0 1px 4px rgba(0, 0, 0, 0.22);
  opacity: 0;
  transition: opacity 0.15s ease;
}
.epub-audio-card[data-state="playing"] .epub-audio-thumb,
.epub-audio-card[data-state="paused"] .epub-audio-thumb,
.epub-audio-card[data-state="completed"] .epub-audio-thumb { opacity: 1; }
.epub-audio-meta {
  display: flex;
  align-items: center;
  justify-content: space-between;
  gap: 8px;
  min-height: 16px;
  font-size: 11.5px;
  line-height: 1.35;
  opacity: 0.72;
}
.epub-audio-meta .epub-audio-state {
  min-width: 0;
  overflow: hidden;
  text-overflow: ellipsis;
  white-space: nowrap;
}
.epub-audio-time {
  flex: 0 0 auto;
  font-variant-numeric: tabular-nums;
  white-space: nowrap;
}
.epub-audio-card.is-error .epub-audio-state { color: #c0392b; opacity: 1; }
@media (max-width: 420px) {
  .epub-audio-card { gap: 8px; padding: 8px 9px; }
  .epub-audio-play { width: 30px; height: 30px; }
}
''';

/// 注入在 EPUB 原书 CSS 之后：原书字体族 / @font-face 保留生效，
/// 字号与行距始终由阅读器设置控制（原书固定行高与绝对字号已预先剔除）。
const String kNovelReaderOverrideCss = r'''
#epub-root {
  font-size: var(--reader-font-size);
}
#epub-root, #epub-root * {
  line-height: var(--reader-line-height) !important;
}
''';

const String kNovelReaderJs = r'''
(function () {
  var readySent = false;
  var stickyEl = document.getElementById('sticky-prev');
  var stickyImg = document.getElementById('sticky-prev-img');
  var stickyStack = document.getElementById('sticky-prev-stack');
  var stickyToggle = document.getElementById('sticky-prev-toggle');
  var stickyToggleLabel = document.getElementById('sticky-prev-toggle-label');
  var stickyCollapsed = false;
  var pinnedGroup = null;
  var stickyGroups = null;
  var stickyDirty = true;
  var stickyRefreshTimer = null;
  var translationEnabled = false;
  var translationGeneration = 0;
  var translationInFlight = 0;
  var translationMaxConcurrent = 10;
  var translationPrefetchMaxConcurrent = 2;
  var translationPrefetchPages = 2;
  var translationPumpTimer = null;
  var translationSeq = 0;
  var translationBlocks = [];
  var translationPending = {};
  var translationFailed = {};
  var translationVisibleEls = {};
  var translationPlaceholders = {};
  var translationObserver = null;
  var translationScanTimer = null;
  var translationScanTimerAt = 0;
  var translationLastScanAt = 0;
  var translationResizeTimer = null;
  var translationProvider = 'readest_yandex';
  var translationSourceLang = '';
  var translationTargetLang = 'zh-cn';
  var translationContextStart = -1;
  var translationContextEnd = -1;
  var translationDirectMaxConcurrent = 4;
  var translationDirectActive = 0;
  var translationDirectQueue = [];
  var translationMemoryCache = {};
  var translationCacheDirty = {};
  var translationCacheTimer = null;
  var translationCachePrefix = 'epub_translation_v2:';
  var selectionTimer = null;
  var progressTimer = null;
  var activeAudioKey = null;
  var audioEl = null;
  var audioSpeed = 1;
  var audioLoadingTimer = null;

  function call(handler) {
    try {
      if (window.flutter_inappwebview && window.flutter_inappwebview.callHandler) {
        // 必须把额外参数原样透传给 Flutter；此前只转发第一个参数，
        // 导致翻译请求丢失原文（Yandex / Azure 永远收不到待翻译文本）。
        var extra = Array.prototype.slice.call(arguments, 1);
        return window.flutter_inappwebview.callHandler.apply(
          window.flutter_inappwebview,
          [handler].concat(extra)
        );
      }
    } catch (e) {}
    return Promise.resolve(null);
  }

  function isBlockTag(el) {
    if (!el || !el.tagName) return false;
    return ['P','DIV','LI','BLOCKQUOTE','H1','H2','H3','H4','H5','H6','SECTION','ARTICLE','PRE','TD','TH'].indexOf(el.tagName) >= 0;
  }

  function hasBlockChild(el) {
    for (var i = 0; i < el.children.length; i++) {
      if (isBlockTag(el.children[i])) return true;
    }
    return false;
  }

  function textWithoutAudio(el) {
    if (!el.querySelector('.epub-audio-card, .epub-translation')) {
      return (el.textContent || '').trim();
    }
    var clone = el.cloneNode(true);
    clone.querySelectorAll('.epub-audio-card, .epub-translation').forEach(function (card) {
      card.remove();
    });
    return (clone.textContent || '').trim();
  }

  function setupBlocks() {
    var root = document.getElementById('epub-root');
    if (!root) return;
    var all = root.querySelectorAll('p, li, blockquote, h1, h2, h3, h4, h5, h6, div');
    var pid = 0;
    var list = [];
    all.forEach(function (el) {
      if (el.closest('#sticky-prev')) return;
      if (el.closest('.epub-audio-card')) return;
      if (el.classList.contains('epub-translation')) return;
      if (el.classList.contains('epub-chapter')) return;
      if (hasBlockChild(el)) return;
      var text = textWithoutAudio(el);
      if (!text) return;
      el.setAttribute('data-epub-pid', String(pid++));
      list.push(el);
    });
    translationBlocks = list;
    root.querySelectorAll('script').forEach(function (s) { s.remove(); });
    bindAudioCards();
  }

  function findAudioCard(key) {
    if (!key) return null;
    var cards = document.querySelectorAll('.epub-audio-card');
    for (var i = 0; i < cards.length; i++) {
      if (cards[i].getAttribute('data-audio-key') === key) return cards[i];
    }
    return null;
  }

  function formatAudioTime(seconds) {
    var total = Number(seconds);
    if (!isFinite(total) || total < 0) total = 0;
    total = Math.floor(total);
    var m = Math.floor(total / 60);
    var s = total % 60;
    return m + ':' + (s < 10 ? '0' : '') + s;
  }

  function setAudioCardState(card, state, posMs, durMs, message) {
    if (!card) return;
    var st = state || 'paused';
    var duration = Number(durMs) || Number(card.getAttribute('data-duration') || 0);
    if (duration < 0) duration = 0;
    if (duration > 0) card.setAttribute('data-duration', String(duration));
    var position = Number(posMs) || 0;
    if (position < 0) position = 0;
    if (st === 'completed' && duration > 0) position = duration;
    if (duration > 0 && position > duration) position = duration;
    var ratio = duration > 0 ? Math.max(0, Math.min(1, position / duration)) : 0;
    card.setAttribute('data-state', st);
    card.classList.toggle('is-error', st === 'error');
    var fill = card.querySelector('.epub-audio-fill');
    var thumb = card.querySelector('.epub-audio-thumb');
    var stateEl = card.querySelector('.epub-audio-state');
    var timeEl = card.querySelector('.epub-audio-time');
    if (fill) fill.style.width = (ratio * 100).toFixed(2) + '%';
    if (thumb) thumb.style.left = (ratio * 100).toFixed(2) + '%';
    if (timeEl) {
      timeEl.textContent = duration > 0
        ? formatAudioTime(position / 1000) + ' / ' + formatAudioTime(duration / 1000)
        : '';
    }
    var label = '点击播放';
    if (st === 'loading') label = '正在准备音频…';
    else if (st === 'playing') label = '正在播放 · 点按暂停';
    else if (st === 'paused') label = position > 0 ? '已暂停 · 点按继续' : '点击播放';
    else if (st === 'completed') label = '播放完成 · 点按重播';
    else if (st === 'error') label = message || '播放失败，请重试';
    if (stateEl) stateEl.textContent = label;
    var btn = card.querySelector('.epub-audio-play');
    if (btn) btn.setAttribute('aria-label', st === 'playing' ? '暂停语音' : '播放语音');
  }

  function resetOtherAudioCards(exceptKey) {
    document.querySelectorAll('.epub-audio-card').forEach(function (other) {
      if (other.getAttribute('data-audio-key') === exceptKey) return;
      setAudioCardState(other, 'paused', 0, Number(other.getAttribute('data-duration') || 0), '');
    });
  }

  function clearAudioLoadingTimer() {
    if (audioLoadingTimer) {
      clearTimeout(audioLoadingTimer);
      audioLoadingTimer = null;
    }
  }

  function stopCurrentAudio(resetCard) {
    clearAudioLoadingTimer();
    if (audioEl) {
      var old = audioEl;
      audioEl = null;
      try { old.pause(); } catch (e) {}
      try { old.removeAttribute('src'); old.load(); } catch (e) {}
    }
    if (resetCard && activeAudioKey) {
      var oldCard = findAudioCard(activeAudioKey);
      if (oldCard) {
        setAudioCardState(oldCard, 'paused', 0, Number(oldCard.getAttribute('data-duration') || 0), '');
      }
    }
    activeAudioKey = null;
  }

  window.readerSetAudioSpeed = function (speed) {
    var value = Number(speed);
    if (!isFinite(value) || value <= 0) value = 1;
    audioSpeed = value;
    if (audioEl) {
      try { audioEl.defaultPlaybackRate = value; } catch (e) {}
      try { audioEl.playbackRate = value; } catch (e) {}
    }
  };

  window.readerAudioReset = function () {
    stopCurrentAudio(false);
    document.querySelectorAll('.epub-audio-card').forEach(function (card) {
      setAudioCardState(card, 'paused', 0, Number(card.getAttribute('data-duration') || 0), '');
    });
  };

  function audioDurationMs(el) {
    var d = el && el.duration;
    return (typeof d === 'number' && isFinite(d) && d > 0) ? Math.round(d * 1000) : 0;
  }

  function syncAudioCard(card, el) {
    var st = card.getAttribute('data-state') || 'paused';
    if (st === 'loading') return;
    if (st === 'error') return;
    var state = st;
    if (el.ended) state = 'completed';
    else if (!el.paused) state = 'playing';
    else if (st === 'playing') state = 'paused';
    var dur = audioDurationMs(el);
    if (dur > 0) card.setAttribute('data-duration', String(dur));
    setAudioCardState(
      card,
      state,
      Math.round((el.currentTime || 0) * 1000),
      dur,
      ''
    );
  }

  function playAudioElement(card, el) {
    try {
      var promise = el.play();
      if (promise && promise.catch) {
        promise.catch(function (err) {
          if (audioEl !== el) return;
          clearAudioLoadingTimer();
          var msg = '音频加载失败';
          if (err && err.name === 'NotAllowedError') msg = '请再点按一次播放';
          else if (err && err.name === 'NotSupportedError') msg = '当前设备不支持该音频格式';
          setAudioCardState(card, 'error', 0, audioDurationMs(el), msg);
        });
      }
    } catch (e) {
      if (audioEl !== el) return;
      clearAudioLoadingTimer();
      setAudioCardState(card, 'error', 0, 0, '音频加载失败，点按重试');
    }
  }

  function startAudioCard(card, key, src, loop) {
    stopCurrentAudio(true);
    resetOtherAudioCards(key);
    activeAudioKey = key;
    clearAudioLoadingTimer();
    setAudioCardState(card, 'loading', 0, Number(card.getAttribute('data-duration') || 0), '');
    try {
      var el = new Audio();
      audioEl = el;
      el.preload = 'auto';
      el.loop = loop;
      el.defaultPlaybackRate = audioSpeed;
      el.playbackRate = audioSpeed;
      if ('preservesPitch' in el) el.preservesPitch = true;
      if ('webkitPreservesPitch' in el) el.webkitPreservesPitch = true;
      el.addEventListener('loadedmetadata', function () {
        if (audioEl !== el) return;
        var dur = audioDurationMs(el);
        if (dur > 0) card.setAttribute('data-duration', String(dur));
        syncAudioCard(card, el);
      });
      el.addEventListener('durationchange', function () {
        if (audioEl !== el) return;
        var dur = audioDurationMs(el);
        if (dur > 0) card.setAttribute('data-duration', String(dur));
      });
      el.addEventListener('timeupdate', function () {
        if (audioEl !== el) return;
        syncAudioCard(card, el);
      });
      el.addEventListener('playing', function () {
        if (audioEl !== el) return;
        clearAudioLoadingTimer();
        var dur = audioDurationMs(el);
        if (dur > 0) card.setAttribute('data-duration', String(dur));
        setAudioCardState(card, 'playing', Math.round((el.currentTime || 0) * 1000), dur, '');
      });
      el.addEventListener('pause', function () {
        if (audioEl !== el || el.ended) return;
        var dur = audioDurationMs(el);
        setAudioCardState(card, 'paused', Math.round((el.currentTime || 0) * 1000), dur, '');
      });
      el.addEventListener('ended', function () {
        if (audioEl !== el) return;
        var dur = audioDurationMs(el);
        setAudioCardState(card, 'completed', dur, dur, '');
      });
      el.addEventListener('error', function () {
        if (audioEl !== el) return;
        clearAudioLoadingTimer();
        var code = el.error ? el.error.code : 0;
        var msg = code === 4 ? '当前设备不支持该音频格式' : '音频加载失败，点按重试';
        setAudioCardState(card, 'error', 0, Number(card.getAttribute('data-duration') || 0), msg);
      });
      el.src = src;
      el.load();
      audioLoadingTimer = setTimeout(function () {
        if (audioEl !== el) return;
        if ((card.getAttribute('data-state') || '') === 'loading') {
          setAudioCardState(card, 'error', 0, 0, '音频加载超时，点按重试');
        }
      }, 12000);
      // 必须在用户点按的同一个事件循环里调用 play()，满足移动端 WebView 的播放手势限制。
      playAudioElement(card, el);
    } catch (e) {
      clearAudioLoadingTimer();
      setAudioCardState(card, 'error', 0, 0, '无法播放音频');
    }
  }

  function toggleAudioCard(card) {
    var key = card.getAttribute('data-audio-key');
    var src = card.getAttribute('data-audio-src');
    var loop = card.getAttribute('data-audio-loop') === '1';
    if (!key || !src) return;
    var state = card.getAttribute('data-state') || 'paused';
    if (activeAudioKey === key && audioEl) {
      var el = audioEl;
      if (state === 'loading') {
        // 加载中再次点按视为取消，避免卡在加载状态。
        stopCurrentAudio(true);
        return;
      }
      if (state === 'error') {
        setAudioCardState(card, 'loading', 0, Number(card.getAttribute('data-duration') || 0), '');
        try { el.load(); } catch (e) {}
        playAudioElement(card, el);
        return;
      }
      if (!el.paused && !el.ended) {
        try { el.pause(); } catch (e) {}
        return;
      }
      if (el.ended || state === 'completed') {
        try { el.currentTime = 0; } catch (e) {}
        setAudioCardState(card, 'loading', 0, Number(card.getAttribute('data-duration') || 0), '');
      }
      try { el.playbackRate = audioSpeed; } catch (e) {}
      playAudioElement(card, el);
      return;
    }
    startAudioCard(card, key, src, loop);
  }

  function seekAudioCard(card, clientX) {
    var key = card.getAttribute('data-audio-key');
    if (!key || activeAudioKey !== key || !audioEl) return;
    var progress = card.querySelector('.epub-audio-progress');
    if (!progress) return;
    var rect = progress.getBoundingClientRect();
    if (rect.width <= 0) return;
    var ratio = Math.max(0, Math.min(1, (clientX - rect.left) / rect.width));
    var dur = audioDurationMs(audioEl);
    if (dur > 0) {
      try { audioEl.currentTime = (dur / 1000) * ratio; } catch (e) {}
      var state = card.getAttribute('data-state') || 'paused';
      if (state === 'completed' && ratio < 1) state = audioEl.paused ? 'paused' : 'playing';
      setAudioCardState(card, state, Math.round(dur * ratio), dur, '');
    }
  }

  function bindAudioCards() {
    document.querySelectorAll('.epub-audio-card').forEach(function (card) {
      if (card.getAttribute('data-audio-bound') === '1') return;
      card.setAttribute('data-audio-bound', '1');
      card.addEventListener('click', function (ev) {
        ev.stopPropagation();
      });
      var btn = card.querySelector('.epub-audio-play');
      if (btn) {
        btn.addEventListener('click', function (ev) {
          ev.preventDefault();
          ev.stopPropagation();
          toggleAudioCard(card);
        });
      }
      var progress = card.querySelector('.epub-audio-progress');
      if (progress) {
        progress.addEventListener('click', function (ev) {
          ev.preventDefault();
          ev.stopPropagation();
          seekAudioCard(card, ev.clientX);
        });
      }
    });
  }

  function getSelectionPayload() {
    var sel = window.getSelection();
    if (!sel || sel.rangeCount === 0) return null;
    var text = sel.toString();
    if (!text || !text.trim()) return null;
    var range = sel.getRangeAt(0);
    var node = range.startContainer;
    var el = node.nodeType === 3 ? node.parentElement : node;
    var block = el ? el.closest('[data-epub-pid]') : null;
    if (!block) return null;
    var endNode = range.endContainer;
    var endEl = endNode && endNode.nodeType === 3 ? endNode.parentElement : endNode;
    var endBlock = endEl && endEl.closest ? endEl.closest('[data-epub-pid]') : null;
    if (!endBlock || endBlock !== block) return null;
    var pre = document.createRange();
    pre.selectNodeContents(block);
    try {
      pre.setEnd(range.startContainer, range.startOffset);
    } catch (e) {
      return null;
    }
    var start = pre.toString().length;
    var end = start + text.length;
    return {
      text: text,
      pid: parseInt(block.getAttribute('data-epub-pid'), 10),
      start: start,
      end: end
    };
  }

  function scheduleSelectionCheck() {
    if (selectionTimer) clearTimeout(selectionTimer);
    selectionTimer = setTimeout(function () {
      selectionTimer = null;
      var payload = getSelectionPayload();
      if (payload) {
        call('onSelection', payload);
      }
    }, 260);
  }

  document.addEventListener('mouseup', function () {
    scheduleSelectionCheck();
  });
  document.addEventListener('touchend', function () {
    scheduleSelectionCheck();
  });

  document.addEventListener('click', function (e) {
    if (e.target && e.target.closest && e.target.closest('.epub-audio-card')) return;
    var ann = e.target && e.target.closest ? e.target.closest('[data-annotation-id]') : null;
    if (ann) {
      e.stopPropagation();
      e.preventDefault();
      call('openAnnotation', ann.getAttribute('data-annotation-id'));
      return;
    }
    var sel = window.getSelection();
    if (sel && sel.toString().trim().length > 0) return;
    call('toggleChrome', null);
  });

  function wrapAnnotation(ann) {
    var block = document.querySelector('[data-epub-pid="' + ann.pid + '"]');
    if (!block) return;
    var total = (block.textContent || '').length;
    if (ann.start < 0 || ann.end > total || ann.end <= ann.start) return;
    var walker = document.createTreeWalker(block, NodeFilter.SHOW_TEXT, null);
    var nodes = [];
    var pos = 0;
    var n;
    while ((n = walker.nextNode())) {
      var len = n.nodeValue ? n.nodeValue.length : 0;
      if (len > 0) {
        nodes.push({ node: n, start: pos, end: pos + len });
        pos += len;
      }
    }
    for (var i = 0; i < nodes.length; i++) {
      var item = nodes[i];
      var s = Math.max(ann.start, item.start);
      var e = Math.min(ann.end, item.end);
      if (e <= s) continue;
      var target = item.node;
      var localStart = s - item.start;
      var localEnd = e - item.start;
      try {
        if (localEnd < target.nodeValue.length) target.splitText(localEnd);
        if (localStart > 0) target = target.splitText(localStart);
        var span = document.createElement('span');
        span.className = 'epub-ann-mark epub-ann-' + ann.type;
        span.setAttribute('data-annotation-id', ann.id);
        span.textContent = target.nodeValue;
        target.parentNode.replaceChild(span, target);
      } catch (err) {}
    }
  }

  window.readerSetAnnotations = function (list) {
    var root = document.getElementById('epub-root');
    if (!root) return;
    root.querySelectorAll('.epub-ann-mark').forEach(function (el) {
      var parent = el.parentNode;
      while (el.firstChild) parent.insertBefore(el.firstChild, el);
      parent.removeChild(el);
    });
    root.normalize();
    (list || []).forEach(wrapAnnotation);
  };

  function shouldTranslate(text) {
    if (!text) return false;
    var kana = (text.match(/[\u3040-\u30ff\u31f0-\u31ff]/g) || []).length;
    var han = (text.match(/[\u3400-\u9fff]/g) || []).length;
    var latin = (text.match(/[A-Za-z]/g) || []).length;
    // 有假名 → 日语，需要翻译
    if (kana > 0) return true;
    if (han > 0) {
      // 没有假名且包含汉字：只要不是英文占绝对多数，就视为已经翻译好的中文行，跳过
      if (latin > han * 2) return true;
      return false;
    }
    // 纯英文/拉丁文 → 需要翻译
    if (latin > 0) return true;
    return false;
  }

  function insertTranslationHolder(el, holder) {
    if (!el || !el.parentNode) return;
    var tag = el.tagName;
    if (tag === 'LI' || tag === 'TD' || tag === 'TH') {
      el.appendChild(holder);
    } else {
      el.parentNode.insertBefore(holder, el.nextSibling);
    }
  }

  function isTranslationCandidateVisible(el, topLimit, bottomLimit) {
    var rect = el.getBoundingClientRect();
    if (rect.width <= 0 && rect.height <= 0) return false;
    return rect.bottom >= topLimit && rect.top <= bottomLimit;
  }

  function isBlockInViewport(el) {
    if (!el || !el.getBoundingClientRect) return false;
    var rect = el.getBoundingClientRect();
    if (rect.width <= 0 && rect.height <= 0) return false;
    var vh = window.innerHeight || document.documentElement.clientHeight || 800;
    return rect.bottom > 0 && rect.top < vh;
  }

  function removeTranslationHolder(holder) {
    if (holder && holder.parentNode) holder.parentNode.removeChild(holder);
  }

  function removeTranslationPlaceholder(pid) {
    if (!pid) return;
    var entry = translationPlaceholders[pid];
    if (!entry) return;
    delete translationPlaceholders[pid];
    if (entry.holder && entry.holder.parentNode) {
      entry.holder.parentNode.removeChild(entry.holder);
    }
  }

  function clearPlaceholderForEl(el) {
    if (!el) return;
    removeTranslationPlaceholder(el.getAttribute('data-epub-pid') || '');
  }

  function clearTranslationPlaceholders() {
    Object.keys(translationPlaceholders).forEach(function (pid) {
      removeTranslationPlaceholder(pid);
    });
    translationPlaceholders = {};
  }

  function adoptTranslationPlaceholder(el) {
    if (!el) return null;
    var pid = el.getAttribute('data-epub-pid') || '';
    if (!pid) return null;
    var entry = translationPlaceholders[pid];
    if (!entry || entry.el !== el) return null;
    delete translationPlaceholders[pid];
    var holder = entry.holder;
    if (holder) {
      holder.removeAttribute('data-translation-placeholder');
      holder.classList.remove('is-error');
      holder.removeAttribute('role');
      holder.onclick = null;
    }
    return holder;
  }

  function ensureTranslationPlaceholder(el) {
    if (!el || !el.isConnected || !el.parentNode) return;
    if (el.getAttribute('data-translation-done') === '1' ||
        el.getAttribute('data-translating') === '1' ||
        el.getAttribute('data-translation-skip') === '1' ||
        el.getAttribute('data-translation-error') === '1') {
      clearPlaceholderForEl(el);
      return;
    }
    var pid = el.getAttribute('data-epub-pid') || '';
    if (!pid) return;
    var entry = translationPlaceholders[pid];
    if (entry && entry.el === el && entry.holder && entry.holder.parentNode) {
      return;
    }
    removeTranslationPlaceholder(pid);
    var holder = createTranslationHolder(el, '翻译中…', false);
    holder.setAttribute('data-translation-placeholder', '1');
    translationPlaceholders[pid] = { el: el, holder: holder };
  }

  function pruneTranslationPlaceholders() {
    Object.keys(translationPlaceholders).forEach(function (pid) {
      var entry = translationPlaceholders[pid];
      if (!entry || !entry.el || !entry.el.isConnected ||
          !entry.holder || !entry.holder.parentNode ||
          !isBlockInViewport(entry.el) ||
          entry.el.getAttribute('data-translating') === '1' ||
          entry.el.getAttribute('data-translation-done') === '1' ||
          entry.el.getAttribute('data-translation-skip') === '1' ||
          entry.el.getAttribute('data-translation-error') === '1') {
        removeTranslationPlaceholder(pid);
      }
    });
  }

  function createTranslationHolder(el, text, isError) {
    var holder = document.createElement('div');
    holder.className = 'epub-translation' + (isError ? ' is-error' : '');
    holder.setAttribute('data-translation-for', el.getAttribute('data-epub-pid') || '');
    holder.textContent = text;
    if (isError) holder.setAttribute('role', 'button');
    insertTranslationHolder(el, holder);
    return holder;
  }

  function attachRequestHolder(req, text, isError) {
    if (!req || !req.el) return null;
    if (!req.holder || !req.holder.parentNode) {
      if (req.holder) removeTranslationHolder(req.holder);
      req.holder = createTranslationHolder(req.el, text, isError);
    } else {
      req.holder.textContent = text;
      if (isError) {
        req.holder.classList.add('is-error');
        req.holder.setAttribute('role', 'button');
      } else {
        req.holder.classList.remove('is-error');
        req.holder.removeAttribute('role');
      }
    }
    if (isError) {
      req.holder.onclick = function (ev) {
        ev.preventDefault();
        ev.stopPropagation();
        retryTranslatedBlock(req.el);
      };
    } else {
      req.holder.onclick = null;
    }
    return req.holder;
  }

  function showBlockError(el, message) {
    if (!el) return;
    var pid = el.getAttribute('data-epub-pid') || '';
    var msg = message || '翻译失败 · 点按重试';
    var existing = translationFailed[pid];
    if (existing && existing.el === el) {
      existing.message = msg;
      if (existing.holder && existing.holder.parentNode) {
        existing.holder.textContent = msg;
        return;
      }
    }
    var holder = createTranslationHolder(el, msg, true);
    holder.onclick = function (ev) {
      ev.preventDefault();
      ev.stopPropagation();
      retryTranslatedBlock(el);
    };
    translationFailed[pid] = { el: el, holder: holder, message: msg };
  }

  function clearBlockError(el) {
    if (!el) return;
    var pid = el.getAttribute('data-epub-pid') || '';
    var info = translationFailed[pid];
    if (info) {
      removeTranslationHolder(info.holder);
      delete translationFailed[pid];
    }
    el.removeAttribute('data-translation-error');
  }

  function retryTranslatedBlock(el) {
    if (!el || !translationEnabled) return;
    clearBlockError(el);
    clearPlaceholderForEl(el);
    el.removeAttribute('data-translation-skip');
    el.removeAttribute('data-translation-done');
    el.removeAttribute('data-translation-error');
    var pid = el.getAttribute('data-epub-pid') || '';
    if (pid) translationVisibleEls[pid] = el;
    maybeStartBlockTranslation(el, translationGeneration, 0);
    pumpTranslationQueue();
    updateVisibleTranslationUi();
    updateProgress();
  }

  function isBrowserGoogleProvider() {
    return translationProvider === 'readest_google' || translationProvider === 'google';
  }

  function fnvHash(str, seed) {
    var h = seed >>> 0;
    for (var i = 0; i < str.length; i++) {
      h ^= str.charCodeAt(i);
      h = Math.imul(h, 16777619) >>> 0;
    }
    return h.toString(36);
  }

  function translationCacheKey(text) {
    return translationCachePrefix + translationProvider + ':' +
      (translationSourceLang || 'auto') + ':' + translationTargetLang + ':' +
      text.length + ':' + fnvHash(text, 2166136261) + ':' + fnvHash(text, 2246822519);
  }

  function getCachedTranslation(text) {
    if (!text) return null;
    var key = translationCacheKey(text);
    if (translationMemoryCache[key]) return translationMemoryCache[key];
    try {
      var raw = localStorage.getItem(key);
      if (raw) {
        var data = JSON.parse(raw);
        if (data && typeof data.t === 'string' && data.t.trim()) {
          translationMemoryCache[key] = data.t;
          return data.t;
        }
      }
    } catch (e) {}
    return null;
  }

  function flushTranslationCache() {
    translationCacheTimer = null;
    var keys = Object.keys(translationCacheDirty);
    for (var i = 0; i < keys.length; i++) {
      var key = keys[i];
      try {
        localStorage.setItem(key, JSON.stringify(translationCacheDirty[key]));
      } catch (e) {
        break;
      }
      delete translationCacheDirty[key];
    }
    translationCacheDirty = {};
  }

  function putCachedTranslation(text, translation) {
    if (!text || !translation || !translation.trim()) return;
    var key = translationCacheKey(text);
    translationMemoryCache[key] = translation;
    translationCacheDirty[key] = { t: translation, ts: Date.now() };
    if (translationCacheTimer) return;
    translationCacheTimer = setTimeout(flushTranslationCache, 300);
  }

  function buildGoogleTranslateUrl(text) {
    var from = (translationSourceLang || '').trim() || 'auto';
    var to = (translationTargetLang || '').trim().toLowerCase() || 'zh-cn';
    return 'https://translate.googleapis.com/translate_a/single' +
      '?client=gtx&dt=t&sl=' + encodeURIComponent(from) +
      '&tl=' + encodeURIComponent(to) +
      '&q=' + encodeURIComponent(text);
  }

  function requestBrowserGoogleTranslation(task) {
    var req = translationPending[task.id];
    if (!req || req.finished || req.generation !== translationGeneration) {
      return Promise.resolve();
    }
    var controller = null;
    var abortTimer = null;
    if (typeof AbortController !== 'undefined') {
      controller = new AbortController();
      req.controller = controller;
    }
    return new Promise(function (resolve) {
      var settled = false;
      function done() {
        if (settled) return;
        settled = true;
        if (abortTimer) clearTimeout(abortTimer);
        if (req && req.controller === controller) req.controller = null;
        resolve();
      }
      abortTimer = setTimeout(function () {
        if (controller) {
          try { controller.abort(); } catch (e) {}
        }
        if (!settled) {
          if (translationPending[task.id] && task.generation === translationGeneration) {
            finishBlockTranslation(task.id, '', false, '翻译超时 · 点按重试');
          }
          done();
        }
      }, 12000);
      var options = { method: 'GET' };
      if (controller) options.signal = controller.signal;
      // 对照 Readest：Google 免费接口从 WebView 自己的 fetch 发出，
      // 既能复用系统代理，也不会像原生客户端那样被 Google 判定为 429。
      fetch(buildGoogleTranslateUrl(task.text), options)
        .then(function (response) {
          if (!response.ok) throw new Error('HTTP ' + response.status);
          return response.json();
        })
        .then(function (data) {
          if (settled) return;
          var translated = '';
          if (Array.isArray(data) && Array.isArray(data[0])) {
            for (var i = 0; i < data[0].length; i++) {
              var seg = data[0][i];
              if (Array.isArray(seg) && seg[0]) translated += String(seg[0]);
            }
          }
          if (!translated.trim()) throw new Error('响应为空');
          putCachedTranslation(task.text, translated);
          if (task.generation === translationGeneration && translationEnabled) {
            finishBlockTranslation(task.id, translated, true, null);
          }
          done();
        })
        .catch(function (err) {
          if (settled) return;
          var msg = '翻译失败';
          if (err && err.name === 'AbortError') msg = '翻译超时';
          else if (err && err.message) msg = '翻译失败：' + err.message;
          if (task.generation === translationGeneration && translationEnabled && translationPending[task.id]) {
            finishBlockTranslation(task.id, '', false, msg + ' · 点按重试');
          }
          done();
        });
    });
  }

  function pumpDirectTranslationQueue() {
    while (translationDirectActive < translationDirectMaxConcurrent && translationDirectQueue.length > 0) {
      if (!translationEnabled) {
        translationDirectQueue = [];
        return;
      }
      // 当前屏幕内的段落永远优先于提前预取下一页的段落。
      var pick = 0;
      for (var i = 0; i < translationDirectQueue.length; i++) {
        var candidate = translationDirectQueue[i];
        if (candidate.el && candidate.el.isConnected && isBlockInViewport(candidate.el)) {
          pick = i;
          break;
        }
      }
      var task = translationDirectQueue.splice(pick, 1)[0];
      if (task.generation !== translationGeneration || !translationPending[task.id]) continue;
      translationDirectActive++;
      requestBrowserGoogleTranslation(task).then(function () {
        translationDirectActive = Math.max(0, translationDirectActive - 1);
        pumpDirectTranslationQueue();
      }, function () {
        translationDirectActive = Math.max(0, translationDirectActive - 1);
        pumpDirectTranslationQueue();
      });
    }
  }

  function abortAllTranslationRequests() {
    Object.keys(translationPending).forEach(function (id) {
      var req = translationPending[id];
      if (!req) return;
      if (req.timer) clearTimeout(req.timer);
      if (req.controller) {
        try { req.controller.abort(); } catch (e) {}
      }
    });
    translationPending = {};
    translationDirectQueue = [];
    if (translationPumpTimer) {
      clearTimeout(translationPumpTimer);
      translationPumpTimer = null;
    }
  }

  function scheduleTranslationPump() {
    if (!translationEnabled || translationPumpTimer) return;
    translationPumpTimer = setTimeout(function () {
      translationPumpTimer = null;
      if (!translationEnabled) return;
      pumpTranslationQueue();
      updateProgress();
    }, 0);
  }

  function clearTranslationDom() {
    clearTranslationPlaceholders();
    document.querySelectorAll('.epub-translation').forEach(function (el) {
      if (el.parentNode) el.parentNode.removeChild(el);
    });
    document.querySelectorAll('[data-translation-done], [data-translating], [data-translation-skip], [data-translation-error]').forEach(function (el) {
      el.removeAttribute('data-translation-done');
      el.removeAttribute('data-translating');
      el.removeAttribute('data-translation-skip');
      el.removeAttribute('data-translation-error');
    });
    translationPlaceholders = {};
  }

  function startBlockTranslation(el, raw, generation, priority) {
    if (el.getAttribute('data-translation-done') === '1') return;
    if (el.getAttribute('data-translating') === '1') return;
    if (el.getAttribute('data-translation-skip') === '1') return;
    if (el.getAttribute('data-translation-error') === '1') return;
    translationInFlight++;
    translationSeq++;
    var id = 'tr_' + translationSeq + '_' + generation;
    el.setAttribute('data-translating', '1');
    var req = {
      id: id,
      el: el,
      generation: generation,
      holder: adoptTranslationPlaceholder(el),
      priority: priority || 0,
      timer: null,
      finished: false,
      controller: null,
      text: raw
    };
    translationPending[id] = req;
    if (req.holder) {
      req.holder.textContent = '翻译中…';
      req.holder.classList.remove('is-error');
      req.holder.removeAttribute('role');
      req.holder.onclick = null;
    } else if (isBlockInViewport(el)) {
      attachRequestHolder(req, '翻译中…', false);
    }
    req.timer = setTimeout(function () {
      finishBlockTranslation(id, '', false, '翻译超时 · 点按重试');
    }, 60000);
    // Google / Azure / Yandex 统一走 Dart 原生请求：不依赖 WebView 的
    // CORS，也能在失败时自动换下一个可用引擎（详见 TranslationService）。
    call('translate', id, raw);
  }

  function finishBlockTranslation(id, text, ok, errorMessage) {
    var req = translationPending[id];
    if (!req || req.finished) return;
    req.finished = true;
    if (req.timer) {
      clearTimeout(req.timer);
      req.timer = null;
    }
    delete translationPending[id];
    translationInFlight = Math.max(0, translationInFlight - 1);
    var el = req.el;
    if (!el || !el.isConnected) {
      removeTranslationHolder(req.holder);
      pumpTranslationQueue();
      return;
    }
    el.removeAttribute('data-translating');
    if (req.generation !== translationGeneration || !translationEnabled) {
      removeTranslationHolder(req.holder);
      return;
    }
    if (ok && text && String(text).trim()) {
      clearBlockError(el);
      attachRequestHolder(req, String(text).trim(), false);
      el.setAttribute('data-translation-done', '1');
      if (req.text) putCachedTranslation(req.text, String(text).trim());
    } else {
      var msg = errorMessage || '翻译失败 · 点按重试';
      removeTranslationHolder(req.holder);
      req.holder = null;
      var pid = el.getAttribute('data-epub-pid') || '';
      el.setAttribute('data-translation-error', '1');
      if (pid) {
        translationFailed[pid] = { el: el, holder: null, message: msg };
      }
      if (isBlockInViewport(el)) {
        showBlockError(el, msg);
      }
    }
    // 合并同一批返回结果的队列调度与 sticky/进度测量，避免每段译文
    // 单独触发一次全量 DOM 测量。
    scheduleTranslationPump();
  }

  window.readerReceiveTranslation = function (payload) {
    if (!payload || payload.id == null) return;
    var id = String(payload.id);
    var ok = !payload.error && payload.text && String(payload.text).trim();
    finishBlockTranslation(
      id,
      payload.text == null ? '' : String(payload.text),
      !!ok,
      payload.error == null ? null : String(payload.error)
    );
  };

  window.readerReceiveTranslations = function (payloads) {
    if (!Array.isArray(payloads)) return;
    for (var i = 0; i < payloads.length; i++) {
      window.readerReceiveTranslation(payloads[i]);
    }
  };

  function inspectBlockTranslation(el, allowCache) {
    if (!el || !el.isConnected) return { state: 'handled' };
    if (el.getAttribute('data-translation-done') === '1' ||
        el.getAttribute('data-translating') === '1' ||
        el.getAttribute('data-translation-skip') === '1' ||
        el.getAttribute('data-translation-error') === '1') {
      clearPlaceholderForEl(el);
      return { state: 'handled' };
    }
    var raw = textWithoutAudio(el);
    if (raw.length < 2 || raw.length > 3000) {
      el.setAttribute('data-translation-skip', '1');
      clearPlaceholderForEl(el);
      return { state: 'handled' };
    }
    if (!shouldTranslate(raw)) {
      el.setAttribute('data-translation-skip', '1');
      clearPlaceholderForEl(el);
      return { state: 'handled' };
    }
    var cached = getCachedTranslation(raw);
    if (cached) {
      if (!allowCache) return { state: 'cached' };
      clearBlockError(el);
      el.removeAttribute('data-translating');
      var holder = adoptTranslationPlaceholder(el);
      attachRequestHolder({ el: el, holder: holder }, cached, false);
      el.setAttribute('data-translation-done', '1');
      return { state: 'handled' };
    }
    return { state: 'ready', raw: raw };
  }

  function maybeStartBlockTranslation(el, generation, priority) {
    if (!el || !el.isConnected) return;
    if (!translationEnabled || generation !== translationGeneration) return;
    var info = inspectBlockTranslation(el, true);
    if (info.state === 'ready') {
      startBlockTranslation(el, info.raw, generation, priority || 0);
    }
  }

  function updateTranslationContextWindow() {
    var blocks = translationBlocks;
    if (!blocks || !blocks.length) {
      translationContextStart = -1;
      translationContextEnd = -1;
      return;
    }
    var vh = window.innerHeight || document.documentElement.clientHeight || 800;
    var prefetchBottom = vh * (1 + translationPrefetchPages);
    var firstVisible = -1;
    var lastVisible = -1;
    var firstAhead = -1;
    var lastPrefetch = -1;
    for (var i = 0; i < blocks.length; i++) {
      var el = blocks[i];
      if (!el || !el.isConnected) continue;
      var rect = el.getBoundingClientRect();
      if (rect.width <= 0 && rect.height <= 0) continue;
      if (rect.bottom > 0 && rect.top < vh) {
        if (firstVisible < 0) firstVisible = i;
        lastVisible = i;
      }
      if (rect.bottom > 0 && rect.top < prefetchBottom) {
        if (firstAhead < 0) firstAhead = i;
        lastPrefetch = i;
      } else if (firstAhead >= 0 && rect.top >= prefetchBottom) {
        break;
      }
    }
    if (firstVisible < 0) {
      // 当前屏幕暂时没有文字（如整页插图）时，仍预取即将进入屏幕的下一页。
      if (firstAhead >= 0) {
        translationContextStart = firstAhead;
        translationContextEnd = Math.min(blocks.length - 1, lastPrefetch + 2);
      } else {
        translationContextStart = -1;
        translationContextEnd = -1;
      }
      return;
    }
    // 当前页前 2 段作为回看缓冲，向后覆盖约 2 个完整视口的预翻译。
    translationContextStart = Math.max(0, firstVisible - 2);
    translationContextEnd = Math.min(blocks.length - 1, lastPrefetch + 2);
  }

  function countPrefetchInFlight() {
    var count = 0;
    Object.keys(translationPending).forEach(function (id) {
      var req = translationPending[id];
      if (req && req.priority >= 1) count++;
    });
    return count;
  }

  function pumpTranslationQueue() {
    if (!translationEnabled) return;
    updateTranslationContextWindow();
    var candidateMap = {};
    Object.keys(translationVisibleEls).forEach(function (key) {
      var visibleEl = translationVisibleEls[key];
      if (!visibleEl || !visibleEl.isConnected) {
        delete translationVisibleEls[key];
        return;
      }
      candidateMap[key] = visibleEl;
    });
    if (translationContextStart >= 0) {
      for (var w = translationContextStart; w <= translationContextEnd; w++) {
        var windowEl = translationBlocks[w];
        if (!windowEl || !windowEl.isConnected) continue;
        var windowPid = windowEl.getAttribute('data-epub-pid');
        if (windowPid != null) candidateMap[windowPid] = windowEl;
      }
    }
    var vh = window.innerHeight || document.documentElement.clientHeight || 800;
    var entries = [];
    Object.keys(candidateMap).forEach(function (key) {
      var el = candidateMap[key];
      var rect = el.getBoundingClientRect();
      if (rect.width <= 0 && rect.height <= 0) return;
      var priority = 0;
      if (!(rect.bottom > 0 && rect.top < vh)) {
        if (rect.top >= vh && rect.top < vh * 2) priority = 1;
        else if (rect.top >= vh * 2 && rect.top < vh * (1 + translationPrefetchPages)) priority = 2;
        else priority = 3;
      }
      entries.push({ key: key, el: el, priority: priority });
    });
    entries.sort(function (a, b) {
      if (a.priority !== b.priority) return a.priority - b.priority;
      return Number(a.key) - Number(b.key);
    });
    var prefetchInFlight = countPrefetchInFlight();
    for (var j = 0; j < entries.length; j++) {
      var entry = entries[j];
      var priority = entry.priority;
      if (priority === 0) {
        // 当前视口优先：即使并发已满，也立刻检查缓存并显示占位提示，
        // 避免快速翻页后页面空白、既没有译文也没有“翻译中…”。
        var visibleInfo = inspectBlockTranslation(entry.el, true);
        if (visibleInfo.state === 'ready') {
          if (translationInFlight < translationMaxConcurrent) {
            startBlockTranslation(entry.el, visibleInfo.raw, translationGeneration, 0);
          } else {
            ensureTranslationPlaceholder(entry.el);
          }
        }
        continue;
      }
      if (priority > translationPrefetchPages) continue;
      if (translationInFlight >= translationMaxConcurrent) continue;
      if (prefetchInFlight >= translationPrefetchMaxConcurrent) continue;
      var info = inspectBlockTranslation(entry.el, false);
      if (info.state === 'ready') {
        startBlockTranslation(entry.el, info.raw, translationGeneration, priority);
        prefetchInFlight++;
      }
    }
  }

  function updateVisibleTranslationUi() {
    if (!translationEnabled) return;
    pruneTranslationPlaceholders();
    Object.keys(translationPending).forEach(function (id) {
      var req = translationPending[id];
      if (!req || !req.el || !req.el.isConnected) return;
      if (!req.holder) {
        if (isBlockInViewport(req.el)) {
          attachRequestHolder(req, '翻译中…', false);
        }
      } else if (isBlockInViewport(req.el)) {
        req.holder.textContent = '翻译中…';
        req.holder.classList.remove('is-error');
        req.holder.removeAttribute('role');
        req.holder.onclick = null;
      }
    });
    Object.keys(translationFailed).forEach(function (pid) {
      var info = translationFailed[pid];
      if (!info || !info.el) return;
      if (!info.el.isConnected) {
        delete translationFailed[pid];
        return;
      }
      if (!info.holder && isBlockInViewport(info.el)) {
        showBlockError(info.el, info.message);
      }
    });
  }

  function teardownTranslationObserver() {
    if (translationObserver) {
      try { translationObserver.disconnect(); } catch (e) {}
      translationObserver = null;
    }
    translationVisibleEls = {};
  }

  function ensureTranslationObserver() {
    teardownTranslationObserver();
    if (!translationEnabled || typeof IntersectionObserver === 'undefined') return;
    var vh = window.innerHeight || document.documentElement.clientHeight || 800;
    var top = Math.max(80, Math.round(vh * 0.75));
    var bottom = Math.max(160, Math.round(vh * (1 + translationPrefetchPages)));
    translationObserver = new IntersectionObserver(function (entries) {
      if (!translationEnabled) return;
      for (var i = 0; i < entries.length; i++) {
        var entry = entries[i];
        var el = entry.target;
        var pid = el.getAttribute('data-epub-pid');
        if (!pid) continue;
        if (entry.isIntersecting) {
          translationVisibleEls[pid] = el;
        } else {
          delete translationVisibleEls[pid];
        }
      }
      scheduleVisibleTranslations(0);
    }, {
      root: null,
      rootMargin: top + 'px 0px ' + bottom + 'px 0px',
      threshold: 0
    });
    for (var i = 0; i < translationBlocks.length; i++) {
      translationObserver.observe(translationBlocks[i]);
    }
  }

  function pumpVisibleTranslations() {
    if (!translationEnabled) return;
    var vh = window.innerHeight || document.documentElement.clientHeight || 800;
    // 无 IntersectionObserver 时的退路：扫描当前屏幕及后两个视口。
    var topLimit = -vh * 0.25;
    var bottomLimit = vh * (1 + translationPrefetchPages);
    for (var i = 0; i < translationBlocks.length; i++) {
      if (translationInFlight >= translationMaxConcurrent) break;
      var el = translationBlocks[i];
      if (!el || !el.isConnected) continue;
      if (el.getAttribute('data-translation-done') === '1') continue;
      if (el.getAttribute('data-translating') === '1') continue;
      if (el.getAttribute('data-translation-skip') === '1') continue;
      if (el.getAttribute('data-translation-error') === '1') continue;
      if (!isTranslationCandidateVisible(el, topLimit, bottomLimit)) continue;
      maybeStartBlockTranslation(el, translationGeneration, 1);
    }
  }

  function scheduleVisibleTranslations(delay) {
    if (!translationEnabled) return;
    var wait = typeof delay === 'number' ? delay : 0;
    var now = Date.now();
    if (translationScanTimer) {
      // 已有较近的扫描在等待时不重置；旧的长时间延迟（如设置变更）可被立即扫描提前。
      if (wait > 0) return;
      if (translationScanTimerAt > 0 && translationScanTimerAt - now <= 40) return;
      clearTimeout(translationScanTimer);
      translationScanTimer = null;
    }
    if (wait <= 0) {
      var since = now - translationLastScanAt;
      if (since >= 0 && since < 32) wait = 32 - since;
    }
    translationScanTimerAt = now + wait;
    translationScanTimer = setTimeout(function () {
      translationScanTimer = null;
      translationScanTimerAt = 0;
      translationLastScanAt = Date.now();
      if (!translationEnabled) return;
      updateTranslationContextWindow();
      pumpTranslationQueue();
      if (!translationObserver) pumpVisibleTranslations();
      updateVisibleTranslationUi();
    }, wait);
  }

  window.readerSetTranslationConfig = function (cfg) {
    if (!cfg) return;
    var provider = (typeof cfg.provider === 'string' && cfg.provider)
      ? cfg.provider
      : 'readest_yandex';
    var sourceLang = typeof cfg.sourceLang === 'string' ? cfg.sourceLang : '';
    var targetLang = (typeof cfg.targetLang === 'string' && cfg.targetLang)
      ? cfg.targetLang
      : 'zh-cn';
    if (provider === translationProvider &&
        sourceLang === translationSourceLang &&
        targetLang === translationTargetLang) {
      return;
    }
    translationProvider = provider;
    translationSourceLang = sourceLang;
    translationTargetLang = targetLang;
    if (!translationEnabled) return;
    translationGeneration++;
    translationInFlight = 0;
    abortAllTranslationRequests();
    translationFailed = {};
    translationContextStart = -1;
    translationContextEnd = -1;
    clearTranslationDom();
    scheduleVisibleTranslations(0);
  };

  window.readerSetTranslationEnabled = function (on) {
    var next = !!on;
    if (translationEnabled === next) {
      if (next) {
        if (!translationObserver && typeof IntersectionObserver !== 'undefined') {
          ensureTranslationObserver();
        }
        scheduleVisibleTranslations(0);
      }
      return;
    }
    translationEnabled = next;
    translationGeneration++;
    translationInFlight = 0;
    abortAllTranslationRequests();
    translationFailed = {};
    translationContextStart = -1;
    translationContextEnd = -1;
    if (translationScanTimer) {
      clearTimeout(translationScanTimer);
      translationScanTimer = null;
    }
    translationScanTimerAt = 0;
    teardownTranslationObserver();
    clearTranslationDom();
    if (next) {
      if (typeof IntersectionObserver !== 'undefined') {
        ensureTranslationObserver();
      }
      scheduleVisibleTranslations(0);
    } else {
      updateProgress();
    }
  };

  window.readerApplySettings = function (s) {
    if (!s) return;
    var root = document.documentElement;
    if (s.backgroundColor) root.style.setProperty('--reader-bg', s.backgroundColor);
    if (s.textColor) root.style.setProperty('--reader-fg', s.textColor);
    if (s.fontSize) root.style.setProperty('--reader-font-size', s.fontSize + 'px');
    if (s.lineHeight) root.style.setProperty('--reader-line-height', String(s.lineHeight));
    if (s.translationColor) root.style.setProperty('--translation-color', s.translationColor);
    if (s.translationFont) root.style.setProperty('--translation-font', s.translationFont);
    if (typeof s.safeTop === 'number') root.style.setProperty('--reader-safe-top', s.safeTop + 'px');
    if (typeof s.safeLeft === 'number') root.style.setProperty('--reader-safe-left', s.safeLeft + 'px');
    if (typeof s.safeRight === 'number') root.style.setProperty('--reader-safe-right', s.safeRight + 'px');
    requestAnimationFrame(function () {
      markStickyDirty();
      updateProgress();
      if (translationEnabled) scheduleVisibleTranslations(0);
    });
  };

  function trimUrl(value) {
    return String(value || '').trim();
  }

  function extractCssUrls(value) {
    var out = [];
    if (!value || value === 'none') return out;
    var re = /url\(\s*(['"]?)(.*?)\1\s*\)/gi;
    var m;
    while ((m = re.exec(value))) {
      var url = trimUrl(m[2]);
      if (url) out.push(url);
    }
    return out;
  }

  function urlFromImageEl(el, tag) {
    if (!el) return '';
    if (tag === 'img') {
      return trimUrl(el.currentSrc || el.src || el.getAttribute('src'));
    }
    if (tag === 'image') {
      return trimUrl(
        el.getAttribute('href') ||
        el.getAttributeNS('http://www.w3.org/1999/xlink', 'href') ||
        el.getAttribute('xlink:href') ||
        (el.href && el.href.baseVal)
      );
    }
    if (tag === 'use') {
      var href = trimUrl(
        el.getAttribute('href') ||
        el.getAttributeNS('http://www.w3.org/1999/xlink', 'href') ||
        el.getAttribute('xlink:href')
      );
      return href && href.charAt(0) !== '#' ? href : '';
    }
    if (tag === 'object') return trimUrl(el.getAttribute('data'));
    if (tag === 'embed') return trimUrl(el.getAttribute('src'));
    return '';
  }

  function imageObjectFit(el, fallback) {
    try {
      var fit = window.getComputedStyle(el).objectFit;
      if (fit && fit !== 'none') return fit;
    } catch (e) {}
    return fallback;
  }

  function imageObjectPosition(el) {
    try {
      return window.getComputedStyle(el).objectPosition || 'center';
    } catch (e) {
      return 'center';
    }
  }

  function collectBackgroundItems(el, textLen, addItem) {
    var bg = '';
    try {
      bg = window.getComputedStyle(el).backgroundImage || '';
    } catch (e) {}
    if (!bg || bg === 'none') {
      bg = (el.style && (el.style.backgroundImage || el.style.background)) || '';
    }
    var urls = extractCssUrls(bg);
    if (!urls.length) return;
    // 排除整章/整页的花纹背景与大段文字容器的背景，只把场景型背景图当作图片。
    if (textLen > 240) return;
    var rect = el.getBoundingClientRect();
    var vh = window.innerHeight || document.documentElement.clientHeight || 800;
    if (!rect || rect.width <= 2 || rect.height <= 2) return;
    if (rect.height > vh * 5) return;
    var fit = 'fill';
    try {
      var size = window.getComputedStyle(el).backgroundSize || '';
      if (!size || size === 'auto') size = (el.style && el.style.backgroundSize) || '';
      size = String(size).toLowerCase();
      if (size.indexOf('cover') >= 0) fit = 'cover';
      else if (size.indexOf('contain') >= 0) fit = 'contain';
    } catch (e) {}
    // CSS 多背景里第一层在最上面，倒序压入后再按 DOM 顺序叠放。
    for (var i = urls.length - 1; i >= 0; i--) {
      addItem({ el: el, url: urls[i], kind: 'bg', fit: fit, pos: 'center', svg: null });
    }
  }

  function rectSnapshot(rect) {
    return {
      left: rect.left,
      top: rect.top,
      right: rect.right,
      bottom: rect.bottom,
      width: rect.width,
      height: rect.height
    };
  }

  function rectsOverlapEnough(a, b) {
    var x1 = Math.max(a.left, b.left);
    var y1 = Math.max(a.top, b.top);
    var x2 = Math.min(a.right, b.right);
    var y2 = Math.min(a.bottom, b.bottom);
    if (x2 <= x1 || y2 <= y1) return false;
    var inter = (x2 - x1) * (y2 - y1);
    var minArea = Math.min(a.width * a.height, b.width * b.height);
    return minArea > 0 && inter / minArea >= 0.55;
  }

  function rectsNearlySame(a, b) {
    var eps = 4;
    return Math.abs(a.left - b.left) <= eps &&
      Math.abs(a.top - b.top) <= eps &&
      Math.abs(a.width - b.width) <= eps &&
      Math.abs(a.height - b.height) <= eps;
  }

  function collectStickyGroups() {
    stickyDirty = false;
    var root = document.getElementById('epub-root');
    if (!root) return [];
    var nodes = root.querySelectorAll('img, image, use, object, embed, [style]');
    var groups = [];

    function addItem(item) {
      var rect = item.el.getBoundingClientRect();
      if (!rect || rect.width <= 2 || rect.height <= 2) return;
      item.rect = rectSnapshot(rect);
      var matched = null;
      for (var gi = 0; gi < groups.length; gi++) {
        var group = groups[gi];
        for (var ii = 0; ii < group.items.length; ii++) {
          var existing = group.items[ii];
          if (existing.url === item.url && rectsNearlySame(existing.rect, item.rect)) {
            return; // 同一背景图同时由父元素背景与子 img 提供时只保留一份
          }
          if (rectsOverlapEnough(existing.rect, item.rect)) {
            matched = group;
            break;
          }
        }
        if (matched) break;
      }
      if (!matched) {
        matched = { items: [], svg: item.svg || null };
        groups.push(matched);
      }
      matched.items.push(item);
    }

    for (var i = 0; i < nodes.length; i++) {
      var el = nodes[i];
      if (el.closest && (
        el.closest('#sticky-prev') ||
        el.closest('.epub-audio-card') ||
        el.closest('.epub-translation')
      )) continue;
      var tag = (el.localName || el.tagName || '').toLowerCase();
      var rect = el.getBoundingClientRect();
      if (!rect || rect.width <= 2 || rect.height <= 2) continue;
      var svg = el.closest ? el.closest('svg') : null;
      if (tag === 'img' || tag === 'image' || tag === 'use' || tag === 'object' || tag === 'embed') {
        var url = urlFromImageEl(el, tag);
        if (url) {
          var fallbackFit = (tag === 'img' || tag === 'object' || tag === 'embed') ? 'fill' : 'contain';
          if (tag === 'image') {
            var par = el.getAttribute('preserveAspectRatio') || '';
            fallbackFit = par === 'none' ? 'fill' : 'contain';
          }
          addItem({
            el: el,
            url: url,
            kind: tag,
            fit: imageObjectFit(el, fallbackFit),
            pos: imageObjectPosition(el),
            svg: svg
          });
        }
      }
      if (el.hasAttribute('style')) {
        collectBackgroundItems(el, (el.textContent || '').trim().length, addItem);
      }
    }
    return groups;
  }

  function markStickyDirty() {
    stickyDirty = true;
    if (stickyRefreshTimer) return;
    stickyRefreshTimer = setTimeout(function () {
      stickyRefreshTimer = null;
      if (stickyDirty) updateSticky();
    }, 90);
  }

  function liveRectForItem(item) {
    if (!item || !item.el) return null;
    var r = item.el.getBoundingClientRect();
    if (!r || r.width <= 2 || r.height <= 2) return null;
    return r;
  }

  function groupLiveRect(group) {
    var left = Infinity;
    var top = Infinity;
    var right = -Infinity;
    var bottom = -Infinity;
    var count = 0;
    if (!group || !group.items || !group.items.length) return null;
    for (var i = 0; i < group.items.length; i++) {
      var r = liveRectForItem(group.items[i]);
      if (!r) continue;
      left = Math.min(left, r.left);
      top = Math.min(top, r.top);
      right = Math.max(right, r.right);
      bottom = Math.max(bottom, r.bottom);
      count++;
    }
    if (!count || right <= left || bottom <= top) return null;
    return {
      left: left,
      top: top,
      right: right,
      bottom: bottom,
      width: right - left,
      height: bottom - top
    };
  }

  function renderStickyStack(group, union) {
    if (!stickyStack) return false;
    var panelW = stickyEl.clientWidth || (window.innerWidth || 360);
    var panelH = stickyEl.clientHeight || ((window.innerHeight || 600) * 0.25);
    var maxW = Math.max(40, panelW - 28);
    var maxH = Math.max(30, panelH - 12);
    var scale = Math.min(maxW / union.width, maxH / union.height);
    if (!isFinite(scale) || scale <= 0) return false;
    stickyStack.innerHTML = '';
    stickyStack.style.width = Math.max(1, Math.round(union.width * scale)) + 'px';
    stickyStack.style.height = Math.max(1, Math.round(union.height * scale)) + 'px';
    for (var i = 0; i < group.items.length; i++) {
      var item = group.items[i];
      var r = liveRectForItem(item);
      if (!r) continue;
      var img = document.createElement('img');
      img.alt = '';
      img.decoding = 'async';
      img.src = item.url;
      img.style.left = ((r.left - union.left) * scale).toFixed(2) + 'px';
      img.style.top = ((r.top - union.top) * scale).toFixed(2) + 'px';
      img.style.width = Math.max(1, r.width * scale).toFixed(2) + 'px';
      img.style.height = Math.max(1, r.height * scale).toFixed(2) + 'px';
      img.style.objectFit = item.fit || 'fill';
      img.style.objectPosition = item.pos || 'center';
      stickyStack.appendChild(img);
    }
    return stickyStack.childNodes.length > 0;
  }

  function applyStickyCollapsed() {
    if (!stickyEl) return;
    stickyEl.classList.toggle('collapsed', stickyCollapsed);
    if (!stickyToggle) return;
    var label = stickyCollapsed ? '展开图片' : '收起图片';
    if (stickyToggleLabel) stickyToggleLabel.textContent = label;
    stickyToggle.setAttribute('aria-label', label);
    stickyToggle.setAttribute('title', label);
    stickyToggle.setAttribute('aria-expanded', stickyCollapsed ? 'false' : 'true');
  }

  function toggleStickyCollapsed() {
    stickyCollapsed = !stickyCollapsed;
    applyStickyCollapsed();
    if (!stickyEl) return;
    if (pinnedGroup) {
      stickyEl.classList.add('visible');
      if (!stickyCollapsed) {
        // 收起时面板缩成按钮大小；展开后按完整面板重新排版多图层。
        var current = pinnedGroup;
        pinnedGroup = null;
        showStickyGroup(current);
      }
    }
  }

  if (stickyToggle) {
    stickyToggle.addEventListener('click', function (ev) {
      if (ev) {
        ev.preventDefault();
        ev.stopPropagation();
      }
      toggleStickyCollapsed();
    });
    applyStickyCollapsed();
  }

  function showStickyGroup(group) {
    if (!stickyEl || !stickyImg || !group || !group.items || !group.items.length) return;
    if (group.items.length === 1) {
      var src = group.items[0].url;
      if (!src) return;
      if (stickyImg.getAttribute('src') !== src) stickyImg.src = src;
      stickyImg.style.objectFit = 'contain';
      stickyImg.style.objectPosition = 'center';
      stickyEl.classList.remove('is-stack');
      if (stickyStack) stickyStack.innerHTML = '';
    } else {
      var union = groupLiveRect(group);
      if (!union || !renderStickyStack(group, union)) {
        // 多图层组渲染失败时退回显示面积最大的单张图，至少不让悬浮区空白。
        var best = null;
        var bestArea = 0;
        for (var i = 0; i < group.items.length; i++) {
          var r = liveRectForItem(group.items[i]);
          var area = r ? r.width * r.height : 0;
          if (area > bestArea) {
            bestArea = area;
            best = group.items[i];
          }
        }
        if (!best) return;
        if (stickyImg.getAttribute('src') !== best.url) stickyImg.src = best.url;
        stickyImg.style.objectFit = 'contain';
        stickyImg.style.objectPosition = 'center';
        stickyEl.classList.remove('is-stack');
        stickyEl.classList.add('visible');
        pinnedGroup = group;
        return;
      }
      stickyEl.classList.add('is-stack');
    }
    stickyEl.classList.add('visible');
    pinnedGroup = group;
  }

  function hideSticky() {
    if (!stickyEl) return;
    stickyEl.classList.remove('visible');
    pinnedGroup = null;
  }

  function updateSticky() {
    var root = document.getElementById('epub-root');
    if (!root || !stickyEl) return;
    if (stickyDirty || !stickyGroups) stickyGroups = collectStickyGroups();
    var groups = stickyGroups || [];
    if (groups.length === 0) { hideSticky(); return; }
    var vh = window.innerHeight || document.documentElement.clientHeight;
    var safeTop = parseFloat(getComputedStyle(document.documentElement).getPropertyValue('--reader-safe-top'));
    if (!isFinite(safeTop) || safeTop < 0) safeTop = 0;
    var entries = [];
    for (var i = 0; i < groups.length; i++) {
      var u = groupLiveRect(groups[i]);
      if (u) entries.push({ group: groups[i], rect: u });
    }
    if (entries.length === 0) { hideSticky(); return; }
    var passed = null;
    for (var j = 0; j < entries.length; j++) {
      if (entries[j].rect.top <= safeTop) passed = entries[j];
    }
    if (!passed) { hideSticky(); return; }
    var idx = entries.indexOf(passed);
    var next = idx >= 0 && idx + 1 < entries.length ? entries[idx + 1] : null;
    if (next) {
      // 下一组图片只要开始进入屏幕，上一组悬浮图就划走
      if (next.rect.top < vh - 6 && next.rect.bottom > safeTop) {
        hideSticky();
        return;
      }
    }
    if (pinnedGroup === passed.group && stickyEl.classList.contains('visible')) return;
    showStickyGroup(passed.group);
  }

  function sendProgress() {
    var doc = document.documentElement;
    var vh = window.innerHeight || doc.clientHeight || 1;
    var h = Math.max(doc.scrollHeight, document.body ? document.body.scrollHeight : 0);
    var maxScroll = Math.max(0, h - vh);
    var scrollY = window.scrollY || doc.scrollTop || 0;
    var total = Math.max(1, Math.ceil(h / vh));
    var current = Math.min(total, Math.max(1, Math.floor(scrollY / vh) + 1));
    var progress = maxScroll > 0 ? scrollY / maxScroll : 0;
    var currentChapter = 1;
    var chapterEls = document.querySelectorAll('#epub-root .epub-chapter');
    for (var ci = 0; ci < chapterEls.length; ci++) {
      var chapterRect = chapterEls[ci].getBoundingClientRect();
      if (chapterRect.top <= vh * 0.35) {
        var chapterIndex = parseInt(chapterEls[ci].getAttribute('data-chapter-index') || '', 10);
        if (isFinite(chapterIndex)) currentChapter = chapterIndex;
      } else if (chapterRect.top > vh * 0.35) {
        break;
      }
    }
    call('progress', {
      current: current,
      total: total,
      progress: Math.max(0, Math.min(1, progress)),
      scrollY: scrollY,
      chapter: currentChapter
    });
  }

  function collectReaderChapters() {
    var nodes = document.querySelectorAll('#epub-root .epub-chapter');
    var chapters = [];
    for (var i = 0; i < nodes.length; i++) {
      var el = nodes[i];
      var parsed = parseInt(el.getAttribute('data-chapter-index') || '', 10);
      var index = isFinite(parsed) ? parsed : (i + 1);
      var heading = el.querySelector('h1, h2, h3, h4');
      var headingTitle = heading
        ? (heading.textContent || '').replace(/\s+/g, ' ').trim()
        : '';
      var attrTitle = (el.getAttribute('data-chapter-title') || '')
        .replace(/\s+/g, ' ')
        .trim();
      var title = headingTitle || attrTitle || ('第 ' + index + ' 章');
      chapters.push({ index: index, title: title });
    }
    return chapters;
  }

  window.readerGetChapters = function () {
    return JSON.stringify(collectReaderChapters());
  };

  window.readerEmitChapters = function () {
    call('chapters', collectReaderChapters());
    return true;
  };

  window.readerScrollToChapter = function (index) {
    var target = document.querySelector(
      '#epub-root .epub-chapter[data-chapter-index="' + String(index) + '"]'
    );
    if (!target) return false;
    var doc = document.documentElement;
    var rect = target.getBoundingClientRect();
    var top = rect.top + (window.scrollY || doc.scrollTop || 0);
    var safeTop = parseFloat(getComputedStyle(doc).getPropertyValue('--reader-safe-top'));
    if (!isFinite(safeTop) || safeTop < 0) safeTop = 0;
    window.scrollTo(0, Math.max(0, top - Math.min(safeTop + 12, 140)));
    updateProgress();
    sendProgress();
    if (translationEnabled) scheduleVisibleTranslations(0);
    return true;
  };

  function updateProgress() {
    updateSticky();
    if (progressTimer) return;
    progressTimer = setTimeout(function () {
      progressTimer = null;
      sendProgress();
    }, 70);
  }

  window.readerScrollToProgress = function (p) {
    var doc = document.documentElement;
    var vh = window.innerHeight || doc.clientHeight || 1;
    var h = Math.max(doc.scrollHeight, document.body ? document.body.scrollHeight : 0);
    var maxScroll = Math.max(0, h - vh);
    var ratio = Math.max(0, Math.min(1, Number(p) || 0));
    window.scrollTo(0, maxScroll * ratio);
    updateProgress();
    sendProgress();
    if (translationEnabled) scheduleVisibleTranslations(0);
  };

  window.readerRefresh = function () {
    markStickyDirty();
    updateProgress();
    sendProgress();
    if (translationEnabled) scheduleVisibleTranslations(0);
  };

  window.addEventListener('scroll', updateProgress, { passive: true });
  window.addEventListener('scroll', function () {
    if (translationEnabled) scheduleVisibleTranslations(0);
  }, { passive: true });
  window.addEventListener('resize', function () {
    markStickyDirty();
    updateProgress();
  });
  window.addEventListener('resize', function () {
    if (!translationEnabled) return;
    if (translationResizeTimer) clearTimeout(translationResizeTimer);
    translationResizeTimer = setTimeout(function () {
      translationResizeTimer = null;
      if (translationEnabled && translationObserver) ensureTranslationObserver();
    }, 160);
    scheduleVisibleTranslations(60);
  });
  window.addEventListener('load', function () {
    markStickyDirty();
    updateProgress();
    if (!readySent) {
      readySent = true;
      call('readerReady', null);
    }
  });
  (function () {
    var root = document.getElementById('epub-root');
    if (!root) return;
    // 图片（含 SVG image、CSS 背景）加载完成后尺寸才稳定，需要重新收集并刷新悬浮图。
    function handleMediaChange() {
      markStickyDirty();
      updateProgress();
    }
    root.addEventListener('load', handleMediaChange, true);
    root.addEventListener('error', handleMediaChange, true);
    root.querySelectorAll('img, image').forEach(function (media) {
      media.addEventListener('load', handleMediaChange);
      media.addEventListener('error', handleMediaChange);
    });
  })();
  setTimeout(function () {
    markStickyDirty();
    updateProgress();
  }, 360);

  // DOM 就绪后立即编号；若 js 注入发生在 load 之后，也能工作。
  if (document.readyState === 'loading') {
    document.addEventListener('DOMContentLoaded', function () {
      setupBlocks();
      updateProgress();
    });
  } else {
    setupBlocks();
    updateProgress();
  }
  setTimeout(function () {
    if (!readySent && document.readyState !== 'loading') {
      readySent = true;
      call('readerReady', null);
    }
  }, 320);
})();
''';
