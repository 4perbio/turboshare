'use strict';

(function () {
  const $ = (id) => document.getElementById(id);
  const encoder = new TextEncoder();

  const MAX_RETRIES = 20;
  const CHUNK_TIMEOUT_MS = 300000;

  const state = {
    limits: { maxTextBytes: 65536, chunkBytes: 8 * 1024 * 1024, maxParallel: 3 },
    everConnected: false,
    pingMs: 5000,
    receiver: 'receiver',
    dead: false,
    sendingText: false,
    items: [],
    active: 0,
    nextLocalId: 1,
  };

  class ApiError extends Error {
    constructor(status, body) {
      super((body && body.error) || 'HTTP ' + status);
      this.status = status;
      this.body = body || {};
    }
  }

  // ---------------------------------------------------------------- helpers

  function formatBytes(n) {
    if (n < 1024) return n + ' B';
    const units = ['KB', 'MB', 'GB', 'TB'];
    let v = n / 1024;
    let i = 0;
    while (v >= 1024 && i < units.length - 1) { v /= 1024; i++; }
    return (v >= 100 ? v.toFixed(0) : v >= 10 ? v.toFixed(1) : v.toFixed(2)) + ' ' + units[i];
  }

  function pad(n) { return String(n).padStart(2, '0'); }

  function textFileName() {
    const d = new Date();
    return 'text-' + d.getFullYear() + pad(d.getMonth() + 1) + pad(d.getDate()) +
      '-' + pad(d.getHours()) + pad(d.getMinutes()) + pad(d.getSeconds()) + '.txt';
  }

  let toastTimer = 0;
  function toast(message, isError) {
    const el = $('toast');
    el.textContent = message;
    el.classList.toggle('error', !!isError);
    el.hidden = false;
    clearTimeout(toastTimer);
    toastTimer = setTimeout(() => { el.hidden = true; }, isError ? 5000 : 2600);
  }

  function setStatus(kind, text) {
    const pill = $('status');
    pill.className = 'pill ' + kind;
    $('status-text').textContent = text;
  }

  function showOverlay(title, text) {
    $('overlay-title').textContent = title;
    $('overlay-text').textContent = text;
    $('overlay').hidden = false;
  }

  function errorMessage(e) {
    switch (e.body && e.body.error) {
      case 'disk_full': return 'The receiver is out of disk space';
      case 'too_large': return 'Too large for the receiver';
      case 'too_many_uploads': return 'Receiver is busy, retrying…';
      case 'rate_limited': return 'Too many requests, slow down';
      case 'invalid_utf8': return 'Text could not be read';
      case 'empty': return 'Nothing to send';
      case 'upload_failed': return (e.body.message) || 'Upload failed';
      case 'save_failed': return 'The receiver could not save the file';
      case 'write_failed': return 'The receiver could not write the file';
      case 'network': return 'Network problem';
    }
    return e.status ? 'Error ' + e.status : 'Network problem';
  }

  function retryable(e) {
    return e.status === 0 || e.status === 408 || e.status === 429 ||
      e.status === 502 || e.status === 503 || e.status === 504;
  }

  function sleep(ms) { return new Promise((r) => setTimeout(r, ms)); }

  // ---------------------------------------------------------------- API

  async function api(method, path, body, json) {
    const headers = { 'X-TurboShare': '1' };
    let payload;
    if (json) {
      headers['Content-Type'] = 'application/json';
      payload = JSON.stringify(body);
    } else if (typeof body === 'string') {
      headers['Content-Type'] = 'text/plain; charset=utf-8';
      payload = body;
    }
    let res;
    try {
      res = await fetch(path, { method, headers, body: payload, credentials: 'same-origin', cache: 'no-store' });
    } catch (_) {
      throw new ApiError(0, { error: 'network' });
    }
    let data = {};
    try { data = await res.json(); } catch (_) { /* empty body */ }
    if (!res.ok) {
      if (res.status === 401) sessionLost();
      throw new ApiError(res.status, data);
    }
    return data;
  }

  function sessionLost() {
    if (state.dead) return;
    state.dead = true;
    for (const item of state.items) {
      if (item.xhr) item.xhr.abort();
      if (item.state === 'queued' || item.state === 'uploading') {
        item.state = 'failed';
        item.error = 'Not connected';
        renderItem(item);
      }
    }
    renderSummary();
    setStatus('bad', 'Not connected');
    updateTextControls();
    if (state.everConnected) {
      showOverlay('Disconnected', 'This session has ended. Scan a new QR code on the receiver to send more.');
    } else {
      showOverlay('Not connected', 'Scan the QR code shown on the receiver to connect this device.');
    }
  }

  async function hello() {
    if (state.dead) return;
    try {
      const d = await api('GET', '/api/hello');
      const l = d.limits || {};
      if (Number.isInteger(l.maxTextBytes) && l.maxTextBytes > 0) state.limits.maxTextBytes = l.maxTextBytes;
      if (Number.isInteger(l.chunkBytes) && l.chunkBytes > 0) state.limits.chunkBytes = l.chunkBytes;
      if (Number.isInteger(l.maxParallel) && l.maxParallel > 0) state.limits.maxParallel = l.maxParallel;
      if (Number.isInteger(l.pingMs)) state.pingMs = Math.min(60000, Math.max(1000, l.pingMs));
      state.receiver = d.receiver || 'receiver';
      state.everConnected = true;
      setStatus('ok', 'Connected to ' + state.receiver);
      updateTextControls();
      pump();
    } catch (e) {
      if (e.status === 0) setStatus('warn', 'Reconnecting…');
    }
  }

  // Heartbeat: tells the receiver this device is online. A timeout chain
  // (not setInterval) so pings never pile up on a slow network.
  let pingTimer = 0;
  function schedulePing() {
    clearTimeout(pingTimer);
    if (!state.dead) pingTimer = setTimeout(heartbeat, state.pingMs);
  }

  async function heartbeat() {
    clearTimeout(pingTimer);
    if (state.dead) return;
    if (!state.everConnected) {
      await hello();
    } else {
      try {
        await api('POST', '/api/ping');
        setStatus('ok', 'Connected to ' + state.receiver);
      } catch (e) {
        if (e.status === 0) setStatus('warn', 'Reconnecting…');
      }
    }
    schedulePing();
  }

  // Page closed or put in the back/forward cache: offline right away.
  window.addEventListener('pagehide', () => {
    if (state.dead || !state.everConnected) return;
    try {
      fetch('/api/away', {
        method: 'POST',
        headers: { 'X-TurboShare': '1' },
        credentials: 'same-origin',
        keepalive: true,
      }).catch(() => {});
    } catch (_) { /* best effort */ }
  });
  window.addEventListener('pageshow', (e) => { if (e.persisted) heartbeat(); });
  // Back from another app or tab: say hello at once instead of waiting.
  document.addEventListener('visibilitychange', () => {
    if (document.visibilityState === 'visible') heartbeat();
  });

  // ---------------------------------------------------------------- text

  const textArea = $('text');

  function updateTextControls() {
    const text = textArea.value;
    const bytes = encoder.encode(text).length;
    const count = $('text-count');
    if (!text) {
      count.textContent = '';
    } else if (bytes > state.limits.maxTextBytes) {
      count.textContent = formatBytes(bytes) + ' · will be sent as a .txt file';
    } else {
      count.textContent = formatBytes(bytes);
    }
    $('send-text').disabled = state.dead || !state.everConnected || state.sendingText || !text.trim();
  }

  function sendTextAsFile(text) {
    const file = new File([text], textFileName(), { type: 'text/plain' });
    addFiles([file]);
    toast('Large text is being sent as ' + file.name);
  }

  async function sendText() {
    const text = textArea.value;
    if (!text.trim() || state.dead || state.sendingText) return;
    if (encoder.encode(text).length > state.limits.maxTextBytes) {
      textArea.value = '';
      sendTextAsFile(text);
      updateTextControls();
      return;
    }
    state.sendingText = true;
    updateTextControls();
    try {
      await api('POST', '/api/text', text);
      if (textArea.value === text) textArea.value = '';
      toast('Text sent');
    } catch (e) {
      if (e.status === 413) {
        if (textArea.value === text) textArea.value = '';
        sendTextAsFile(text);
      } else if (e.status !== 401) {
        toast(errorMessage(e), true);
      }
    } finally {
      state.sendingText = false;
      updateTextControls();
    }
  }

  textArea.addEventListener('input', updateTextControls);
  textArea.addEventListener('keydown', (e) => {
    if (e.key === 'Enter' && (e.ctrlKey || e.metaKey)) {
      e.preventDefault();
      sendText();
    }
  });
  $('send-text').addEventListener('click', sendText);

  // ---------------------------------------------------------------- files

  function addFiles(files) {
    if (state.dead) return;
    for (const file of files) {
      const item = {
        localId: state.nextLocalId++,
        file,
        name: file.name || 'file',
        size: file.size,
        offset: 0,
        sent: 0,
        serverId: null,
        state: 'queued',
        error: '',
        retries: 0,
        xhr: null,
        savedName: '',
        el: null,
      };
      state.items.push(item);
      $('queue').appendChild(buildItem(item));
    }
    renderSummary();
    pump();
  }

  function pump() {
    if (state.dead || !state.everConnected) return;
    while (state.active < state.limits.maxParallel) {
      const next = state.items.find((i) => i.state === 'queued');
      if (!next) break;
      state.active++;
      next.state = 'uploading';
      renderItem(next);
      run(next).finally(() => {
        state.active--;
        renderItem(next);
        renderSummary();
        pump();
      });
    }
    renderSummary();
  }

  async function status(item) {
    try {
      return await api('GET', '/api/uploads/' + item.serverId);
    } catch (e) {
      if (e.status === 404) throw new ApiError(410, { error: 'upload_failed', message: 'Upload expired on the receiver' });
      return null;
    }
  }

  async function backoff(item) {
    item.retries++;
    item.error = 'Connection lost, retrying…';
    renderItem(item);
    await sleep(Math.min(1000 * 2 ** Math.min(item.retries - 1, 4), 15000));
    item.error = '';
  }

  async function run(item) {
    try {
      if (item.serverId) {
        // Manual retry: resume if the receiver still has the upload.
        let s = null;
        try { s = await status(item); } catch (_) { s = null; }
        if (s && s.done) return finish(item, s);
        if (s && s.state === 'active') {
          item.offset = s.offset;
          item.sent = s.offset;
        } else {
          item.serverId = null;
          item.offset = 0;
          item.sent = 0;
        }
      }
      while (!item.serverId) {
        try {
          const r = await api('POST', '/api/uploads', { name: item.name, size: item.size }, true);
          item.serverId = r.id;
          item.offset = r.offset;
          item.retries = 0;
          if (r.done) return finish(item, r);
        } catch (e) {
          if (item.state !== 'uploading') return;
          if (!retryable(e) || item.retries >= MAX_RETRIES) throw e;
          await backoff(item);
        }
      }
      while (item.state === 'uploading') {
        if (item.offset >= item.size) {
          const s = await status(item);
          if (s && s.done) return finish(item, s);
          throw new ApiError(500, { error: 'upload_failed', message: 'Upload incomplete' });
        }
        const end = Math.min(item.offset + state.limits.chunkBytes, item.size);
        let r;
        try {
          r = await putChunk(item, item.offset, end);
          item.retries = 0;
        } catch (e) {
          if (item.state !== 'uploading') return;
          if (e.status === 409 && Number.isInteger(e.body.offset)) {
            item.offset = e.body.offset;
            item.sent = e.body.offset;
            if (e.body.error === 'busy') {
              if (++item.retries > MAX_RETRIES) throw e;
              await sleep(1000);
            }
            continue;
          }
          if (!retryable(e) || item.retries >= MAX_RETRIES) throw e;
          await backoff(item);
          const s = await status(item);
          if (s) {
            if (s.done) return finish(item, s);
            if (s.state === 'failed') throw new ApiError(410, { error: 'upload_failed', message: s.error });
            item.offset = s.offset;
          }
          continue;
        }
        item.offset = r.offset;
        item.sent = r.offset;
        if (r.done) return finish(item, r);
      }
    } catch (e) {
      if (item.state !== 'uploading') return;
      item.state = 'failed';
      item.error = errorMessage(e);
    }
  }

  function finish(item, r) {
    item.state = 'done';
    item.offset = item.size;
    item.sent = item.size;
    item.savedName = r.name || item.name;
    item.file = null; // release memory held by large blobs
  }

  function putChunk(item, start, end) {
    return new Promise((resolve, reject) => {
      const xhr = new XMLHttpRequest();
      item.xhr = xhr;
      xhr.open('PUT', '/api/uploads/' + item.serverId + '?offset=' + start);
      xhr.setRequestHeader('X-TurboShare', '1');
      xhr.setRequestHeader('Content-Type', 'application/octet-stream');
      xhr.timeout = CHUNK_TIMEOUT_MS;
      xhr.upload.onprogress = (ev) => {
        item.sent = start + ev.loaded;
        scheduleRender(item);
      };
      xhr.onload = () => {
        item.xhr = null;
        let body = {};
        try { body = JSON.parse(xhr.responseText); } catch (_) { /* ignore */ }
        if (xhr.status >= 200 && xhr.status < 300) {
          resolve(body);
        } else {
          if (xhr.status === 401) sessionLost();
          reject(new ApiError(xhr.status, body));
        }
      };
      xhr.onerror = xhr.ontimeout = () => {
        item.xhr = null;
        item.sent = item.offset;
        reject(new ApiError(0, { error: 'network' }));
      };
      xhr.onabort = () => {
        item.xhr = null;
        reject(new ApiError(-1, { error: 'aborted' }));
      };
      xhr.send(item.file.slice(start, end));
    });
  }

  function cancel(item) {
    if (item.state !== 'queued' && item.state !== 'uploading') return;
    item.state = 'canceled';
    item.error = '';
    if (item.xhr) item.xhr.abort();
    if (item.serverId) api('DELETE', '/api/uploads/' + item.serverId).catch(() => {});
    item.file = null;
    renderItem(item);
    renderSummary();
  }

  function retry(item) {
    if (item.state !== 'failed' || state.dead || !item.file) return;
    item.state = 'queued';
    item.error = '';
    item.retries = 0;
    renderItem(item);
    pump();
  }

  // ---------------------------------------------------------------- rendering

  function buildItem(item) {
    const li = document.createElement('li');
    li.className = 'item';
    const name = document.createElement('div');
    name.className = 'name';
    name.textContent = item.name;
    name.title = item.name;
    const actions = document.createElement('div');
    actions.className = 'actions';
    const meta = document.createElement('div');
    meta.className = 'meta';
    const bar = document.createElement('div');
    bar.className = 'bar';
    const fill = document.createElement('i');
    bar.appendChild(fill);
    li.append(name, actions, meta, bar);
    item.el = { li, name, meta, fill, actions, lastActions: '' };
    renderItem(item);
    return li;
  }

  function actionButton(label, onClick) {
    const b = document.createElement('button');
    b.type = 'button';
    b.className = 'btn ghost small';
    b.textContent = label;
    b.addEventListener('click', onClick);
    return b;
  }

  function renderItem(item) {
    const el = item.el;
    if (!el) return;
    el.li.className = 'item ' + item.state;
    const pct = item.size > 0 ? Math.min(100, (item.sent / item.size) * 100) : 100;
    el.fill.style.width = pct.toFixed(1) + '%';
    let meta;
    switch (item.state) {
      case 'queued': meta = formatBytes(item.size) + ' · waiting'; break;
      case 'uploading':
        meta = item.error || (formatBytes(item.sent) + ' of ' + formatBytes(item.size) + ' · ' + Math.floor(pct) + '%');
        break;
      case 'done':
        meta = 'Sent · ' + formatBytes(item.size) +
          (item.savedName && item.savedName !== item.name ? ' · saved as ' + item.savedName : '');
        break;
      case 'failed': meta = item.error || 'Failed'; break;
      case 'canceled': meta = 'Cancelled'; break;
      default: meta = '';
    }
    el.meta.textContent = meta;

    const actionsKey = item.state + (item.file ? '1' : '0') + (state.dead ? 'd' : '');
    if (actionsKey !== el.lastActions) {
      el.lastActions = actionsKey;
      el.actions.replaceChildren();
      if (item.state === 'queued' || item.state === 'uploading') {
        el.actions.appendChild(actionButton('Cancel', () => cancel(item)));
      } else if (item.state === 'failed' && item.file && !state.dead) {
        el.actions.appendChild(actionButton('Retry', () => retry(item)));
      }
    }
  }

  const pending = new Set();
  let frame = 0;
  function scheduleRender(item) {
    pending.add(item);
    if (frame) return;
    frame = requestAnimationFrame(() => {
      frame = 0;
      for (const i of pending) renderItem(i);
      pending.clear();
      renderSummary();
    });
  }

  function renderSummary() {
    const items = state.items.filter((i) => i.state !== 'canceled');
    const box = $('summary');
    if (state.items.length === 0) {
      box.hidden = true;
      $('keep-open').hidden = true;
      return;
    }
    box.hidden = false;
    const done = items.filter((i) => i.state === 'done').length;
    const failed = items.filter((i) => i.state === 'failed').length;
    const total = items.reduce((s, i) => s + i.size, 0);
    const sent = items.reduce((s, i) => s + (i.state === 'failed' ? 0 : Math.min(i.sent, i.size)), 0);
    let text = done + ' of ' + items.length + ' sent';
    if (total > 0) text += ' · ' + formatBytes(sent) + ' of ' + formatBytes(total);
    if (failed) text += ' · ' + failed + ' failed';
    $('summary-text').textContent = text;
    const busy = state.items.some((i) => i.state === 'queued' || i.state === 'uploading');
    $('keep-open').hidden = !busy;
    $('clear-done').hidden = !state.items.some((i) => i.state === 'done' || i.state === 'canceled');
  }

  $('clear-done').addEventListener('click', () => {
    state.items = state.items.filter((i) => {
      const keep = i.state !== 'done' && i.state !== 'canceled';
      if (!keep && i.el) i.el.li.remove();
      return keep;
    });
    renderSummary();
  });

  // ---------------------------------------------------------------- picking & dropping

  const input = $('file-input');
  input.addEventListener('change', () => {
    if (input.files && input.files.length) addFiles(Array.from(input.files));
    input.value = '';
  });

  const drop = $('drop');
  let dragDepth = 0;
  document.addEventListener('dragenter', (e) => {
    if (!e.dataTransfer || !Array.from(e.dataTransfer.types).includes('Files')) return;
    e.preventDefault();
    dragDepth++;
    drop.classList.add('over');
  });
  document.addEventListener('dragleave', () => {
    dragDepth = Math.max(0, dragDepth - 1);
    if (!dragDepth) drop.classList.remove('over');
  });
  document.addEventListener('dragover', (e) => {
    if (e.dataTransfer && Array.from(e.dataTransfer.types).includes('Files')) {
      e.preventDefault();
      e.dataTransfer.dropEffect = 'copy';
    }
  });
  document.addEventListener('drop', (e) => {
    if (!e.dataTransfer) return;
    e.preventDefault();
    dragDepth = 0;
    drop.classList.remove('over');
    const dropped = Array.from(e.dataTransfer.files);
    const entries = Array.from(e.dataTransfer.items || []).filter((it) => it.kind === 'file');
    const aligned = entries.length === dropped.length;
    const files = [];
    let folders = 0;
    dropped.forEach((file, i) => {
      const it = aligned ? entries[i] : null;
      const entry = it && it.webkitGetAsEntry ? it.webkitGetAsEntry() : null;
      if (entry && entry.isDirectory) { folders++; return; }
      files.push(file);
    });
    if (folders) toast('Folders are not supported — select the files inside instead', true);
    if (files.length) addFiles(files);
  });

  window.addEventListener('beforeunload', (e) => {
    if (state.items.some((i) => i.state === 'queued' || i.state === 'uploading')) {
      e.preventDefault();
      e.returnValue = '';
    }
  });

  // ---------------------------------------------------------------- start

  updateTextControls();
  heartbeat(); // first call says hello, then pings
})();
