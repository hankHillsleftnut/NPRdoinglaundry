/* Retrospect home page: the motion field, the waitlist, the code check.
   Settings live in config.js. Nothing here talks to any server except
   API_BASE, and only to send an email address or look up a code. */
(function () {
  'use strict';
  var CFG = window.RETRO_SITE || {};
  var API = String(CFG.API_BASE || '').replace(/\/+$/, '');
  var STORE = /^https:\/\//.test(CFG.APP_STORE_URL || '') ? CFG.APP_STORE_URL : '';
  var $ = function (id) { return document.getElementById(id); };
  var reduced = window.matchMedia('(prefers-reduced-motion: reduce)');

  /* ───────────── The field ─────────────
     Ink dots on paper. With the camera off, the pointer (or a slow drift when
     nothing moves) leaves the imprint. With the camera on, movement in front of
     it does. Camera frames are drawn to a small canvas in this tab, compared
     with the frame before, and thrown away. They are never stored or sent. */
  var field = $('field');
  var ctx = field.getContext('2d');
  var BG = 'rgb(232,226,214)', INK = '27,22,18', TAU = Math.PI * 2, THRESH = 12;
  var gw = 320, gh = 240, portrait = false;
  var scale = 1, offX = 0, offY = 0, half = 0, radius = 1;
  var proc = document.createElement('canvas');
  var pctx = proc.getContext('2d', { willReadFrequently: true });
  var art = document.createElement('canvas'), actx = art.getContext('2d');
  var trail = document.createElement('canvas'), tctx = trail.getContext('2d');
  var video = document.createElement('video');
  video.muted = true; video.playsInline = true;
  var prevGray = null, stream = null, camOn = false, rafId = 0;
  var artMix = 1;                 // 1 = resting dot grid fully shown, 0 = camera mode
  var ptr = null, lastPtr = null, lastMove = 0, t0 = performance.now();

  function dot(c, x, y) { c.beginPath(); c.arc(offX + x * scale + half, offY + y * scale + half, radius, 0, TAU); c.fill(); }

  function resize() {
    var dpr = Math.min(window.devicePixelRatio || 1, 2);
    field.width = Math.round(field.clientWidth * dpr);
    field.height = Math.round(field.clientHeight * dpr);
    portrait = field.clientHeight > field.clientWidth;
    if (portrait) {
      var cell = 4.5 * dpr;
      gw = Math.max(1, Math.round(field.width / cell));
      gh = Math.max(1, Math.round(field.height / cell));
    } else { gw = 320; gh = 240; }
    proc.width = gw; proc.height = gh; prevGray = null;
    scale = portrait ? field.width / gw : Math.max(field.width / gw, field.height / gh);
    offX = (field.width - gw * scale) / 2; offY = (field.height - gh * scale) / 2;
    half = scale / 2; radius = half * 0.95;
    art.width = trail.width = field.width; art.height = trail.height = field.height;
    actx.fillStyle = 'rgba(' + INK + ',0.045)';
    for (var y = 0; y < gh; y++) for (var x = 0; x < gw; x++) dot(actx, x, y);
    lastPtr = null;
    paint();
  }

  function paint() {
    ctx.fillStyle = BG; ctx.fillRect(0, 0, field.width, field.height);
    ctx.globalAlpha = 0.09 + 0.91 * artMix; ctx.drawImage(art, 0, 0); ctx.globalAlpha = 1;
    ctx.drawImage(trail, 0, 0);
  }

  function fade(amount) {
    tctx.globalCompositeOperation = 'destination-out';
    tctx.fillStyle = 'rgba(0,0,0,' + amount + ')';
    tctx.fillRect(0, 0, trail.width, trail.height);
    tctx.globalCompositeOperation = 'source-over';
  }

  /* A soft round stamp of dots around a canvas point. */
  function stamp(px, py, cells, peak) {
    var cx = (px - offX) / scale, cy = (py - offY) / scale;
    var x0 = Math.max(0, Math.floor(cx - cells)), x1 = Math.min(gw - 1, Math.ceil(cx + cells));
    var y0 = Math.max(0, Math.floor(cy - cells)), y1 = Math.min(gh - 1, Math.ceil(cy + cells));
    for (var y = y0; y <= y1; y++) for (var x = x0; x <= x1; x++) {
      var d = Math.hypot(x + 0.5 - cx, y + 0.5 - cy) / cells;
      if (d >= 1) continue;
      var a = peak * (1 - d) * (1 - d);
      if (a < 0.004) continue;
      tctx.fillStyle = 'rgba(' + INK + ',' + a.toFixed(3) + ')';
      dot(tctx, x, y);
    }
  }

  function ambient(now) {
    fade(0.03);
    if (ptr && lastPtr && (ptr.x !== lastPtr.x || ptr.y !== lastPtr.y)) {
      var dx = ptr.x - lastPtr.x, dy = ptr.y - lastPtr.y;
      var steps = Math.min(24, Math.max(1, Math.ceil(Math.hypot(dx, dy) / (scale * 3))));
      for (var i = 1; i <= steps; i++) stamp(lastPtr.x + dx * i / steps, lastPtr.y + dy * i / steps, 9, 0.16);
    }
    if (ptr) lastPtr = { x: ptr.x, y: ptr.y };
    // Nothing moving for a while: a slow drift keeps the page alive.
    if (now - lastMove > 2500) {
      var t = (now - t0) / 1000;
      var x = field.width * (0.5 + 0.38 * Math.sin(t * 0.21 + 1.3) + 0.06 * Math.sin(t * 0.9));
      var y = field.height * (0.5 + 0.34 * Math.sin(t * 0.16) + 0.05 * Math.cos(t * 0.7));
      stamp(x, y, 14, 0.035);
    }
  }

  function camera() {
    if (video.readyState < 2) return;
    pctx.save(); pctx.scale(-1, 1);
    if (portrait && video.videoWidth) {
      var vw = video.videoWidth, vh = video.videoHeight, s = Math.max(gw / vw, gh / vh);
      var dw = vw * s, dh = vh * s;
      pctx.drawImage(video, -(gw - dw) / 2 - dw, (gh - dh) / 2, dw, dh);
    } else { pctx.drawImage(video, -gw, 0, gw, gh); }
    pctx.restore();
    var data = pctx.getImageData(0, 0, gw, gh).data;
    fade(0.035);
    var next = prevGray || new Float32Array(gw * gh);
    for (var y = 0; y < gh; y++) for (var x = 0; x < gw; x++) {
      var i = y * gw + x, p = i * 4;
      var gray = data[p] * 0.299 + data[p + 1] * 0.587 + data[p + 2] * 0.114;
      if (prevGray) {
        var diff = Math.abs(gray - prevGray[i]);
        if (diff > THRESH) {
          tctx.fillStyle = 'rgba(' + INK + ',' + (0.03 + Math.min(1, (diff - THRESH) / 55) * 0.05) + ')';
          dot(tctx, x, y);
        }
      }
      next[i] = gray;
    }
    prevGray = next;
  }

  function frame(now) {
    rafId = 0;
    if (document.hidden) return;
    var target = camOn ? 0 : 1;
    artMix += (target - artMix) * 0.08;
    if (Math.abs(target - artMix) < 0.002) artMix = target;
    if (camOn) camera(); else ambient(now);
    paint();
    run();
  }
  function run() { if (!rafId && (camOn || !reduced.matches)) rafId = requestAnimationFrame(frame); }

  window.addEventListener('resize', resize);
  document.addEventListener('visibilitychange', run);
  reduced.addEventListener('change', function () { tctx.clearRect(0, 0, trail.width, trail.height); paint(); run(); });
  window.addEventListener('pointermove', function (e) {
    var r = field.getBoundingClientRect(), k = field.width / r.width;
    ptr = { x: (e.clientX - r.left) * k, y: (e.clientY - r.top) * k };
    lastMove = performance.now();
  }, { passive: true });
  window.addEventListener('pointerleave', function () { lastPtr = null; });

  /* Camera: asked for only after a tap. */
  var camBtn = $('cam'), camNote = $('cam-note');
  var NOTE = 'frames never leave your device.';
  function stopCamera() {
    camOn = false;
    if (stream) { stream.getTracks().forEach(function (t) { t.stop(); }); stream = null; }
    video.srcObject = null; prevGray = null;
    tctx.clearRect(0, 0, trail.width, trail.height);
    camBtn.textContent = 'turn on camera'; camBtn.setAttribute('aria-pressed', 'false');
    if (reduced.matches) { artMix = 1; paint(); }
    run();
  }
  function startCamera() {
    camBtn.disabled = true; camNote.textContent = NOTE;
    navigator.mediaDevices.getUserMedia({ video: { facingMode: 'user', width: { ideal: 640 }, height: { ideal: 480 } }, audio: false })
      .then(function (s) { stream = s; video.srcObject = s; return video.play(); })
      .then(function () {
        prevGray = null; camOn = true;
        tctx.clearRect(0, 0, trail.width, trail.height);
        camBtn.textContent = 'turn off camera'; camBtn.setAttribute('aria-pressed', 'true');
        run();
      })
      .catch(function () {
        if (stream) { stream.getTracks().forEach(function (t) { t.stop(); }); stream = null; }
        camNote.textContent = 'the camera is off. allow it in your browser to try this.';
      })
      .then(function () { camBtn.disabled = false; });
  }
  if (navigator.mediaDevices && navigator.mediaDevices.getUserMedia) {
    $('camline').hidden = false;
    camBtn.addEventListener('click', function () { if (camOn) stopCamera(); else startCamera(); });
  }

  resize();
  lastMove = performance.now() - 2500;
  run();

  /* ───────────── Download ─────────────
     One primary on the page: Download when the listing exists, the waitlist until then. */
  var waitForm = $('wait'), email = $('email'), waitBtn = $('wait-btn'), waitMsg = $('wait-msg');
  if (STORE) {
    $('download').href = STORE; $('download').hidden = false; $('soon').hidden = true;
    waitBtn.classList.remove('btn-ink'); waitBtn.classList.add('btn-line');
  } else {
    $('soon').addEventListener('click', function () {
      say(waitMsg, 'The app is not out yet. Leave your email and we will reach out when it is your turn.');
      email.focus();
    });
  }

  function say(el, text, bad) { el.textContent = text; el.classList.toggle('bad', !!bad); }

  /* Answers: { ok, status, body }. status 0 means the request never got through. */
  function call(path, options) {
    var ctl = new AbortController();
    var timer = setTimeout(function () { ctl.abort(); }, 15000);
    options = options || {}; options.signal = ctl.signal; options.credentials = 'omit'; options.cache = 'no-store';
    return fetch(API + path, options)
      .then(function (res) {
        return res.json().catch(function () { return null; }).then(function (body) { return { ok: res.ok, status: res.status, body: body }; });
      })
      .catch(function () { return { ok: false, status: 0, body: null }; })
      .then(function (r) { clearTimeout(timer); return r; });
  }

  /* ───────────── Waitlist ───────────── */
  var EMAIL_RE = /^[^\s@]+@[^\s@]+\.[^\s@]+$/;
  var narrow = window.matchMedia('(max-width: 479px)');
  function fitPlaceholder() { email.placeholder = narrow.matches ? 'your email' : 'your@email.com'; }
  narrow.addEventListener('change', fitPlaceholder); fitPlaceholder();

  email.addEventListener('input', function () {
    waitForm.classList.toggle('typing', email.value.trim().length > 0);
    email.removeAttribute('aria-invalid');
  });
  waitForm.addEventListener('submit', function (e) {
    e.preventDefault();
    if (waitBtn.disabled) return;
    var value = email.value.trim().toLowerCase();
    if (!EMAIL_RE.test(value) || value.length > 254) {
      email.setAttribute('aria-invalid', 'true');
      say(waitMsg, 'That email does not look right. Check it and try again.', true);
      email.focus(); return;
    }
    waitBtn.disabled = true; say(waitMsg, 'Saving…');
    call('/public/waitlist', {
      method: 'POST', headers: { 'Content-Type': 'application/json' },
      body: JSON.stringify({ email: value, website: $('website').value })
    }).then(function (r) {
      waitBtn.disabled = false;
      if (r.ok && r.body && r.body.success === true) {
        waitForm.hidden = true; $('wait-done').hidden = false; $('wait-done').focus();
        return;
      }
      // Not saved. Say so, and leave what they typed where it is.
      if (r.status === 429) say(waitMsg, 'Too many tries from here. Wait a minute and try again.', true);
      else if (r.status === 0) say(waitMsg, 'That did not go through, so you are not on the list yet. Check your connection and try again.', true);
      else say(waitMsg, 'That did not save, so you are not on the list yet. Try again in a moment.', true);
    });
  });

  /* ───────────── Do you have a code? ─────────────
     Codes are 8 or 13 characters in Crockford's alphabet. Dashes and spaces are
     ignored; O reads as 0, I and L as 1. The same rule as the server. */
  var toggle = $('code-toggle'), panel = $('code-panel'), codeForm = $('code-form');
  var codeIn = $('code'), codeBtn = $('code-btn'), codeMsg = $('code-msg'), ticket = $('ticket');
  var CROCKFORD = /^[0-9A-HJKMNP-TV-Z]+$/;
  function normalise(raw) {
    var s = String(raw).toUpperCase().replace(/[\s-]/g, '').replace(/O/g, '0').replace(/[IL]/g, '1');
    return (s.length === 8 || s.length === 13) && CROCKFORD.test(s) ? s : null;
  }
  function display(code) { return code.match(/.{1,4}/g).join('-'); }

  toggle.addEventListener('click', function () {
    var open = panel.hidden;
    panel.hidden = !open; toggle.setAttribute('aria-expanded', String(open));
    if (open) codeIn.focus();
  });
  codeIn.addEventListener('input', function () { codeIn.removeAttribute('aria-invalid'); });
  codeForm.addEventListener('submit', function (e) {
    e.preventDefault();
    if (codeBtn.disabled) return;
    ticket.hidden = true;
    var code = normalise(codeIn.value);
    if (!code) {
      codeIn.setAttribute('aria-invalid', 'true');
      say(codeMsg, 'A code is 8 or 13 letters and numbers. Check it and try again.', true);
      codeIn.focus(); return;
    }
    codeBtn.disabled = true; say(codeMsg, 'Checking…');
    call('/public/invites/' + encodeURIComponent(code)).then(function (r) {
      codeBtn.disabled = false;
      var data = r.ok && r.body && r.body.data;
      if (r.status === 429) return say(codeMsg, 'Too many tries from here. Wait a minute and try again.', true);
      if (!data || typeof data.live !== 'boolean') return say(codeMsg, 'We could not check that just now. Try again in a moment.', true);
      if (!data.live) return say(codeMsg, 'We couldn\'t match that code. Check it and try again.', true);
      var from = data.face && typeof data.face.from === 'string' ? data.face.from.trim().slice(0, 40) : '';
      say(codeMsg, '');
      $('ticket-title').textContent = from ? from + ' saved you a place.' : 'A place is saved for you.';
      $('ticket-code').textContent = display(code);
      $('copy').textContent = 'Copy';
      if (STORE) {
        $('ticket-note').textContent = 'Copy your code, then get the app. It asks for the code after you install it.';
        $('ticket-store').href = STORE; $('ticket-store').hidden = false;
      } else {
        $('ticket-note').textContent = 'The app is not out yet. Your code is still good. Keep it: the app asks for it after you install it.';
      }
      ticket.hidden = false; ticket.focus();
    });
  });

  var copyTimer = 0;
  $('copy').addEventListener('click', function () {
    var btn = $('copy'), text = $('ticket-code').textContent;
    var done = function (ok) {
      btn.textContent = ok ? 'Copied' : 'Select it';
      if (!ok) { var sel = window.getSelection(), range = document.createRange(); range.selectNodeContents($('ticket-code')); sel.removeAllRanges(); sel.addRange(range); }
      clearTimeout(copyTimer); copyTimer = setTimeout(function () { btn.textContent = 'Copy'; }, 2000);
    };
    if (navigator.clipboard && navigator.clipboard.writeText) navigator.clipboard.writeText(text).then(function () { done(true); }, function () { done(false); });
    else done(false);
  });
})();
