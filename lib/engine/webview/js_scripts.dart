import 'dart:convert';

/// Generator skrip JavaScript yang diinjeksi ke WebView.
///
/// Setiap modul adalah satu metode statis sehingga mudah diuji dan ditambah.
/// Nilai dinamis wajib dimasukkan lewat [jsonEncode], tidak pernah lewat
/// interpolasi string mentah.
abstract final class JsScripts {
  /// Nama handler Dart untuk hasil pemilihan elemen.
  static const String pickerHandler = 'onSelectorPicked';

  /// Satu kali lintasan: nilai pengganti tidak dipindai ulang, sehingga isi
  /// password yang mengandung teks mirip placeholder tidak bisa menyisip.
  static String _template(String body, Map<String, Object?> values) {
    return body.replaceAllMapped(RegExp(r'__([A-Z][A-Z_]*)__'), (m) {
      final key = m.group(1)!;
      if (!values.containsKey(key)) return m.group(0)!;
      return jsonEncode(values[key]);
    });
  }

  /// Nama handler Dart untuk sesi habis (HTTP 401/403).
  static const String authExpiredHandler = 'onAuthExpired';

  /// Nama handler Dart untuk notifikasi dari web (Notification API & DOM).
  static const String webNotificationHandler = 'onWebNotification';

  /// Nama handler Dart saat pengguna mengirim form login secara manual.
  static const String loginCaptureHandler = 'onLoginSubmitted';

  /// Nama handler Dart saat pengguna mengetuk/memfokuskan input login.
  static const String loginFocusHandler = 'onLoginFieldFocused';

  /// Modul anti-idle: menimpa `visibilityState`/`hidden`, menelan event
  /// `visibilitychange`, dan mengirim event sintetis ringan tiap 45-75 detik.
  /// Jalankan pada AT_DOCUMENT_START.
  static String antiIdle() => _idleSource;

  /// Hook fetch/XHR: status 401 (atau 403 pada URL yang cocok
  /// [forbiddenUrlPattern]) memanggil handler `onAuthExpired`. Respons asli
  /// tidak diubah. Jalankan pada AT_DOCUMENT_START.
  static String authExpiredHook({
    String handler = authExpiredHandler,
    String? forbiddenUrlPattern,
  }) =>
      _template(_authHookSource, <String, Object?>{
        'HANDLER': handler,
        'FORBIDDEN_PATTERN': forbiddenUrlPattern,
      });

  /// Override `window.Notification` agar selalu berizin `'granted'` dan
  /// meneruskan setiap `new Notification(title, options)` ke handler Dart
  /// `onWebNotification`. Jalankan pada AT_DOCUMENT_START.
  static String notificationOverride({String handler = webNotificationHandler}) =>
      _template(_notifOverrideSource, <String, Object?>{'HANDLER': handler});

  /// Memasang `MutationObserver` dengan debounce [debounceMs] ms pada elemen
  /// [selector]. Mengirim perubahan teks ke handler `onWebNotification`.
  static String domObserver({
    required String selector,
    String handler = webNotificationHandler,
    int debounceMs = 500,
  }) =>
      _template(_domObserverSource, <String, Object?>{
        'SELECTOR': selector,
        'HANDLER': handler,
        'DEBOUNCE': debounceMs,
      });

  /// Kumpulan skrip AT_DOCUMENT_START untuk satu profil situs.
  static List<String> documentStartScripts({String? forbiddenUrlPattern}) =>
      <String>[
        antiIdle(),
        authExpiredHook(forbiddenUrlPattern: forbiddenUrlPattern),
        notificationOverride(),
      ];

  /// Mengembalikan `true`/`false` apakah [selector] ada di DOM.
  static String hasElement(String selector) => _template(
        r'''(function(){try{return !!document.querySelector(__SELECTOR__);}catch(e){return false;}})();''',
        <String, Object?>{'SELECTOR': selector},
      );

  /// Mendeteksi halaman tamu / belum masuk (Moodle SPADA Home saat sesi habis)
  /// sebelum form login terbuka, beserta URL tautan `Masuk` yang valid.
  static const String detectMoodleGuestState = r'''
(function () {
  try {
    var mCfg = window.M && window.M.cfg;
    var uid = mCfg && mCfg.userId != null ? Number(mCfg.userId) : 0;
    var sess = mCfg && typeof mCfg.sesskey === 'string' ? mCfg.sesskey.trim() : '';
    var hasLogout = !!document.querySelector('.usermenu .userbutton, a[href*="logout.php"], #nav-notification-popover-container');
    if (hasLogout || (sess.length > 0 && uid > 0)) {
      return { guest: false };
    }
    var loginLink = document.querySelector('.logininfo a[href*="login/index.php"], .usermenu .login a[href*="login/index.php"], nav a[href*="/login/index.php"], header a[href*="/login/index.php"]');
    var hasNotLoggedIn = !!(document.body && document.body.classList && document.body.classList.contains('notloggedin'));
    if (loginLink || hasNotLoggedIn) {
      return { guest: true, loginUrl: loginLink ? loginLink.href : null };
    }
    return { guest: false };
  } catch (e) {
    return { guest: false };
  }
})();
''';

  /// Pengisian form SPA-safe memakai native value setter lalu event `input`
  /// dan `change`. Seluruh nilai dikodekan dengan [jsonEncode]. Hanya field
  /// yang ditunjuk yang disentuh; input hidden (CSRF) dibiarkan utuh.
  /// Hasil: string JSON `{ok, reason?, csrfPresent, hiddenCount, totpFilled}`.
  static String autoFill({
    required String usernameSelector,
    required String passwordSelector,
    required String username,
    required String password,
    String? totpSelector,
    String? totpCode,
  }) =>
      _template(_autoFillSource, <String, Object?>{
        'USER_SEL': usernameSelector,
        'PASS_SEL': passwordSelector,
        'USERNAME': username,
        'PASSWORD': password,
        'TOTP_SEL': totpSelector,
        'TOTP': totpCode,
      });

  /// Memantau submit form login manual dan fokus input login agar aplikasi
  /// dapat menampilkan saran atau menawarkan simpan kredensial.
  static String loginInteractionHook({
    required String usernameSelector,
    required String passwordSelector,
    required String submitSelector,
    String captureHandler = loginCaptureHandler,
    String focusHandler = loginFocusHandler,
  }) =>
      _template(_loginHookSource, <String, Object?>{
        'USER_SEL': usernameSelector,
        'PASS_SEL': passwordSelector,
        'SUBMIT_SEL': submitSelector,
        'CAPTURE_HANDLER': captureHandler,
        'FOCUS_HANDLER': focusHandler,
      });

  /// Klik tombol submit; jika tidak ada/dinonaktifkan, `form.requestSubmit()`.
  /// Hasil: string JSON `{ok, via?}`.
  static String submitLogin({
    required String submitSelector,
    required String passwordSelector,
  }) =>
      _template(_submitSource, <String, Object?>{
        'SUBMIT_SEL': submitSelector,
        'PASS_SEL': passwordSelector,
      });

  /// Modul selector picker interaktif. Idempoten: memanggilnya lagi hanya
  /// mengaktifkan kembali picker yang sudah terpasang.
  ///
  /// Perilaku: memblokir klik/submit agar halaman tidak bernavigasi, menyorot
  /// elemen yang disentuh, membuat CSS selector unik, lalu mengirim objek
  /// `{selector, tag, type, sampleText, matches, origin}` ke handler Dart.
  /// Nilai input tidak pernah dikirim.
  static String selectorPicker({String handler = pickerHandler}) =>
      _template(_pickerSource, <String, Object?>{'HANDLER': handler});

  /// Mengaktifkan/menonaktifkan picker (mode navigasi bebas saat nonaktif).
  static String pickerSetActive(bool active) =>
      'window.__wvPicker && window.__wvPicker.setActive(${jsonEncode(active)});';

  static const String _idleSource = r'''
(function () {
  if (window.__wvIdle) return;
  window.__wvIdle = true;
  function def(obj, prop, value) {
    try { Object.defineProperty(obj, prop, { get: function () { return value; }, configurable: true }); } catch (e) {}
  }
  def(document, 'visibilityState', 'visible');
  def(document, 'webkitVisibilityState', 'visible');
  def(document, 'hidden', false);
  def(document, 'webkitHidden', false);
  try { document.hasFocus = function () { return true; }; } catch (e) {}
  ['visibilitychange', 'webkitvisibilitychange'].forEach(function (n) {
    window.addEventListener(n, function (e) { e.stopImmediatePropagation(); }, true);
    document.addEventListener(n, function (e) { e.stopImmediatePropagation(); }, true);
  });
  function rnd(a, b) { return a + Math.random() * (b - a); }
  var rawHiddenDesc = null;
  try { rawHiddenDesc = Object.getOwnPropertyDescriptor(Document.prototype, 'hidden'); } catch (e) {}
  function isNativeHidden() {
    try { return !!(rawHiddenDesc && rawHiddenDesc.get && rawHiddenDesc.get.call(document)); } catch (e) { return false; }
  }
  function tick() {
    try {
      if (!isNativeHidden()) {
        var x = 120 + Math.floor(rnd(0, 60)), y = 160 + Math.floor(rnd(0, 60));
        document.dispatchEvent(new MouseEvent('mousemove', { bubbles: true, clientX: x, clientY: y }));
        document.dispatchEvent(new KeyboardEvent('keydown', { key: 'Shift', code: 'ShiftLeft', bubbles: true }));
        document.dispatchEvent(new KeyboardEvent('keyup', { key: 'Shift', code: 'ShiftLeft', bubbles: true }));
      }
    } catch (e) {}
    setTimeout(tick, rnd(120000, 180000));
  }
  setTimeout(tick, rnd(120000, 180000));
})();
''';

  static const String _authHookSource = r'''
(function () {
  if (window.__wvAuthHook) return;
  window.__wvAuthHook = true;
  var HANDLER = __HANDLER__;
  var PATTERN = __FORBIDDEN_PATTERN__;
  var re = null;
  try { if (PATTERN) re = new RegExp(PATTERN, 'i'); } catch (e) {}
  var last = 0;
  function report(status, url) {
    var u = String(url || '').split('#')[0].split('?')[0];
    if (status !== 401 && !(status === 403 && re && re.test(u))) return;
    var now = Date.now();
    if (now - last < 5000) return;
    last = now;
    if (window.flutter_inappwebview && window.flutter_inappwebview.callHandler) {
      window.flutter_inappwebview.callHandler(HANDLER, { status: status, url: u, origin: window.location.origin });
    }
  }
  var originalFetch = window.fetch;
  if (typeof originalFetch === 'function') {
    window.fetch = function (input, init) {
      var url = (input && input.url) || input;
      return originalFetch.apply(this, arguments).then(function (res) {
        try { report(res.status, res.url || url); } catch (e) {}
        return res;
      });
    };
  }
  var xhrOpen = XMLHttpRequest.prototype.open;
  var xhrSend = XMLHttpRequest.prototype.send;
  XMLHttpRequest.prototype.open = function (method, url) {
    this.__wvUrl = url;
    return xhrOpen.apply(this, arguments);
  };
  XMLHttpRequest.prototype.send = function () {
    var x = this;
    x.addEventListener('loadend', function () {
      try { report(x.status, x.responseURL || x.__wvUrl); } catch (e) {}
    });
    return xhrSend.apply(this, arguments);
  };
})();
''';

  static const String _notifOverrideSource = r'''
(function () {
  if (window.__wvNotifOverride) return;
  window.__wvNotifOverride = true;
  var HANDLER = __HANDLER__;
  function WebVaultNotification(title, options) {
    var opts = options || {};
    this.title = String(title || '');
    this.body = opts.body != null ? String(opts.body) : '';
    this.tag = opts.tag != null ? String(opts.tag) : '';
    this.icon = opts.icon != null ? String(opts.icon) : '';
    this.data = opts.data;
    this.close = function () {};
    this.addEventListener = function () {};
    this.removeEventListener = function () {};
    var payload = {
      title: this.title,
      body: this.body,
      tag: opts.tag != null ? String(opts.tag) : null,
      icon: opts.icon != null ? String(opts.icon) : null,
      timestamp: opts.timestamp || Date.now(),
      targetUrl: window.location.href,
      origin: window.location.origin
    };
    if (window.flutter_inappwebview && window.flutter_inappwebview.callHandler) {
      window.flutter_inappwebview.callHandler(HANDLER, payload);
    }
  }
  try {
    Object.defineProperty(WebVaultNotification, 'permission', {
      get: function () { return 'granted'; },
      configurable: true
    });
  } catch (e) { WebVaultNotification.permission = 'granted'; }
  WebVaultNotification.requestPermission = function (cb) {
    if (typeof cb === 'function') { try { cb('granted'); } catch (e) {} }
    return Promise.resolve('granted');
  };
  try {
    Object.defineProperty(window, 'Notification', {
      value: WebVaultNotification,
      writable: true,
      configurable: true
    });
  } catch (e) { window.Notification = WebVaultNotification; }
})();
''';

  static const String _domObserverSource = r'''
(function () {
  var SEL = __SELECTOR__;
  var HANDLER = __HANDLER__;
  var DEBOUNCE = __DEBOUNCE__;
  if (!SEL) return;
  if (window.__wvDomObs && window.__wvDomObsSelector === SEL) return;
  if (window.__wvDomObs) { try { window.__wvDomObs.disconnect(); } catch (e) {} }
  window.__wvDomObsSelector = SEL;

  var timer = null;
  var lastText = null;
  function readText(el) {
    return String(el.innerText || el.textContent || '').replace(/\s+/g, ' ').trim();
  }
  function attach(el) {
    lastText = readText(el);
    var obs = new MutationObserver(function () {
      if (timer) clearTimeout(timer);
      timer = setTimeout(function () {
        var text = readText(el);
        if (text === lastText) return;
        lastText = text;
        if (!text || text === '0') return;
        if (window.flutter_inappwebview && window.flutter_inappwebview.callHandler) {
          window.flutter_inappwebview.callHandler(HANDLER, {
            title: document.title || 'Pembaruan halaman',
            body: text.slice(0, 240),
            tag: 'dom_observer',
            timestamp: Date.now(),
            targetUrl: window.location.href,
            origin: window.location.origin
          });
        }
      }, DEBOUNCE);
    });
    obs.observe(el, { childList: true, subtree: true, characterData: true });
    window.__wvDomObs = obs;
  }

  try {
    var target = document.querySelector(SEL);
    if (target) { attach(target); return; }
    var root = document.body || document.documentElement;
    if (!root) return;
    var waiter = new MutationObserver(function () {
      var found = document.querySelector(SEL);
      if (found) { waiter.disconnect(); attach(found); }
    });
    waiter.observe(root, { childList: true, subtree: true });
    window.__wvDomObs = waiter;
  } catch (e) {}
})();
''';

  static const String _autoFillSource = r'''
(function () {
  var USER_SEL = __USER_SEL__, PASS_SEL = __PASS_SEL__, TOTP_SEL = __TOTP_SEL__;
  var USERNAME = __USERNAME__, PASSWORD = __PASSWORD__, TOTP = __TOTP__;
  try {
    var setter = Object.getOwnPropertyDescriptor(window.HTMLInputElement.prototype, 'value').set;
    function fill(el, v) {
      el.focus();
      setter.call(el, v);
      el.dispatchEvent(new Event('input', { bubbles: true }));
      el.dispatchEvent(new Event('change', { bubbles: true }));
    }
    var u = document.querySelector(USER_SEL);
    var p = document.querySelector(PASS_SEL);
    if (!u || !p) return JSON.stringify({ ok: false, reason: 'field_missing' });
    var form = p.form || u.form;
    var hidden = form ? form.querySelectorAll('input[type=hidden]') : [];
    var csrfPresent = false, csrfEmpty = false;
    Array.prototype.forEach.call(hidden, function (h) {
      if (/token|csrf|nonce|sesskey/i.test(h.name || '')) {
        csrfPresent = true;
        if (!h.value) csrfEmpty = true;
      }
    });
    if (csrfEmpty) return JSON.stringify({ ok: false, reason: 'csrf_empty' });
    fill(u, USERNAME);
    fill(p, PASSWORD);
    var totpFilled = false;
    if (TOTP !== null && TOTP_SEL) {
      var t = document.querySelector(TOTP_SEL);
      if (t) { fill(t, TOTP); totpFilled = true; }
    }
    return JSON.stringify({ ok: true, csrfPresent: csrfPresent, hiddenCount: hidden.length, totpFilled: totpFilled });
  } catch (e) {
    return JSON.stringify({ ok: false, reason: 'exception' });
  }
})();
''';

  static const String _submitSource = r'''
(function () {
  try {
    window.__wvAutoSubmitting = true;
    setTimeout(function () { window.__wvAutoSubmitting = false; }, 1500);
    var btn = document.querySelector(__SUBMIT_SEL__);
    var pw = document.querySelector(__PASS_SEL__);
    var form = (pw && pw.form) || (btn && btn.form);
    if (btn && !btn.disabled) { btn.click(); return JSON.stringify({ ok: true, via: 'click' }); }
    if (form) {
      if (form.requestSubmit) form.requestSubmit(); else form.submit();
      return JSON.stringify({ ok: true, via: 'form' });
    }
    window.__wvAutoSubmitting = false;
    return JSON.stringify({ ok: false });
  } catch (e) {
    window.__wvAutoSubmitting = false;
    return JSON.stringify({ ok: false });
  }
})();
''';

  static const String _loginHookSource = r'''
(function () {
  if (window.__wvLoginHook) return;
  window.__wvLoginHook = true;
  var USER_SEL = __USER_SEL__, PASS_SEL = __PASS_SEL__, SUBMIT_SEL = __SUBMIT_SEL__;
  var CAPTURE = __CAPTURE_HANDLER__, FOCUS = __FOCUS_HANDLER__;
  var lastSentAt = 0;

  function queryOne(root, sel) {
    if (!sel) return null;
    try { return (root || document).querySelector(sel); } catch (e) { return null; }
  }
  function findFields(form) {
    var pw = queryOne(form, PASS_SEL) || queryOne(form, 'input[type="password"]') ||
      queryOne(document, PASS_SEL) || queryOne(document, 'input[type="password"]');
    if (!pw) return null;
    var scope = form || pw.form || document;
    var user = queryOne(scope, USER_SEL) || queryOne(document, USER_SEL) ||
      queryOne(scope, 'input[type="text"],input[type="email"],input[type="tel"],input:not([type])');
    return { user: user, pw: pw, form: form || pw.form || (user && user.form) };
  }
  function emitCapture(form) {
    if (window.__wvAutoSubmitting) return;
    var now = Date.now();
    if (now - lastSentAt < 400) return;
    var f = findFields(form);
    if (!f || !f.user || !f.pw) return;
    var u = String(f.user.value || '').trim();
    var p = String(f.pw.value || '');
    if (!u || !p) return;
    lastSentAt = now;
    if (window.flutter_inappwebview && window.flutter_inappwebview.callHandler) {
      window.flutter_inappwebview.callHandler(CAPTURE, {
        username: u,
        password: p,
        origin: window.location.origin
      });
    }
  }
  window.addEventListener('submit', function (e) {
    emitCapture(e.target);
  }, true);
  window.addEventListener('click', function (e) {
    var t = e.target;
    if (!t || !t.closest) return;
    var btn = (SUBMIT_SEL && t.closest(SUBMIT_SEL)) || t.closest('button[type="submit"],input[type="submit"]');
    if (btn) emitCapture(btn.form);
  }, true);
  window.addEventListener('focusin', function (e) {
    if (window.__wvAutoSubmitting) return;
    var el = e.target;
    if (!el || el.tagName !== 'INPUT') return;
    var type = (el.getAttribute('type') || 'text').toLowerCase();
    var isPw = type === 'password' || (PASS_SEL && el.matches && el.matches(PASS_SEL));
    var isUser = (USER_SEL && el.matches && el.matches(USER_SEL)) ||
      (el.form && queryOne(el.form, 'input[type="password"]') && (type === 'text' || type === 'email' || type === 'tel'));
    if (!isPw && !isUser) return;
    if (window.flutter_inappwebview && window.flutter_inappwebview.callHandler) {
      window.flutter_inappwebview.callHandler(FOCUS, {
        fieldType: isPw ? 'password' : 'username',
        origin: window.location.origin
      });
    }
  }, true);
})();
''';

  static const String _pickerSource = r'''
(function () {
  var HANDLER = __HANDLER__;
  if (window.__wvPicker) { window.__wvPicker.setActive(true); return; }
  var active = true;

  var box = document.createElement('div');
  box.setAttribute('data-wv-picker', '1');
  box.style.cssText = 'position:fixed;z-index:2147483647;pointer-events:none;' +
    'border:2px solid #e53935;background:rgba(229,57,53,.18);' +
    'box-sizing:border-box;display:none;';
  (document.body || document.documentElement).appendChild(box);

  function esc(s) {
    if (window.CSS && CSS.escape) return CSS.escape(s);
    return String(s).replace(/[^a-zA-Z0-9_\-]/g, function (c) { return '\\' + c; });
  }
  function count(sel) {
    try { return document.querySelectorAll(sel).length; } catch (e) { return 0; }
  }
  function uniq(sel) { return count(sel) === 1; }
  function stableClass(c) {
    return c && c.length < 40 &&
      !/\d{3,}/.test(c) &&
      !/^(active|focus|focused|hover|open|opened|show|shown|hidden|disabled|selected|is-|has-|ng-|js-)/i.test(c);
  }
  function quote(v) { return '"' + String(v).replace(/(["\\])/g, '\\$1') + '"'; }

  function build(el) {
    var tag = el.tagName.toLowerCase();
    if (el.id) {
      var byId = '#' + esc(el.id);
      if (uniq(byId)) return byId;
    }
    var attrs = ['name', 'data-testid', 'data-test', 'data-region', 'aria-label', 'placeholder', 'title'];
    for (var i = 0; i < attrs.length; i++) {
      var v = el.getAttribute(attrs[i]);
      if (v && v.length < 80) {
        var s = tag + '[' + attrs[i] + '=' + quote(v) + ']';
        if (uniq(s)) return s;
      }
    }
    var classes = Array.prototype.filter.call(el.classList || [], stableClass).slice(0, 3);
    if (classes.length) {
      var cs = tag + '.' + classes.map(esc).join('.');
      if (uniq(cs)) return cs;
    }
    var path = [];
    var cur = el;
    while (cur && cur.nodeType === 1 && cur !== document.documentElement) {
      var seg = cur.tagName.toLowerCase();
      if (cur.id && uniq('#' + esc(cur.id))) {
        path.unshift('#' + esc(cur.id));
        break;
      }
      var parent = cur.parentElement;
      if (parent) {
        var same = Array.prototype.filter.call(parent.children, function (x) {
          return x.tagName === cur.tagName;
        });
        if (same.length > 1) seg += ':nth-of-type(' + (same.indexOf(cur) + 1) + ')';
      }
      path.unshift(seg);
      var joined = path.join(' > ');
      if (uniq(joined)) return joined;
      cur = parent;
    }
    return path.join(' > ');
  }

  function targetOf(e) {
    var t = e.target;
    if (t && t.nodeType === 3) t = t.parentElement;
    if (!t || t === box || t.nodeType !== 1) return null;
    var interactive = t.closest && t.closest('button,a,input,select,textarea,label,[role="button"]');
    return interactive || t;
  }
  function highlight(el) {
    var r = el.getBoundingClientRect();
    box.style.display = 'block';
    box.style.left = r.left + 'px';
    box.style.top = r.top + 'px';
    box.style.width = r.width + 'px';
    box.style.height = r.height + 'px';
  }
  function swallow(e) {
    if (!active) return;
    e.preventDefault();
    e.stopPropagation();
    e.stopImmediatePropagation();
  }

  // Hanya menyorot; tidak memanggil preventDefault agar klik tetap terbentuk.
  function onTouch(e) {
    if (!active) return;
    var el = targetOf(e);
    if (el) highlight(el);
  }
  ['touchstart', 'pointerdown'].forEach(function (n) {
    window.addEventListener(n, onTouch, { capture: true, passive: true });
  });

  ['mousedown', 'mouseup', 'auxclick', 'dblclick', 'contextmenu', 'submit'].forEach(function (n) {
    window.addEventListener(n, swallow, true);
  });

  window.addEventListener('click', function (e) {
    if (!active) return;
    swallow(e);
    var el = targetOf(e);
    if (!el) return;
    highlight(el);
    var sel = build(el);
    var tag = el.tagName.toLowerCase();
    var isField = tag === 'input' || tag === 'textarea' || tag === 'select';
    var payload = {
      selector: sel,
      tag: tag,
      type: el.getAttribute('type'),
      sampleText: isField ? '' : String(el.innerText || el.textContent || '').trim().slice(0, 40),
      matches: count(sel),
      origin: window.location.origin
    };
    if (window.flutter_inappwebview && window.flutter_inappwebview.callHandler) {
      window.flutter_inappwebview.callHandler(HANDLER, payload);
    }
  }, true);

  var originalOpen = window.open;
  window.open = function () { return active ? null : originalOpen.apply(window, arguments); };

  window.__wvPicker = {
    setActive: function (v) {
      active = !!v;
      if (!active) box.style.display = 'none';
    }
  };
})();
''';
}

