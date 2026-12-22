(function (G) {
  'use strict';
  var NativeDOMParser = typeof G.DOMParser === 'function' ? G.DOMParser : null;

  // ---------- UTF-8 + hex helpers ----------
  function utf8Bytes(str) {
    if (typeof TextEncoder !== 'undefined') return Array.prototype.slice.call(new TextEncoder().encode(String(str)));
    var out = [];
    var s = unescape(encodeURIComponent(String(str)));
    for (var i = 0; i < s.length; i++) out.push(s.charCodeAt(i));
    return out;
  }
  function toHex(bytes) {
    var s = '';
    for (var i = 0; i < bytes.length; i++) s += (bytes[i] & 255).toString(16).padStart(2, '0');
    return s;
  }
  function bytesToWords(bytes) {
    var words = [];
    for (var i = 0; i < bytes.length; i++) words[i >> 2] = (words[i >> 2] || 0) | (bytes[i] << (24 - (i % 4) * 8));
    return words;
  }

  // ---------- MD5 ----------
  function md5(str) {
    var bytes = utf8Bytes(str);
    var len = bytes.length;
    var bitLen = len * 8;
    bytes.push(0x80);
    while (bytes.length % 64 !== 56) bytes.push(0);
    for (var i = 0; i < 8; i++) bytes.push(i < 4 ? (bitLen >>> (i * 8)) & 255 : Math.floor(bitLen / 4294967296) >>> ((i - 4) * 8) & 255);
    var K = new Array(64), S = [
      7,12,17,22,7,12,17,22,7,12,17,22,7,12,17,22,
      5,9,14,20,5,9,14,20,5,9,14,20,5,9,14,20,
      4,11,16,23,4,11,16,23,4,11,16,23,4,11,16,23,
      6,10,15,21,6,10,15,21,6,10,15,21,6,10,15,21
    ];
    for (var k = 0; k < 64; k++) K[k] = Math.floor(Math.abs(Math.sin(k + 1)) * 4294967296) >>> 0;
    var a0 = 0x67452301, b0 = 0xefcdab89, c0 = 0x98badcfe, d0 = 0x10325476;
    for (var off = 0; off < bytes.length; off += 64) {
      var M = [];
      for (var j = 0; j < 16; j++) M[j] = (bytes[off + j*4] | (bytes[off + j*4 + 1] << 8) | (bytes[off + j*4 + 2] << 16) | (bytes[off + j*4 + 3] << 24)) >>> 0;
      var A = a0, B = b0, C = c0, D = d0;
      for (var i2 = 0; i2 < 64; i2++) {
        var F, g;
        if (i2 < 16) { F = (B & C) | (~B & D); g = i2; }
        else if (i2 < 32) { F = (D & B) | (~D & C); g = (5 * i2 + 1) % 16; }
        else if (i2 < 48) { F = B ^ C ^ D; g = (3 * i2 + 5) % 16; }
        else { F = C ^ (B | ~D); g = (7 * i2) % 16; }
        F = (F + A + K[i2] + M[g]) >>> 0;
        A = D; D = C; C = B;
        B = (B + ((F << S[i2]) | (F >>> (32 - S[i2])))) >>> 0;
      }
      a0 = (a0 + A) >>> 0; b0 = (b0 + B) >>> 0; c0 = (c0 + C) >>> 0; d0 = (d0 + D) >>> 0;
    }
    var out = [];
    [a0, b0, c0, d0].forEach(function (v) { for (var i = 0; i < 4; i++) out.push((v >>> (i * 8)) & 255); });
    return toHex(out);
  }

  // ---------- SHA1 ----------
  function sha1(str) {
    var bytes = utf8Bytes(str);
    var bitLen = bytes.length * 8;
    bytes.push(0x80);
    while (bytes.length % 64 !== 56) bytes.push(0);
    bytes.push(0, 0, 0, 0);
    bytes[bytes.length - 4] = (bitLen >>> 24) & 255;
    bytes[bytes.length - 3] = (bitLen >>> 16) & 255;
    bytes[bytes.length - 2] = (bitLen >>> 8) & 255;
    bytes[bytes.length - 1] = bitLen & 255;
    var h0 = 0x67452301, h1 = 0xEFCDAB89, h2 = 0x98BADCFE, h3 = 0x10325476, h4 = 0xC3D2E1F0;
    for (var off = 0; off < bytes.length; off += 64) {
      var w = new Array(80);
      for (var i = 0; i < 16; i++) w[i] = (bytes[off+i*4] << 24) | (bytes[off+i*4+1] << 16) | (bytes[off+i*4+2] << 8) | bytes[off+i*4+3];
      for (var j = 16; j < 80; j++) {
        var x = w[j-3] ^ w[j-8] ^ w[j-14] ^ w[j-16];
        w[j] = (x << 1) | (x >>> 31);
      }
      var a = h0, b = h1, c = h2, d = h3, e = h4;
      for (var k = 0; k < 80; k++) {
        var f, kk;
        if (k < 20) { f = (b & c) | (~b & d); kk = 0x5A827999; }
        else if (k < 40) { f = b ^ c ^ d; kk = 0x6ED9EBA1; }
        else if (k < 60) { f = (b & c) | (b & d) | (c & d); kk = 0x8F1BBCDC; }
        else { f = b ^ c ^ d; kk = 0xCA62C1D6; }
        var temp = (((a << 5) | (a >>> 27)) + f + e + kk + w[k]) | 0;
        e = d; d = c; c = (b << 30) | (b >>> 2); b = a; a = temp;
      }
      h0 = (h0 + a) | 0; h1 = (h1 + b) | 0; h2 = (h2 + c) | 0; h3 = (h3 + d) | 0; h4 = (h4 + e) | 0;
    }
    return toHex([].concat(
      [(h0 >>> 24) & 255, (h0 >>> 16) & 255, (h0 >>> 8) & 255, h0 & 255],
      [(h1 >>> 24) & 255, (h1 >>> 16) & 255, (h1 >>> 8) & 255, h1 & 255],
      [(h2 >>> 24) & 255, (h2 >>> 16) & 255, (h2 >>> 8) & 255, h2 & 255],
      [(h3 >>> 24) & 255, (h3 >>> 16) & 255, (h3 >>> 8) & 255, h3 & 255],
      [(h4 >>> 24) & 255, (h4 >>> 16) & 255, (h4 >>> 8) & 255, h4 & 255]
    ));
  }

  // ---------- SHA-256 ----------
  function sha256(str) {
    var bytes = utf8Bytes(str);
    var len = bytes.length;
    var bitLenHi = Math.floor(len / 536870912);
    var bitLenLo = (len * 8) >>> 0;
    bytes.push(0x80);
    while (bytes.length % 64 !== 56) bytes.push(0);
    bytes.push((bitLenHi >>> 24) & 255, (bitLenHi >>> 16) & 255, (bitLenHi >>> 8) & 255, bitLenHi & 255,
      (bitLenLo >>> 24) & 255, (bitLenLo >>> 16) & 255, (bitLenLo >>> 8) & 255, bitLenLo & 255);
    var K = [
      0x428a2f98,0x71374491,0xb5c0fbcf,0xe9b5dba5,0x3956c25b,0x59f111f1,0x923f82a4,0xab1c5ed5,
      0xd807aa98,0x12835b01,0x243185be,0x550c7dc3,0x72be5d74,0x80deb1fe,0x9bdc06a7,0xc19bf174,
      0xe49b69c1,0xefbe4786,0x0fc19dc6,0x240ca1cc,0x2de92c6f,0x4a7484aa,0x5cb0a9dc,0x76f988da,
      0x983e5152,0xa831c66d,0xb00327c8,0xbf597fc7,0xc6e00bf3,0xd5a79147,0x06ca6351,0x14292967,
      0x27b70a85,0x2e1b2138,0x4d2c6dfc,0x53380d13,0x650a7354,0x766a0abb,0x81c2c92e,0x92722c85,
      0xa2bfe8a1,0xa81a664b,0xc24b8b70,0xc76c51a3,0xd192e819,0xd6990624,0xf40e3585,0x106aa070,
      0x19a4c116,0x1e376c08,0x2748774c,0x34b0bcb5,0x391c0cb3,0x4ed8aa4a,0x5b9cca4f,0x682e6ff3,
      0x748f82ee,0x78a5636f,0x84c87814,0x8cc70208,0x90befffa,0xa4506ceb,0xbef9a3f7,0xc67178f2
    ];
    var H = [0x6a09e667,0xbb67ae85,0x3c6ef372,0xa54ff53a,0x510e527f,0x9b05688c,0x1f83d9ab,0x5be0cd19];
    function rotr(x, n) { return (x >>> n) | (x << (32 - n)); }
    for (var off = 0; off < bytes.length; off += 64) {
      var w = new Array(64);
      for (var i = 0; i < 16; i++) w[i] = (bytes[off+i*4] << 24) | (bytes[off+i*4+1] << 16) | (bytes[off+i*4+2] << 8) | bytes[off+i*4+3];
      for (var j = 16; j < 64; j++) {
        var s0 = rotr(w[j-15], 7) ^ rotr(w[j-15], 18) ^ (w[j-15] >>> 3);
        var s1 = rotr(w[j-2], 17) ^ rotr(w[j-2], 19) ^ (w[j-2] >>> 10);
        w[j] = (w[j-16] + s0 + w[j-7] + s1) | 0;
      }
      var a = H[0], b = H[1], c = H[2], d = H[3], e = H[4], f = H[5], g = H[6], h = H[7];
      for (var k = 0; k < 64; k++) {
        var S1 = rotr(e, 6) ^ rotr(e, 11) ^ rotr(e, 25);
        var ch = (e & f) ^ (~e & g);
        var temp1 = (h + S1 + ch + K[k] + w[k]) | 0;
        var S0 = rotr(a, 2) ^ rotr(a, 13) ^ rotr(a, 22);
        var maj = (a & b) ^ (a & c) ^ (b & c);
        var temp2 = (S0 + maj) | 0;
        h = g; g = f; f = e; e = (d + temp1) | 0; d = c; c = b; b = a; a = (temp1 + temp2) | 0;
      }
      H[0] = (H[0] + a) | 0; H[1] = (H[1] + b) | 0; H[2] = (H[2] + c) | 0; H[3] = (H[3] + d) | 0;
      H[4] = (H[4] + e) | 0; H[5] = (H[5] + f) | 0; H[6] = (H[6] + g) | 0; H[7] = (H[7] + h) | 0;
    }
    var out = [];
    for (var n = 0; n < 8; n++) {
      out.push((H[n] >>> 24) & 255, (H[n] >>> 16) & 255, (H[n] >>> 8) & 255, H[n] & 255);
    }
    return toHex(out);
  }

  function hmacSha256(key, text) {
    var k = utf8Bytes(key);
    if (k.length > 64) k = hexToBytes(sha256(key));
    while (k.length < 64) k.push(0);
    var oKey = [], iKey = [];
    for (var i = 0; i < 64; i++) { oKey.push(k[i] ^ 0x5c); iKey.push(k[i] ^ 0x36); }
    // 直接按字节拼接，避免字符串编码破坏哈希字节。
    var innerBytes = iKey.concat(utf8Bytes(text));
    var innerHash = hexToBytes(sha256Bytes(innerBytes));
    var outerBytes = oKey.concat(innerHash);
    return sha256Bytes(outerBytes);
  }
  function bytesToHex(bytes) { return toHex(bytes); }
  function hexToBytes(hex) {
    var out = [];
    for (var i = 0; i < hex.length; i += 2) out.push(parseInt(hex.substr(i, 2), 16));
    return out;
  }
  function sha256Bytes(bytes) {
    // 通过 latin1 字符串无法保留任意字节，直接复用 sha256 的 UTF-8 输入路径不适用；
    // 这里实现与 sha256(str) 相同的字节级算法。
    var data = bytes.slice();
    var len = data.length;
    var bitLenHi = Math.floor(len / 536870912), bitLenLo = (len * 8) >>> 0;
    data.push(0x80);
    while (data.length % 64 !== 56) data.push(0);
    data.push((bitLenHi >>> 24) & 255, (bitLenHi >>> 16) & 255, (bitLenHi >>> 8) & 255, bitLenHi & 255,
      (bitLenLo >>> 24) & 255, (bitLenLo >>> 16) & 255, (bitLenLo >>> 8) & 255, bitLenLo & 255);
    var K = [
      0x428a2f98,0x71374491,0xb5c0fbcf,0xe9b5dba5,0x3956c25b,0x59f111f1,0x923f82a4,0xab1c5ed5,
      0xd807aa98,0x12835b01,0x243185be,0x550c7dc3,0x72be5d74,0x80deb1fe,0x9bdc06a7,0xc19bf174,
      0xe49b69c1,0xefbe4786,0x0fc19dc6,0x240ca1cc,0x2de92c6f,0x4a7484aa,0x5cb0a9dc,0x76f988da,
      0x983e5152,0xa831c66d,0xb00327c8,0xbf597fc7,0xc6e00bf3,0xd5a79147,0x06ca6351,0x14292967,
      0x27b70a85,0x2e1b2138,0x4d2c6dfc,0x53380d13,0x650a7354,0x766a0abb,0x81c2c92e,0x92722c85,
      0xa2bfe8a1,0xa81a664b,0xc24b8b70,0xc76c51a3,0xd192e819,0xd6990624,0xf40e3585,0x106aa070,
      0x19a4c116,0x1e376c08,0x2748774c,0x34b0bcb5,0x391c0cb3,0x4ed8aa4a,0x5b9cca4f,0x682e6ff3,
      0x748f82ee,0x78a5636f,0x84c87814,0x8cc70208,0x90befffa,0xa4506ceb,0xbef9a3f7,0xc67178f2
    ];
    var H = [0x6a09e667,0xbb67ae85,0x3c6ef372,0xa54ff53a,0x510e527f,0x9b05688c,0x1f83d9ab,0x5be0cd19];
    function rotr(x, n) { return (x >>> n) | (x << (32 - n)); }
    for (var off = 0; off < data.length; off += 64) {
      var w = new Array(64);
      for (var i = 0; i < 16; i++) w[i] = (data[off+i*4] << 24) | (data[off+i*4+1] << 16) | (data[off+i*4+2] << 8) | data[off+i*4+3];
      for (var j = 16; j < 64; j++) {
        var s0 = rotr(w[j-15], 7) ^ rotr(w[j-15], 18) ^ (w[j-15] >>> 3);
        var s1 = rotr(w[j-2], 17) ^ rotr(w[j-2], 19) ^ (w[j-2] >>> 10);
        w[j] = (w[j-16] + s0 + w[j-7] + s1) | 0;
      }
      var a = H[0], b = H[1], c = H[2], d = H[3], e = H[4], f = H[5], g = H[6], h = H[7];
      for (var k = 0; k < 64; k++) {
        var S1 = rotr(e, 6) ^ rotr(e, 11) ^ rotr(e, 25);
        var ch = (e & f) ^ (~e & g);
        var temp1 = (h + S1 + ch + K[k] + w[k]) | 0;
        var S0 = rotr(a, 2) ^ rotr(a, 13) ^ rotr(a, 22);
        var maj = (a & b) ^ (a & c) ^ (b & c);
        var temp2 = (S0 + maj) | 0;
        h = g; g = f; f = e; e = (d + temp1) | 0; d = c; c = b; b = a; a = (temp1 + temp2) | 0;
      }
      H[0] = (H[0] + a) | 0; H[1] = (H[1] + b) | 0; H[2] = (H[2] + c) | 0; H[3] = (H[3] + d) | 0;
      H[4] = (H[4] + e) | 0; H[5] = (H[5] + f) | 0; H[6] = (H[6] + g) | 0; H[7] = (H[7] + h) | 0;
    }
    var out = [];
    for (var n = 0; n < 8; n++) out.push((H[n] >>> 24) & 255, (H[n] >>> 16) & 255, (H[n] >>> 8) & 255, H[n] & 255);
    return toHex(out);
  }

  // ---------- Native bridge ----------
  var seq = 0;
  var pending = {};
  function nativeCall(method, payload) {
    return new Promise(function (resolve, reject) {
      var id = 'n' + (++seq);
      pending[id] = { resolve: resolve, reject: reject };
      var line = '__IDJ_NATIVE__' + JSON.stringify({ id: id, method: method, payload: payload || {} });
      try { console.log(line); } catch (_) {}
      // 非 WebView 环境（例如本地 Node 自测）由外部注入处理器。
      if (G.__idjNativeHandler) {
        Promise.resolve().then(function () { return G.__idjNativeHandler(method, payload || {}); })
          .then(function (r) { G.__idjNativeResolve(id, true, r, ''); })
          .catch(function (e) { G.__idjNativeResolve(id, false, null, String((e && e.message) || e)); });
      }
    });
  }
  G.__idjNativeResolve = function (id, ok, data, err) {
    var p = pending[id];
    if (!p) return;
    delete pending[id];
    if (ok) p.resolve(data); else p.reject(new Error(err || 'native error'));
  };

  // ---------- host object ----------
  var memStore = {};
  function storageGet(key) {
    try {
      var raw = G.localStorage ? G.localStorage.getItem('idj:' + key) : memStore[key];
      if (raw == null) return undefined;
      return JSON.parse(raw);
    } catch (_) { return memStore[key]; }
  }
  function storageSet(key, val) {
    memStore[key] = val;
    try {
      if (G.localStorage) G.localStorage.setItem('idj:' + key, JSON.stringify(val));
    } catch (_) {}
  }

  function parseHtml(html) {
    if (!NativeDOMParser) throw new Error('DOMParser unavailable');
    var doc = new NativeDOMParser().parseFromString(String(html || ''), 'text/html');
    function wrap(node, isDoc) {
      return {
        select: function (sel) {
          try { return Array.prototype.slice.call(node.querySelectorAll(sel)).map(function (n) { return wrap(n, false); }); }
          catch (_) { return []; }
        },
        attr: function (name) {
          try { return node.getAttribute ? node.getAttribute(name) : null; } catch (_) { return null; }
        },
        outerHtml: function () {
          try {
            if (isDoc) return doc.documentElement ? doc.documentElement.outerHTML : '';
            return node.outerHTML || '';
          } catch (_) { return ''; }
        },
        html: function () {
          try {
            if (isDoc) return doc.documentElement ? doc.documentElement.innerHTML : '';
            return node.innerHTML || '';
          } catch (_) { return ''; }
        },
        text: function () {
          try { return (isDoc ? (doc.body && doc.body.textContent) : node.textContent) || ''; } catch (_) { return ''; }
        },
      };
    }
    return wrap(doc, true);
  }

  G.host = {
    http: {
      request: function (opt) {
        opt = opt || {};
        return nativeCall('http', {
          url: String(opt.url || ''),
          method: String(opt.method || 'GET').toUpperCase(),
          headers: opt.headers || {},
          body: opt.body == null ? '' : String(opt.body),
          timeoutMs: Number(opt.timeout || 15000),
          redirect: opt.redirect !== false,
        });
      },
      get: function (url, headers) {
        return G.host.http.request({ url: url, method: 'GET', headers: headers || {} });
      },
      allowed: function () { return true; },
    },
    url: {
      resolve: function (base, rel) {
        try { return new URL(String(rel || ''), String(base || '')).href; } catch (_) { return String(rel || ''); }
      },
    },
    error: function (code, message, extra) {
      var msg = String(message || code || 'plugin error');
      var params = extra && typeof extra === 'object' && extra.params ? extra.params : extra;
      if (params && typeof params === 'object') {
        msg = msg.replace(/\{([A-Za-z0-9_]+)\}/g, function (m, k) {
          return params[k] == null ? m : String(params[k]);
        });
      }
      var e = new Error(msg);
      e.code = code;
      return e;
    },
    log: function () {
      try { console.log.apply(console, ['[idj]'].concat(Array.prototype.slice.call(arguments))); } catch (_) {}
    },
    html: { parse: parseHtml },
    storage: { get: storageGet, set: storageSet },
    settings: { get: function () { return null; } },
    codec: {
      base64Decode: function (s) {
        try { return atob(String(s || '')); } catch (_) { return ''; }
      },
      base64Encode: function (s) {
        try { return btoa(String(s || '')); } catch (_) { return ''; }
      },
    },
    crypto: {
      md5: md5,
      sha1: sha1,
      sha256: sha256,
      hmac: function (alg, key, text) {
        var a = String(alg || '').toLowerCase().replace(/[^a-z0-9]/g, '');
        if (a === 'sha256' || a === 'hmacsha256') return hmacSha256(key, text);
        throw new Error('unsupported hmac ' + alg);
      },
      randomHex: function (n) {
        var count = Math.max(0, Number(n) || 16);
        var out = '';
        if (G.crypto && G.crypto.getRandomValues) {
          var arr = new Uint8Array(count);
          G.crypto.getRandomValues(arr);
          for (var i = 0; i < arr.length; i++) out += arr[i].toString(16).padStart(2, '0');
          return out;
        }
        for (var j = 0; j < count; j++) out += Math.floor(Math.random() * 256).toString(16).padStart(2, '0');
        return out;
      },
      aes: function () { throw new Error('AES crypto is not available in this runtime'); },
    },
  };

  // ---------- plugin loader / invoker ----------
  G.__idjPlugins = G.__idjPlugins || {};
  G.__idjDefine = function (id, factory) {
    G.__idjPlugins[id] = factory();
  };
  G.__idjCall = async function (id, method, args) {
    var p = G.__idjPlugins[id];
    if (!p) throw new Error('片源脚本尚未加载');
    if (typeof p[method] !== 'function') throw new Error('该片源不支持 ' + method);
    return await p[method](args || {});
  };
  // 统一在 evaluateJavascript 的同一执行环境里调用，避免异步 JS 桥接触发
  // 部分 WebView 实现里的隔离上下文。
  // 每个调用使用独立结果槽，允许同时搜索多个已启用片源而互不覆盖。
  G.__idjResults = {};
  G.__idjInvoke = function (id, method, args, reqId) {
    var key = reqId == null ? '__single' : String(reqId);
    function setResult(r) {
      G.__idjResults[key] = r;
      if (reqId == null) G.__idjResult = r;
    }
    setResult({ done: false });
    Promise.resolve()
      .then(function () { return G.__idjCall(id, method, args || {}); })
      .then(function (value) {
        var payload;
        try { payload = JSON.stringify(value === undefined ? null : value); }
        catch (_) { payload = 'null'; }
        setResult({ done: true, ok: true, payload: payload });
      })
      .catch(function (e) {
        setResult({
          done: true,
          ok: false,
          error: String((e && e.message) || e),
          code: (e && e.code) || '',
        });
      });
    return true;
  };
})(typeof globalThis !== 'undefined' ? globalThis : this);