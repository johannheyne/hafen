/* Hafen one-pager — theme toggle, screenshot placeholders, section tracking, reveal.
   Vanilla JS, no dependencies, no network requests. */
(function () {
  'use strict';

  var root = document.documentElement;
  var STORE = 'hafen-theme';
  var mql = window.matchMedia ? window.matchMedia('(prefers-color-scheme: dark)') : null;

  /* ---------- Theme: auto | light | dark ---------- */
  function resolve(pref) {
    if (pref === 'light' || pref === 'dark') return pref;
    return mql && mql.matches ? 'dark' : 'light';
  }

  function applyTheme(pref, persist) {
    root.setAttribute('data-theme-pref', pref);
    root.setAttribute('data-theme', resolve(pref));
    if (persist) {
      try {
        if (pref === 'auto') localStorage.removeItem(STORE);
        else localStorage.setItem(STORE, pref);
      } catch (e) { /* private mode: ignore */ }
    }
    var buttons = document.querySelectorAll('[data-set-theme]');
    for (var i = 0; i < buttons.length; i++) {
      var on = buttons[i].getAttribute('data-set-theme') === pref;
      buttons[i].setAttribute('aria-checked', on ? 'true' : 'false');
      buttons[i].tabIndex = on ? 0 : -1;
    }
    var meta = document.querySelectorAll('meta[name="theme-color"]');
    var colour = resolve(pref) === 'dark' ? '#0b141c' : '#f4f1ea';
    for (var j = 0; j < meta.length; j++) meta[j].setAttribute('content', colour);
    updateLabels();
  }

  var toggle = document.querySelector('.theme-toggle');
  if (toggle) {
    toggle.addEventListener('click', function (e) {
      var b = e.target.closest('[data-set-theme]');
      if (b) applyTheme(b.getAttribute('data-set-theme'), true);
    });
    // radiogroup keyboard pattern: arrows move + select
    toggle.addEventListener('keydown', function (e) {
      if (['ArrowLeft', 'ArrowRight', 'ArrowUp', 'ArrowDown'].indexOf(e.key) < 0) return;
      e.preventDefault();
      var items = Array.prototype.slice.call(toggle.querySelectorAll('[data-set-theme]'));
      var idx = items.indexOf(document.activeElement);
      if (idx < 0) idx = 0;
      var next = items[(idx + (e.key === 'ArrowLeft' || e.key === 'ArrowUp' ? -1 : 1) + items.length) % items.length];
      next.focus();
      applyTheme(next.getAttribute('data-set-theme'), true);
    });
  }

  if (mql) {
    var onSystemChange = function () {
      if (root.getAttribute('data-theme-pref') === 'auto') applyTheme('auto', false);
    };
    if (mql.addEventListener) mql.addEventListener('change', onSystemChange);
    else if (mql.addListener) mql.addListener(onSystemChange);
  }

  // Keep tabs in sync
  window.addEventListener('storage', function (e) {
    if (e.key === STORE && !root.hasAttribute('data-theme-query')) applyTheme(e.newValue === 'light' || e.newValue === 'dark' ? e.newValue : 'auto', false);
  });

  /* ---------- Screenshot placeholders ---------- */
  var SVG_NS = 'http://www.w3.org/2000/svg';

  function el(tag, cls, text) {
    var n = document.createElement(tag);
    if (cls) n.className = cls;
    if (text) n.textContent = text;
    return n;
  }

  function buildPlaceholder(fig) {
    var ph = fig.querySelector('.shot-ph');
    if (!ph || ph.childNodes.length) return;
    var name = fig.getAttribute('data-shot');

    var bar = el('div', 'ph-bar');
    bar.appendChild(el('i')); bar.appendChild(el('i')); bar.appendChild(el('i'));
    bar.appendChild(el('span', '', 'Hafen'));

    var body = el('div', 'ph-body');
    var side = el('div', 'ph-side');
    for (var i = 0; i < 9; i++) side.appendChild(el('b'));

    var main = el('div', 'ph-main');
    var svg = document.createElementNS(SVG_NS, 'svg');
    svg.setAttribute('class', 'ph-cross');
    svg.setAttribute('viewBox', '0 0 100 100');
    svg.setAttribute('preserveAspectRatio', 'none');
    [[0, 0, 100, 100], [100, 0, 0, 100]].forEach(function (c) {
      var l = document.createElementNS(SVG_NS, 'line');
      l.setAttribute('x1', c[0]); l.setAttribute('y1', c[1]);
      l.setAttribute('x2', c[2]); l.setAttribute('y2', c[3]);
      svg.appendChild(l);
    });
    main.appendChild(svg);

    var label = el('div', 'ph-label');
    label.appendChild(el('strong', '', 'Screenshot pending'));
    var file = el('span', 'ph-file');
    file.setAttribute('data-file', name);
    label.appendChild(file);
    label.appendChild(el('small', '', 'screenshots/ · 2720 × 1660 px'));
    main.appendChild(label);

    body.appendChild(side);
    body.appendChild(main);
    ph.appendChild(bar);
    ph.appendChild(body);
    updatePlaceholderLabel(fig);
  }

  function updatePlaceholderLabel(fig) {
    var f = fig.querySelector('.ph-file');
    if (f) f.textContent = fig.getAttribute('data-shot') + '-' + root.getAttribute('data-theme') + '.png';
  }

  // An <img> that already failed before this script ran (or whose onerror was missed)
  function checkImage(img) {
    var fig = img.closest('.shot');
    var cls = img.classList.contains('shot-dark') ? 'no-dark' : 'no-light';
    if (img.complete && img.currentSrc && img.naturalWidth === 0) fig.classList.add(cls);
    img.addEventListener('error', function () { fig.classList.add(cls); });
    img.addEventListener('load', function () { fig.classList.remove(cls); });
  }

  function updateLabels() {
    var figs = document.querySelectorAll('.shot');
    for (var i = 0; i < figs.length; i++) updatePlaceholderLabel(figs[i]);
  }

  var shots = document.querySelectorAll('.shot');
  for (var s = 0; s < shots.length; s++) {
    buildPlaceholder(shots[s]);
    var imgs = shots[s].querySelectorAll('img');
    for (var k = 0; k < imgs.length; k++) checkImage(imgs[k]);
  }

  /* ---------- Section tracking in the nav ---------- */
  var links = document.querySelectorAll('.nav a[href^="#"]');
  if ('IntersectionObserver' in window && links.length) {
    var byId = {};
    for (var n = 0; n < links.length; n++) byId[links[n].getAttribute('href').slice(1)] = links[n];
    var navObs = new IntersectionObserver(function (entries) {
      entries.forEach(function (en) {
        if (!en.isIntersecting) return;
        for (var m = 0; m < links.length; m++) links[m].removeAttribute('aria-current');
        var a = byId[en.target.id];
        if (a) a.setAttribute('aria-current', 'true');
      });
    }, { rootMargin: '-45% 0px -50% 0px' });
    Object.keys(byId).forEach(function (id) {
      var sec = document.getElementById(id);
      if (sec) navObs.observe(sec);
    });
  }

  /* ---------- Reveal on scroll ---------- */
  var reduce = window.matchMedia && window.matchMedia('(prefers-reduced-motion: reduce)').matches;
  if (!reduce && !root.classList.contains('static') && 'IntersectionObserver' in window) {
    var targets = document.querySelectorAll('.section-head, .section-body > *, .dl-inner');
    var revObs = new IntersectionObserver(function (entries) {
      entries.forEach(function (en) {
        if (en.isIntersecting) { en.target.classList.add('is-in'); revObs.unobserve(en.target); }
      });
    }, { rootMargin: '0px 0px -8% 0px', threshold: 0.04 });
    for (var r = 0; r < targets.length; r++) {
      var t = targets[r];
      // Already on screen at load: show immediately, no animation
      var box = t.getBoundingClientRect();
      if (box.top < window.innerHeight) continue;
      t.classList.add('reveal');
      revObs.observe(t);
    }
  }

  applyTheme(root.getAttribute('data-theme-pref') || 'auto', false);

  /* ---------- Hero title: fit every line to the full width ---------- */
  var heroTitle = document.getElementById('hero-title');
  if (heroTitle && heroTitle.querySelector('.fit-line')) {
    var mobileTitle = window.matchMedia('(max-width: 720px)');
    var fitTitle = function () {
      var lines = heroTitle.querySelectorAll('.fit-line');
      for (var i = 0; i < lines.length; i++) {
        var line = lines[i];
        var avail = line.parentElement.clientWidth;
        line.style.fontSize = '100px';
        var w = line.getBoundingClientRect().width;
        line.style.fontSize = (w > 0 && avail > 0) ? (100 * avail / w * 0.995) + 'px' : '';
      }
      /* On mobile the icon + "Just a harbour" lockup also spans the full width. */
      var top = heroTitle.querySelector('.t-top');
      if (top) {
        if (mobileTitle.matches) {
          var topAvail = top.parentElement.clientWidth;
          top.style.width = 'fit-content';
          top.style.fontSize = '100px';
          var tw = top.getBoundingClientRect().width;
          top.style.width = '';
          top.style.fontSize = (tw > 0 && topAvail > 0) ? (100 * topAvail / tw * 0.995) + 'px' : '';
        } else {
          top.style.fontSize = '';
        }
      }
    };
    fitTitle();
    if (document.fonts && document.fonts.ready) document.fonts.ready.then(fitTitle);
    var fitTimer;
    window.addEventListener('resize', function () {
      cancelAnimationFrame(fitTimer);
      fitTimer = requestAnimationFrame(fitTitle);
    });
  }

  /* ---------- Screenshot zoom (FLIP: grows from the thumbnail) ---------- */
  var frames = document.querySelectorAll('.shot-frame');
  var zoomReduce = window.matchMedia ? window.matchMedia('(prefers-reduced-motion: reduce)') : null;
  var zoom = null; /* { el, pic, frame, closing } */

  function shownImg(frame) {
    var shot = frame.closest('.shot');
    var dark = root.getAttribute('data-theme') === 'dark';
    if (shot.classList.contains(dark ? 'no-dark' : 'no-light')) return null;
    return frame.querySelector(dark ? '.shot-dark' : '.shot-light');
  }

  function fitRect(ratio, img) {
    var m = Math.max(16, Math.min(window.innerWidth, window.innerHeight) * 0.04);
    var w = Math.min(window.innerWidth - 2 * m, (window.innerHeight - 2 * m) * ratio);
    if (img.naturalWidth) w = Math.min(w, img.naturalWidth);
    var h = w / ratio;
    return { left: (window.innerWidth - w) / 2, top: (window.innerHeight - h) / 2, width: w, height: h };
  }

  function flipFrom(src, dst) {
    var s = src.width / dst.width;
    return {
      transform: 'translate(' + (src.left - dst.left) + 'px,' + (src.top - dst.top) + 'px) scale(' + s + ')',
      radius: (10 / s) + 'px'
    };
  }

  function openZoom(frame) {
    if (zoom) return;
    var img = shownImg(frame);
    if (!img) return;
    var src = frame.getBoundingClientRect();
    var dst = fitRect(src.width / src.height, img);
    var start = flipFrom(src, dst);

    var el = document.createElement('div');
    el.className = 'zoom';
    el.setAttribute('role', 'dialog');
    el.setAttribute('aria-modal', 'true');
    el.setAttribute('aria-label', img.alt || 'Screenshot');
    el.tabIndex = -1;
    var pic = document.createElement('img');
    pic.className = 'zoom-img';
    pic.src = img.currentSrc || img.src;
    pic.alt = img.alt;
    pic.style.left = dst.left + 'px';
    pic.style.top = dst.top + 'px';
    pic.style.width = dst.width + 'px';
    pic.style.height = dst.height + 'px';
    pic.style.transform = start.transform;
    pic.style.borderRadius = start.radius;
    el.appendChild(pic);
    document.body.appendChild(el);

    frame.classList.add('is-zoomed');
    zoom = { el: el, pic: pic, frame: frame, closing: false };
    el.getBoundingClientRect(); /* commit the start state */
    el.classList.add('is-open');
    pic.style.transform = '';
    pic.style.borderRadius = '10px';
    el.focus({ preventScroll: true });

    el.addEventListener('click', closeZoom);
    window.addEventListener('keydown', onZoomKey, true);
    window.addEventListener('scroll', closeZoom, { passive: true });
    window.addEventListener('resize', closeZoom);
  }

  function closeZoom() {
    if (!zoom || zoom.closing) return;
    var z = zoom;
    z.closing = true;
    window.removeEventListener('keydown', onZoomKey, true);
    window.removeEventListener('scroll', closeZoom);
    window.removeEventListener('resize', closeZoom);

    var dst = z.pic.getBoundingClientRect();
    var end = flipFrom(z.frame.getBoundingClientRect(), dst);
    z.el.classList.remove('is-open');
    z.pic.style.transform = end.transform;
    z.pic.style.borderRadius = end.radius;

    var done = function () {
      if (!z.el.parentNode) return;
      z.el.parentNode.removeChild(z.el);
      z.frame.classList.remove('is-zoomed');
      if (zoom === z) zoom = null;
    };
    if (zoomReduce && zoomReduce.matches) { done(); }
    else {
      z.pic.addEventListener('transitionend', function (e) { if (e.propertyName === 'transform') done(); });
      setTimeout(done, 600);
    }
    z.frame.focus({ preventScroll: true });
  }

  function onZoomKey(e) {
    if (e.key === 'Escape' || e.key === 'Enter' || e.key === ' ' || e.key === 'Tab') {
      e.preventDefault();
      closeZoom();
    }
  }

  for (var f = 0; f < frames.length; f++) {
    (function (frame) {
      frame.tabIndex = 0;
      frame.setAttribute('role', 'button');
      frame.setAttribute('aria-label', 'Enlarge screenshot');
      frame.addEventListener('click', function () { openZoom(frame); });
      frame.addEventListener('keydown', function (e) {
        if (e.key === 'Enter' || e.key === ' ') { e.preventDefault(); openZoom(frame); }
      });
    })(frames[f]);
  }
})();
