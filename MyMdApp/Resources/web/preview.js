(function () {
  'use strict';

  const content = document.getElementById('content');
  const hasWebkit = !!(window.webkit && window.webkit.messageHandlers);

  let currentTheme = { isDark: false };
  let lastPayload = null;
  let renderSeq = 0;
  let mermaidLoading = null;

  function post(name, payload) {
    if (!hasWebkit || !window.webkit.messageHandlers[name]) return;
    try {
      window.webkit.messageHandlers[name].postMessage(payload);
    } catch (e) {
      // ignore
    }
  }

  function escapeHTML(value) {
    return String(value).replace(/[&<>"']/g, function (ch) {
      switch (ch) {
        case '&': return '&amp;';
        case '<': return '&lt;';
        case '>': return '&gt;';
        case '"': return '&quot;';
        case "'": return '&#39;';
        default: return ch;
      }
    });
  }

  function escapeAttr(value) {
    return escapeHTML(value).replace(/\n/g, ' ');
  }

  function headingSlug(text) {
    let slug = String(text || '').trim().toLowerCase()
      .replace(/[^\p{L}\p{N}\s_-]+/gu, '')
      .replace(/\s+/g, '-')
      .replace(/-+/g, '-')
      .replace(/^-+|-+$/g, '');
    if (!slug) slug = 'section';
    return slug;
  }

  function copyLabels() {
    const ru = currentTheme.language === 'ru';
    return {
      copy: ru ? 'Копировать' : 'Copy',
      copied: ru ? 'Скопировано' : 'Copied'
    };
  }

  const copyIcon = '<svg class="icon-copy" viewBox="0 0 16 16" fill="none" stroke="currentColor" stroke-width="1.35" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true"><rect x="5.5" y="5.5" width="8" height="8" rx="1.6"/><path d="M10.5 5.5V3.7A1.2 1.2 0 0 0 9.3 2.5H3.7A1.2 1.2 0 0 0 2.5 3.7v5.6a1.2 1.2 0 0 0 1.2 1.2h1.8"/></svg>';
  const checkIcon = '<svg class="icon-check" viewBox="0 0 16 16" fill="none" stroke="currentColor" stroke-width="1.7" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true"><path d="M3.4 8.3l3.1 3.1 6.1-6.8"/></svg>';

  function configureParser(md) {
    md.core.ruler.push('mymd_lines', function (state) {
      const env = state.env || {};
      const offset = env.lineOffset || 0;
      for (const token of state.tokens) {
        if (token.map && token.type !== 'inline' && token.type !== 'html_block') {
          const start = token.map[0] + offset;
          const end = Math.max(token.map[0], token.map[1] - 1) + offset;
          token.attrSet('data-line', String(start));
          token.attrSet('data-line-end', String(end));
        }
      }
    });

    md.core.ruler.push('mymd_heading_ids', function (state) {
      const used = {};
      for (let i = 0; i < state.tokens.length; i++) {
        const token = state.tokens[i];
        if (token.type !== 'heading_open') continue;
        const inline = state.tokens[i + 1];
        let text = '';
        if (inline && inline.children) {
          for (const child of inline.children) {
            if (child.type === 'text' || child.type === 'code_inline' || child.type === 'image') {
              text += child.content || '';
            } else if (child.type === 'softbreak' || child.type === 'hardbreak') {
              text += ' ';
            }
          }
        }
        if (!text && inline) text = inline.content || '';
        let slug = headingSlug(text);
        const count = used[slug] || 0;
        used[slug] = count + 1;
        if (count > 0) slug = slug + '-' + count;
        token.attrSet('id', slug);
      }
    });

    md.renderer.rules.fence = function (tokens, idx) {
      const token = tokens[idx];
      const info = token.info ? md.utils.unescapeAll(token.info).trim() : '';
      const parts = info.split(/\s+/);
      const lang = parts[0] || '';
      const lower = lang.toLowerCase();
      const lineStart = token.map ? token.map[0] + ((lastRenderOffset || 0)) : 0;
      const lineEnd = token.map ? Math.max(token.map[0], token.map[1] - 1) + ((lastRenderOffset || 0)) : lineStart;
      const raw = token.content || '';

      if (lower === 'mermaid') {
        return '<div class="mermaid-block" data-line="' + lineStart + '" data-line-end="' + lineEnd + '">' +
          '<pre class="mermaid">' + escapeHTML(raw) + '</pre></div>\n';
      }

      let highlighted;
      if (lang && window.hljs && hljs.getLanguage(lang)) {
        try {
          highlighted = hljs.highlight(raw, { language: lang, ignoreIllegals: true }).value;
        } catch (e) {
          highlighted = escapeHTML(raw);
        }
      } else {
        highlighted = escapeHTML(raw);
      }

      const langClass = lang ? ' language-' + escapeAttr(lang) : '';
      const label = lang ? '<span class="code-lang">' + escapeHTML(lang) + '</span>' : '';
      const labels = copyLabels();
      const copyButton = '<button class="code-copy" type="button" title="' + escapeAttr(labels.copy) +
        '" aria-label="' + escapeAttr(labels.copy) + '" data-copy-label="' + escapeAttr(labels.copy) +
        '" data-copied-label="' + escapeAttr(labels.copied) + '">' + copyIcon + checkIcon + '</button>';
      return '<div class="code-block" data-line="' + lineStart + '" data-line-end="' + lineEnd + '">' +
        label + copyButton + '<pre><code class="hljs' + langClass + '">' + highlighted + '</code></pre></div>\n';
    };

    return md;
  }

  let lastRenderOffset = 0;

  function installExtensions(md, extra) {
    if (extra) {
      if (window.markdownitMark) md.use(window.markdownitMark);
      if (window.markdownitDeflist) md.use(window.markdownitDeflist);
      if (window.markdownitAbbr) md.use(window.markdownitAbbr);
      if (window.markdownitIns) md.use(window.markdownitIns);
      if (window.markdownitSub) md.use(window.markdownitSub);
      if (window.markdownitSup) md.use(window.markdownitSup);
    }
    if (window.markdownitFootnote) {
      md.use(window.markdownitFootnote);
    }
    if (window.markdownitKatex && window.katex) {
      md.use(window.markdownitKatex, { throwOnError: false });
      const baseMathBlock = md.renderer.rules.math_block;
      if (baseMathBlock) {
        md.renderer.rules.math_block = function (tokens, idx, options, env, self) {
          const out = baseMathBlock(tokens, idx, options, env, self);
          const token = tokens[idx];
          const line = token.attrGet ? token.attrGet('data-line') : null;
          if (line !== null && out.indexOf('<p ') === 0) {
            const end = token.attrGet('data-line-end') || line;
            return '<p data-line="' + line + '" data-line-end="' + end + '" ' + out.slice(3);
          }
          return out;
        };
      }
    }
    return configureParser(md);
  }

  const mdGfm = installExtensions(
    window.markdownit({ html: false, linkify: true, typographer: false, breaks: false })
      .use(window.markdownitTaskLists, { enabled: true }),
    false
  );

  const mdCommonMark = installExtensions(
    window.markdownit('commonmark', { html: false, linkify: false, typographer: false })
      .use(window.markdownitTaskLists, { enabled: true }),
    false
  );

  const mdExtra = installExtensions(
    window.markdownit({ html: false, linkify: true, typographer: false, breaks: false })
      .use(window.markdownitTaskLists, { enabled: true }),
    true
  );

  function parseFrontmatter(markdown) {
    const normalized = String(markdown || '').replace(/\r\n/g, '\n');
    const lines = normalized.split('\n');
    if (lines.length < 2 || lines[0].trim() !== '---') {
      return { entries: [], body: normalized, offset: 0, closeLine: -1 };
    }
    let close = -1;
    for (let i = 1; i < lines.length; i++) {
      const t = lines[i].trim();
      if (t === '---' || t === '...') {
        close = i;
        break;
      }
    }
    if (close === -1) {
      return { entries: [], body: normalized, offset: 0, closeLine: -1 };
    }
    const entries = [];
    let current = null;
    for (let i = 1; i < close; i++) {
      const raw = lines[i];
      if (!raw.trim()) continue;
      if (/^\s/.test(raw) && current) {
        current.value += (current.value ? '\n' : '') + raw.trim();
        continue;
      }
      const match = raw.match(/^([^:#][^:]*?):(?:\s*(.*))?$/);
      if (match) {
        current = { key: match[1].trim(), value: (match[2] || '').trim() };
        entries.push(current);
      } else {
        current = { key: '', value: raw.trim() };
        entries.push(current);
      }
    }
    return { entries: entries, body: lines.slice(close + 1).join('\n'), offset: close + 1, closeLine: close };
  }

  function frontmatterHTML(entries, closeLine) {
    const rows = entries.map(function (entry) {
      return '<div class="fm-key">' + escapeHTML(entry.key) + '</div>' +
        '<div class="fm-value">' + escapeHTML(entry.value) + '</div>';
    }).join('');
    return '<details class="frontmatter" open data-line="0" data-line-end="' + closeLine + '">' +
      '<summary>Frontmatter</summary><div class="fm-grid">' + rows + '</div></details>';
  }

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

  function toLocalSchemeURL(path) {
    const normalized = normalizePath(path);
    const encoded = normalized.split('/').map(function (part) {
      return encodeURIComponent(part);
    }).join('/');
    return 'mymd-file://' + encoded;
  }

  function resolveImages(baseDir) {
    const base = normalizePath(baseDir || '');
    const images = content.querySelectorAll('img');
    images.forEach(function (img) {
      const raw = img.getAttribute('src') || '';
      if (!raw) return;
      if (/^(https?:|data:|blob:|mymd-file:)/i.test(raw)) return;
      let path;
      if (raw.startsWith('file://')) {
        try {
          path = decodeURIComponent(new URL(raw).pathname);
        } catch (e) {
          return;
        }
      } else if (/^[a-z][a-z0-9+.-]*:/i.test(raw)) {
        return;
      } else {
        let clean = raw.split('#')[0].split('?')[0];
        try {
          clean = decodeURIComponent(clean);
        } catch (e) {
          // keep as is
        }
        path = raw.startsWith('/') ? normalizePath(clean) : joinPath(base, clean);
      }
      img.setAttribute('src', toLocalSchemeURL(path));
    });
  }

  // ---- Mermaid ----

  let mermaidLib = null;

  function loadedMermaidLibrary() {
    // A heading like "# Mermaid" gets id="mermaid"; the browser then exposes that
    // heading element as window.mermaid, shadowing the library via named access.
    const candidate = window.mermaid;
    if (candidate && typeof candidate.initialize === 'function') return candidate;
    const namespace = window.__esbuild_esm_mermaid_nm && window.__esbuild_esm_mermaid_nm.mermaid;
    if (namespace && namespace.default && typeof namespace.default.initialize === 'function') return namespace.default;
    return null;
  }

  function loadMermaid() {
    const existing = loadedMermaidLibrary();
    if (existing) {
      mermaidLib = existing;
      return Promise.resolve(existing);
    }
    if (mermaidLib) return Promise.resolve(mermaidLib);
    if (!mermaidLoading) {
      mermaidLoading = new Promise(function (resolve, reject) {
        const script = document.createElement('script');
        script.src = 'vendor/mermaid.min.js';
        script.onload = function () {
          const lib = loadedMermaidLibrary();
          if (lib) {
            mermaidLib = lib;
            resolve(lib);
          } else {
            mermaidLoading = null;
            reject(new Error('Failed to load Mermaid'));
          }
        };
        script.onerror = function () {
          mermaidLoading = null;
          reject(new Error('Failed to load Mermaid'));
        };
        document.head.appendChild(script);
      });
    }
    return mermaidLoading;
  }

  async function renderMermaidBlocks() {
    const seq = renderSeq;
    const nodes = Array.from(content.querySelectorAll('.mermaid-block pre.mermaid'));
    if (!nodes.length) return;
    try {
      const mermaid = await loadMermaid();
      if (seq !== renderSeq) return;
      const variables = {
        background: currentTheme.bg,
        primaryColor: currentTheme.surface,
        primaryTextColor: currentTheme.text,
        primaryBorderColor: currentTheme.border,
        lineColor: currentTheme.secondary,
        secondaryColor: currentTheme.surface,
        tertiaryColor: currentTheme.surface,
        fontFamily: currentTheme.fontFamily || 'sans-serif',
        fontSize: '14px'
      };
      mermaid.initialize({
        startOnLoad: false,
        securityLevel: 'strict',
        theme: currentTheme.isDark ? 'dark' : 'default',
        themeVariables: variables,
        fontFamily: currentTheme.fontFamily || 'sans-serif',
        flowchart: { useMaxWidth: true },
        sequence: { useMaxWidth: true },
        gantt: { useMaxWidth: true }
      });
      for (let i = 0; i < nodes.length; i++) {
        if (seq !== renderSeq) return;
        const node = nodes[i];
        if (!node.isConnected) continue;
        const code = node.textContent || '';
        const id = 'mymd-mermaid-' + seq + '-' + i;
        try {
          const result = await mermaid.render(id, code);
          if (seq !== renderSeq || !node.isConnected) return;
          node.innerHTML = result.svg || '';
          node.setAttribute('data-processed', 'true');
          if (result.bindFunctions) result.bindFunctions(node);
          const block = node.closest('.mermaid-block');
          if (block) block.classList.add('rendered');
          scrollPointsDirty = true;
        } catch (err) {
          if (seq !== renderSeq || !node.isConnected) return;
          const block = node.closest('.mermaid-block');
          if (block) block.classList.add('rendered');
          scrollPointsDirty = true;
          node.classList.add('mermaid-error');
          node.textContent = 'Mermaid: ' + (err && err.message ? err.message : String(err));
        }
      }
    } catch (err) {
      if (seq !== renderSeq) return;
      nodes.forEach(function (node) {
        if (!node.isConnected) return;
        const block = node.closest('.mermaid-block');
        if (block) block.classList.add('rendered');
        node.classList.add('mermaid-error');
        node.textContent = 'Mermaid: ' + (err && err.message ? err.message : String(err));
      });
    }
  }

  // ---- Rendering ----

  function renderMarkdown(payload) {
    lastPayload = payload;
    const payloadData = payload || {};
    const previousLine = content.children.length > 0 ? yToLine(window.scrollY) : null;
    renderSeq += 1;
    const renderToken = renderSeq;

    const frontmatter = parseFrontmatter(payloadData.markdown || '');
    const flavor = payloadData.flavor || 'gfm';
    const parser = flavor === 'commonmark' ? mdCommonMark : (flavor === 'extra' ? mdExtra : mdGfm);
    lastRenderOffset = frontmatter.offset;

    let html = '';
    try {
      const bodyHtml = parser.render(frontmatter.body, { lineOffset: frontmatter.offset });
      if (frontmatter.closeLine >= 0) html += frontmatterHTML(frontmatter.entries, frontmatter.closeLine);
      html += bodyHtml;
    } catch (err) {
      html = '<pre class="mermaid-error">' + escapeHTML(String(err && err.stack ? err.stack : err)) + '</pre>';
    }

    content.innerHTML = html;
    scrollPointsDirty = true;
    resolveImages(payloadData.baseDir || '');

    if (previousLine !== null) {
      scrollToLine(previousLine);
    } else {
      suppressScrollEvents = true;
      window.scrollTo(0, 0);
      setTimeout(function () { suppressScrollEvents = false; }, 60);
    }

    // Mermaid blocks are re-rendered lazily and change the page height; restore the
    // previous anchor once they finish so the reader keeps their place.
    renderMermaidBlocks().then(function () {
      if (renderSeq !== renderToken) return;
      scrollPointsDirty = true;
      if (previousLine !== null) {
        scrollToLine(previousLine);
      }
    });
  }

  window.renderMarkdown = renderMarkdown;

  function applyTheme(theme) {
    const next = theme || {};
    const wasDark = !!currentTheme.isDark;
    const hadTheme = !!currentTheme.bg;
    currentTheme = next;
    const root = document.documentElement;
    const map = {
      '--bg': next.bg,
      '--surface': next.surface,
      '--text': next.text,
      '--muted': next.secondary,
      '--accent': next.accent,
      '--accent-soft': next.accentSoft,
      '--border': next.border,
      '--code-bg': next.codeBg,
      '--selection': next.selection,
      '--font': next.fontFamily,
      '--font-size': (next.fontSize != null ? next.fontSize + 'px' : undefined),
      '--mono': next.monoFamily,
      '--syn-keyword': next.synKeyword,
      '--syn-string': next.synString,
      '--syn-number': next.synNumber,
      '--syn-comment': next.synComment,
      '--syn-tag': next.synTag,
      '--syn-attr': next.synAttr,
      '--syn-function': next.synFunction,
      '--syn-meta': next.synMeta
    };
    for (const key of Object.keys(map)) {
      if (map[key] !== undefined && map[key] !== null) {
        root.style.setProperty(key, map[key]);
      }
    }
    root.setAttribute('data-theme', next.isDark ? 'dark' : 'light');
    root.setAttribute('lang', next.language === 'ru' ? 'ru' : 'en');
    if (hadTheme && wasDark !== !!next.isDark && lastPayload && content.querySelector('.mermaid')) {
      renderMarkdown(lastPayload);
    }
  }

  window.applyTheme = applyTheme;

  // ---- Scroll sync ----

  const LINE_SELECTOR = '#content > [data-line]';
  let scrollPoints = [];
  let scrollPointsDirty = true;
  let suppressScrollEvents = false;
  let suppressTimer = null;
  let lastScrollPost = 0;
  let scrollPostTimer = null;

  function contentTopPadding() {
    const style = window.getComputedStyle(content);
    return parseFloat(style.paddingTop) || 0;
  }

  function ensureScrollPoints() {
    if (!scrollPointsDirty) return;
    scrollPointsDirty = false;
    const padding = contentTopPadding();
    const scrollY = window.scrollY;
    const points = [];
    const nodes = content.querySelectorAll(LINE_SELECTOR);
    nodes.forEach(function (el) {
      const line = parseInt(el.getAttribute('data-line'), 10);
      if (isNaN(line)) return;
      let end = line;
      const endAttr = el.getAttribute('data-line-end');
      if (endAttr !== null) {
        const parsed = parseInt(endAttr, 10);
        if (!isNaN(parsed)) end = Math.max(line, parsed);
      }
      const rect = el.getBoundingClientRect();
      const top = rect.top + scrollY - padding;
      const height = rect.height;
      points.push({ line: line, end: end, top: top, height: height });
    });
    points.sort(function (a, b) { return a.top - b.top; });
    scrollPoints = points;
  }

  function yToLine(y) {
    ensureScrollPoints();
    if (!scrollPoints.length) return 0;
    if (y <= scrollPoints[0].top) return scrollPoints[0].line;
    let index = 0;
    for (let i = 0; i < scrollPoints.length; i++) {
      if (scrollPoints[i].top <= y + 2) index = i;
      else break;
    }
    const chosen = scrollPoints[index];
    const next = scrollPoints[index + 1];
    const nextLine = next ? next.line : chosen.end + 1;
    const spanLines = Math.max(1, nextLine - chosen.line);
    const spanHeight = next ? Math.max(1, next.top - chosen.top) : Math.max(1, chosen.height);
    const fraction = Math.max(0, Math.min(1.05, (y - chosen.top) / spanHeight));
    return chosen.line + fraction * spanLines;
  }

  function lineToY(line) {
    ensureScrollPoints();
    if (!scrollPoints.length) return 0;
    const target = Number(line) || 0;
    if (target <= scrollPoints[0].line) return scrollPoints[0].top;
    let index = 0;
    for (let i = 0; i < scrollPoints.length; i++) {
      if (scrollPoints[i].line <= target) index = i;
      else break;
    }
    const chosen = scrollPoints[index];
    const next = scrollPoints[index + 1];
    const nextLine = next ? next.line : chosen.end + 1;
    const spanLines = Math.max(1, nextLine - chosen.line);
    const spanHeight = next ? Math.max(1, next.top - chosen.top) : Math.max(1, chosen.height);
    const fraction = Math.max(0, Math.min(1, (target - chosen.line) / spanLines));
    return chosen.top + fraction * spanHeight;
  }

  window.scrollToLine = function (line) {
    suppressScrollEvents = true;
    if (suppressTimer) clearTimeout(suppressTimer);
    suppressTimer = setTimeout(function () {
      suppressScrollEvents = false;
      suppressTimer = null;
    }, 100);
    const y = lineToY(Number(line) || 0);
    window.scrollTo(0, Math.max(0, y));
  };

  window.addEventListener('scroll', function () {
    if (suppressScrollEvents) return;
    const send = function () {
      if (suppressScrollEvents) return;
      lastScrollPost = performance.now();
      post('scrollSync', { line: yToLine(window.scrollY) });
    };
    const elapsed = performance.now() - lastScrollPost;
    if (elapsed >= 32) {
      send();
    } else if (!scrollPostTimer) {
      scrollPostTimer = setTimeout(function () {
        scrollPostTimer = null;
        send();
      }, 32 - elapsed);
    }
  }, { passive: true });

  window.addEventListener('resize', function () {
    scrollPointsDirty = true;
  });

  content.addEventListener('load', function (event) {
    if (event.target && event.target.tagName === 'IMG') scrollPointsDirty = true;
  }, true);

  // ---- Task checkboxes ----

  document.addEventListener('click', function (event) {
    const target = event.target;
    if (!target || !target.classList || !target.classList.contains('task-list-item-checkbox')) return;
    const item = target.closest ? target.closest('li[data-line]') : null;
    if (!item) return;
    const line = parseInt(item.getAttribute('data-line'), 10);
    if (isNaN(line)) return;
    post('toggleTask', { line: line });
  });

  // ---- Code copy buttons ----

  function legacyCopyText(text) {
    const area = document.createElement('textarea');
    area.value = text;
    area.setAttribute('readonly', '');
    area.style.position = 'fixed';
    area.style.top = '-1000px';
    area.style.opacity = '0';
    document.body.appendChild(area);
    area.select();
    let ok = false;
    try { ok = document.execCommand('copy'); } catch (e) { ok = false; }
    document.body.removeChild(area);
    return ok;
  }

  document.addEventListener('click', function (event) {
    const button = event.target && event.target.closest ? event.target.closest('.code-copy') : null;
    if (!button) return;
    const block = button.closest('.code-block');
    const code = block ? block.querySelector('pre code') : null;
    if (!code) return;
    const text = code.textContent || '';
    if (hasWebkit) {
      post('copyText', text);
    } else if (navigator.clipboard && navigator.clipboard.writeText) {
      navigator.clipboard.writeText(text).catch(function () { legacyCopyText(text); });
    } else {
      legacyCopyText(text);
    }
    button.classList.add('copied');
    const copiedLabel = button.getAttribute('data-copied-label') || 'Copied';
    button.setAttribute('title', copiedLabel);
    button.setAttribute('aria-label', copiedLabel);
    if (button.__mymdResetTimer) clearTimeout(button.__mymdResetTimer);
    button.__mymdResetTimer = setTimeout(function () {
      button.classList.remove('copied');
      const copyLabel = button.getAttribute('data-copy-label') || 'Copy';
      button.setAttribute('title', copyLabel);
      button.setAttribute('aria-label', copyLabel);
    }, 1500);
  });

  // ---- Links ----

  document.addEventListener('click', function (event) {
    const anchor = event.target && event.target.closest ? event.target.closest('a') : null;
    if (!anchor) return;
    const href = anchor.getAttribute('href');
    if (!href) {
      event.preventDefault();
      return;
    }
    if (href.startsWith('#')) return;
    event.preventDefault();

    const base = normalizePath((lastPayload && lastPayload.baseDir) || '');
    if (/^(https?:|mailto:|tel:)/i.test(href)) {
      post('openLink', href);
      return;
    }
    if (href.startsWith('file://')) {
      try {
        post('openLocalFile', decodeURIComponent(new URL(href).pathname));
      } catch (e) {
        // ignore
      }
      return;
    }
    if (/^[a-z][a-z0-9+.-]*:/i.test(href)) return;
    let clean = href.split('#')[0];
    try { clean = decodeURIComponent(clean); } catch (e) { /* ignore */ }
    if (!clean) return;
    const absolute = clean.startsWith('/') ? normalizePath(clean) : joinPath(base, clean);
    post('openLocalFile', absolute);
  });

  post('ready', true);
})();
