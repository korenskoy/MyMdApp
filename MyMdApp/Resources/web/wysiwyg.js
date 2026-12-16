(function () {
  'use strict';

  const container = document.getElementById('editor');
  const hasWebkit = !!(window.webkit && window.webkit.messageHandlers);
  const cdnBase = new URL('vendor/vditor', window.location.href).href;

  let vditor = null;
  let currentTheme = { isDark: false, language: 'en' };
  let currentBaseDir = '';
  let currentLanguage = '';
  let lastSynced = '';
  let readyToEdit = false;
  let initializing = false;
  let suppressMutations = false;
  let observer = null;
  let syncTimer = null;
  let themeReinitPending = false;

  window.__mymdErrors = [];
  window.addEventListener('error', function (event) {
    window.__mymdErrors.push(String(event.message || event));
  });

  function post(name, payload) {
    if (!hasWebkit || !window.webkit.messageHandlers[name]) return;
    try {
      window.webkit.messageHandlers[name].postMessage(payload);
    } catch (e) {
      // ignore
    }
  }

  // ---- Paths ----

  function normalizePath(path) {
    const parts = String(path || '').split('/');
    const stack = [];
    for (const part of parts) {
      if (part === '' || part === '.') continue;
      if (part === '..') {
        if (stack.length) stack.pop();
        continue;
      }
      stack.push(part);
    }
    return '/' + stack.join('/');
  }

  function joinPath(baseDir, relative) {
    if (!baseDir) return normalizePath(relative);
    return normalizePath(baseDir.replace(/\/+$/, '') + '/' + relative);
  }

  function toLocalURL(absPath) {
    return 'mymd-file://' + normalizePath(absPath).split('/').map(function (part) {
      return encodeURIComponent(part);
    }).join('/');
  }

  function escapeMarkdownPath(path) {
    return String(path).split('/').map(function (part) {
      return encodeURIComponent(part).replace(/[!'()*]/g, function (ch) {
        return '%' + ch.charCodeAt(0).toString(16).toUpperCase();
      });
    }).join('/');
  }

  function encodeImagesForEditor(markdown, baseDir) {
    if (!baseDir || !markdown) return markdown || '';
    const base = normalizePath(baseDir);
    return markdown.replace(/(!\[[^\]]*\]\(\s*)(<[^>]+>|[^)\s]+)/g, function (match, prefix, dest) {
      let raw = dest;
      if (raw.charAt(0) === '<' && raw.charAt(raw.length - 1) === '>') {
        raw = raw.slice(1, -1);
      }
      if (!raw || raw.startsWith('mymd-file:')) return match;
      if (/^[a-z][a-z0-9+.-]*:/i.test(raw)) return match;
      let clean = raw.split('#')[0].split('?')[0];
      try { clean = decodeURIComponent(clean); } catch (e) { /* keep as is */ }
      const abs = clean.charAt(0) === '/' ? normalizePath(clean) : joinPath(base, clean);
      return prefix + toLocalURL(abs);
    });
  }

  function decodeImagesFromEditor(markdown, baseDir) {
    if (!markdown) return '';
    const base = baseDir ? normalizePath(baseDir) : '';
    const prefix = base && base !== '/' ? base + '/' : '/';
    return markdown.replace(/mymd-file:\/\/[^\s)"'<>]+/g, function (url) {
      let path;
      try {
        path = decodeURIComponent(url.slice('mymd-file://'.length));
      } catch (e) {
        return url;
      }
      path = normalizePath(path);
      if (base && path === base) return '.';
      if (base && path.indexOf(prefix) === 0) return escapeMarkdownPath(path.slice(prefix.length));
      return escapeMarkdownPath(path);
    });
  }

  function currentMarkdownOutput() {
    if (!vditor) return '';
    return decodeImagesFromEditor(vditor.getValue(), currentBaseDir);
  }

  // ---- Theme ----

  function applyToolbarTitles() {
    const buttons = document.querySelectorAll('.vditor-toolbar button[data-type]');
    for (const button of buttons) {
      const label = button.getAttribute('aria-label');
      if (!label) continue;
      const title = label.replace(/\s*<([^<>]+)>\s*$/, ' ($1)').trim();
      if (title) button.setAttribute('title', title);
    }
  }

  function applyThemeVars(theme) {
    const next = theme || {};
    currentTheme = next;
    const root = document.documentElement;
    const map = {
      '--mymd-bg': next.bg,
      '--mymd-surface': next.surface,
      '--mymd-text': next.text,
      '--mymd-secondary': next.secondary,
      '--mymd-accent': next.accent,
      '--mymd-accent-soft': next.accentSoft,
      '--mymd-border': next.border,
      '--mymd-code-bg': next.codeBg,
      '--mymd-selection': next.selection,
      '--mymd-font': next.fontFamily,
      '--mymd-font-size': (next.fontSize != null ? next.fontSize + 'px' : undefined),
      '--mymd-mono': next.monoFamily,
      '--mymd-syn-keyword': next.synKeyword,
      '--mymd-syn-string': next.synString,
      '--mymd-syn-number': next.synNumber,
      '--mymd-syn-comment': next.synComment,
      '--mymd-syn-tag': next.synTag,
      '--mymd-syn-attr': next.synAttr,
      '--mymd-syn-function': next.synFunction,
      '--mymd-syn-meta': next.synMeta
    };
    for (const key of Object.keys(map)) {
      if (map[key] !== undefined && map[key] !== null) {
        root.style.setProperty(key, map[key]);
      }
    }
    root.setAttribute('data-theme', next.isDark ? 'dark' : 'light');
    root.setAttribute('lang', next.language === 'ru' ? 'ru' : 'en');
  }

  // ---- Sync ----

  function scheduleSync() {
    if (!vditor || !readyToEdit || suppressMutations || initializing) return;
    if (syncTimer) clearTimeout(syncTimer);
    syncTimer = setTimeout(function () {
      syncTimer = null;
      syncNow();
    }, 180);
  }

  function syncNow() {
    if (!vditor || !readyToEdit || suppressMutations || initializing) return;
    let value;
    try {
      value = currentMarkdownOutput();
    } catch (e) {
      return;
    }
    if (value === lastSynced) return;
    lastSynced = value;
    post('wysiwygChange', { markdown: value });
  }

  function installObserver() {
    if (observer) observer.disconnect();
    const root = document.querySelector('.vditor-ir') || document.querySelector('.vditor');
    if (!root || !window.MutationObserver) return;
    observer = new MutationObserver(function () {
      if (!readyToEdit || suppressMutations || initializing) return;
      scheduleSync();
    });
    observer.observe(root, {
      childList: true,
      subtree: true,
      characterData: true,
      attributes: true,
      attributeFilter: ['class', 'data-type', 'data-tag', 'data-value', 'contenteditable']
    });
  }

  // ---- Vditor lifecycle ----

  function initVditor(payload) {
    const data = payload || {};
    if (data.theme) applyThemeVars(data.theme);
    currentBaseDir = data.baseDir || '';
    currentLanguage = currentTheme.language === 'ru' ? 'ru_RU' : 'en_US';
    initializing = true;
    readyToEdit = false;
    lastSynced = '';

    const source = data.value || '';
    const initial = encodeImagesForEditor(source, currentBaseDir);

    try {
      vditor = new Vditor('editor', {
        mode: 'ir',
        value: initial,
        cdn: cdnBase,
        lang: currentLanguage,
        icon: 'ant',
        cache: { enable: false },
        undoDelay: 400,
        counter: { enable: false },
        outline: { enable: false },
        resize: { enable: false },
        toolbar: [
          'headings', 'bold', 'italic', 'strike', '|',
          'list', 'ordered-list', 'check', 'outdent', 'indent', '|',
          'quote', 'line', 'code', 'inline-code', 'link', 'table', '|',
          'undo', 'redo'
        ],
        toolbarConfig: { hide: false, pin: true },
        preview: {
          delay: 160,
          math: { engine: 'KaTeX' }
        },
        input: function () {
          scheduleSync();
        },
        after: function () {
          initializing = false;
          readyToEdit = true;
          try {
            lastSynced = currentMarkdownOutput();
          } catch (e) {
            lastSynced = source;
          }
          try {
            vditor.clearStack();
          } catch (e) {
            // history is best-effort
          }
          applyToolbarTitles();
          suppressMutations = true;
          installObserver();
          setTimeout(function () {
            suppressMutations = false;
          }, 120);
          post('editorReady', { value: lastSynced });
        }
      });
    } catch (e) {
      initializing = false;
      window.__mymdErrors.push('init: ' + String(e && e.message ? e.message : e));
      post('wysiwygError', { message: String(e && e.stack ? e.stack : e) });
    }
  }

  window.mymdInit = function (payload) {
    if (vditor) {
      window.mymdSetValue(payload);
      return;
    }
    initVditor(payload);
  };

  window.mymdSetValue = function (payload) {
    const data = payload || {};
    if (!vditor) {
      initVditor(data);
      return;
    }
    if (data.baseDir !== undefined) currentBaseDir = data.baseDir || '';
    const value = data.value || '';
    let existing = null;
    try { existing = currentMarkdownOutput(); } catch (e) { existing = null; }
    if (existing === value) {
      lastSynced = existing;
      return;
    }
    suppressMutations = true;
    if (syncTimer) {
      clearTimeout(syncTimer);
      syncTimer = null;
    }
    try {
      vditor.setValue(encodeImagesForEditor(value, currentBaseDir), true);
    } catch (e) {
      window.__mymdErrors.push('setValue: ' + String(e && e.message ? e.message : e));
    }
    setTimeout(function () {
      readyToEdit = true;
      try {
        lastSynced = currentMarkdownOutput();
      } catch (e) {
        lastSynced = value;
      }
      suppressMutations = false;
    }, 140);
  };

  window.mymdApplyTheme = function (payload) {
    const theme = payload || {};
    const previousLanguage = currentLanguage;
    applyThemeVars(theme);
    const nextLanguage = theme.language === 'ru' ? 'ru_RU' : 'en_US';
    if (!vditor || initializing || nextLanguage === previousLanguage || themeReinitPending) return;
    themeReinitPending = true;
    suppressMutations = true;
    let value = '';
    try { value = currentMarkdownOutput(); } catch (e) { value = ''; }
    if (observer) {
      observer.disconnect();
      observer = null;
    }
    if (syncTimer) {
      clearTimeout(syncTimer);
      syncTimer = null;
    }
    const baseDir = currentBaseDir;
    readyToEdit = false;
    try { vditor.destroy(); } catch (e) { /* ignore */ }
    vditor = null;
    container.innerHTML = '';
    const themeSnapshot = currentTheme;
    themeReinitPending = false;
    setTimeout(function () {
      suppressMutations = false;
      initVditor({ value: value, baseDir: baseDir, theme: themeSnapshot });
    }, 30);
  };

  window.mymdFormat = function (kind, arg) {
    if (!vditor || !readyToEdit) return;
    try { vditor.focus(); } catch (e) { /* ignore */ }
    const triggerSyncSoon = function () {
      syncNow();
      setTimeout(syncNow, 180);
    };

    if (kind === 'heading') {
      const level = Number(arg) || 0;
      const btn = document.querySelector('.vditor-toolbar button[data-type="headings"]');
      if (!btn) return;
      let targetLevel = level;
      if (targetLevel === 0) {
        const selection = window.getSelection();
        let node = selection && selection.anchorNode ? selection.anchorNode : null;
        if (node && node.nodeType === 3) node = node.parentElement;
        const heading = node && node.closest ? node.closest('h1,h2,h3,h4,h5,h6') : null;
        if (!heading) return;
        targetLevel = parseInt(heading.tagName.slice(1), 10) || 0;
        if (!targetLevel) return;
      }
      btn.dispatchEvent(new MouseEvent('mouseenter', { bubbles: true }));
      btn.click();
      const panel = btn.parentElement ? btn.parentElement.querySelector('.vditor-hint') : null;
      const option = panel ? panel.querySelector('button[data-tag="h' + targetLevel + '"]') : null;
      if (option) option.click();
      triggerSyncSoon();
      return;
    }

    const map = {
      bold: 'bold',
      italic: 'italic',
      strikethrough: 'strike',
      inlineCode: 'inline-code',
      bulletList: 'list',
      numberedList: 'ordered-list',
      taskList: 'check',
      quote: 'quote',
      link: 'link',
      image: 'link',
      codeBlock: 'code',
      table: 'table',
      horizontalRule: 'line'
    };
    const type = map[kind];
    if (!type) return;
    const button = document.querySelector('.vditor-toolbar button[data-type="' + type + '"]');
    if (button) button.click();
    triggerSyncSoon();
  };

  window.mymdHistory = function (which) {
    if (!vditor || !readyToEdit) return;
    const button = document.querySelector('.vditor-toolbar button[data-type="' + which + '"]');
    if (!button) return;
    button.click();
    syncNow();
    setTimeout(syncNow, 180);
  };

  window.mymdGetValue = function () {
    return currentMarkdownOutput();
  };

  window.mymdIsReady = function () {
    return !!vditor && readyToEdit;
  };

  // Vditor toolbar clicks mutate the DOM synchronously; sync right after the
  // click handler finishes instead of waiting for the MutationObserver debounce.
  document.addEventListener('click', function (event) {
    const target = event.target;
    if (!target || !target.closest) return;
    if (target.closest('.vditor-toolbar')) {
      syncNow();
      setTimeout(syncNow, 180);
    }
  });

  // Keep local image previews clickable-safe and stop Vditor from uploading dropped
  // files to a server: intercept file drops so the browser doesn't navigate away.
  document.addEventListener('dragover', function (event) {
    if (event.dataTransfer && Array.prototype.indexOf.call(event.dataTransfer.types || [], 'Files') !== -1) {
      event.preventDefault();
    }
  }, true);
  document.addEventListener('drop', function (event) {
    if (event.dataTransfer && event.dataTransfer.files && event.dataTransfer.files.length) {
      event.preventDefault();
    }
  }, true);

  post('pageReady', true);
})();
