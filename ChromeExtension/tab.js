// Chrome runs this function in its isolated world in the top document only.
// The page never receives a message listener, a model response or an approval token.
export function inTab(operation, args) {
  const fail = (error = 'The page changed. Read the tab again.') => ({ error });
  if (location.protocol !== 'https:' || document.visibilityState !== 'visible' || window !== window.top)
    return fail('Choose a visible HTTPS web page first.');
  const clean = value => String(value || '').replace(/\s+/g, ' ').trim().slice(0, 120);
  const visible = el => el.isConnected && !el.closest('[inert],[hidden],[aria-hidden="true"]') &&
    el.checkVisibility({ checkOpacity: true, checkVisibilityCSS: true }) && el.getClientRects().length > 0;
  const label = el => clean(el.labels?.[0]?.innerText || el.getAttribute('aria-label') ||
    el.placeholder || el.name || el.innerText || el.title);
  const safeField = el => (el instanceof HTMLTextAreaElement ||
    (el instanceof HTMLInputElement && ['text','email','search','url','tel'].includes(el.type))) &&
    !el.matches(':disabled') && !el.readOnly && visible(el) &&
    !/password|passcode|card|credit|security|token|secret|otp|one.time|cc-|cvv|ssn|auth|verification|pin\b/i
      .test([el.name, el.id, el.autocomplete, label(el)].join(' ')) &&
    !el.form?.querySelector('input[type=password],input[autocomplete^="cc-"]');
  const safeAddress = url => url.protocol === 'https:' && !url.password && !url.username;
  function describe(el) {
    if (!visible(el)) return null;
    if (el instanceof HTMLAnchorElement) {
      if (!el.hasAttribute('href') || el.hasAttribute('download') || !label(el)) return null;
      const target = URL.parse(el.href);
      if (!target || !safeAddress(target) || target.href.length > 4096) return null;
      return { kind:'link', label:label(el), url:target.href };
    }
    if (safeField(el)) return { kind:'field', label:label(el) || 'Text field', name:el.name, type:el.type };
    // Only allow a native, same-origin form whose complete set of values can be shown.
    if (el.type !== 'submit' || el.matches(':disabled') || !el.form ||
        el.matches('[formaction],[formmethod],[formenctype],[formtarget],[formnovalidate],[onclick]')) return null;
    const form = el.form;
    if (form.hasAttribute('onsubmit') || form.querySelector('[type=hidden],[type=password],[type=file]') ||
        document.querySelector('base[target]')) return null;
    const action = URL.parse(form.getAttribute('action') || location.href, document.baseURI);
    const method = (form.getAttribute('method') || 'get').toUpperCase();
    if (!action || !safeAddress(action) || action.origin !== location.origin ||
        action.href.length > 4096 || !['GET','POST'].includes(method) ||
        !['','_self'].includes(form.getAttribute('target') || '') ||
        (form.getAttribute('enctype') || 'application/x-www-form-urlencoded') !== 'application/x-www-form-urlencoded')
      return null;
    const fields = [];
    const elements = Object.getOwnPropertyDescriptor(HTMLFormElement.prototype, 'elements').get.call(form);
    for (const entry of elements) {
      if (entry !== el && !safeField(entry)) return null;
      if (entry.name) fields.push([entry.name, entry.value]);
    }
    if (fields.length > 25 || JSON.stringify(fields).length > 12000) return null;
    return { kind:'submit', label:clean(el.innerText || el.value || 'Submit'), url:action.href, method, fields };
  }

  if (operation === 'read') {
    delete globalThis.museSession;
    const selection = getSelection();
    const selected = selection && !selection.isCollapsed && !selection.anchorNode?.parentElement?.closest(
      'input,textarea,[contenteditable]') && !document.activeElement?.matches('input,textarea,[contenteditable]') ?
      selection.toString().trim() : '';
    let text = selected;
    if (!text) {
      const walker = document.createTreeWalker(document.body, NodeFilter.SHOW_TEXT);
      while (walker.nextNode() && text.length < 55000) {
        const el = walker.currentNode.parentElement;
        if (!el || el.closest('script,style,template,noscript,textarea,select,input,[contenteditable]') || !visible(el)) continue;
        const part = walker.currentNode.textContent.trim();
        if (part) text += part + '\n';
      }
    }
    const controls = [], records = [];
    for (const el of document.querySelectorAll('input,textarea,button,a[href]')) {
      if (records.length === 180) break;
      const meta = describe(el);
      if (!meta) continue;
      controls.push({ kind:meta.kind, label:meta.label, index:records.length });
      records.push({ el, meta, form:el.form, value:meta.kind === 'field' ? el.value : undefined });
    }
    const id = crypto.randomUUID();
    globalThis.museSession = { id, records, address:location.href, expires:Date.now()+600000 };
    setTimeout(() => { if (globalThis.museSession?.id === id) delete globalThis.museSession; }, 600000);
    return { id, text:text.slice(0,55000), selected:!!selected, title:clean(document.title), origin:location.origin, controls };
  }

  const session = globalThis.museSession;
  if (!session || args.id !== session.id || session.address !== location.href || Date.now() >= session.expires)
    return fail();
  if (operation === 'check') return { ok:true };
  if (operation === 'cancel') { delete session.pending; return { ok:true }; }
  const pending = session.pending;
  delete session.pending;
  const record = session.records[args.index];
  if (!record) return fail();
  const { el, meta } = record;
  if (!el.isConnected || el.form !== record.form || JSON.stringify(describe(el)) !== JSON.stringify(meta) ||
      (meta.kind === 'field' && el.value !== record.value)) return fail();
  if (operation === 'review') {
    const value = meta.kind === 'field' ? args.value : '';
    if (typeof value !== 'string' || value.length > 12000 || (meta.kind === 'field' &&
        (!value.trim() || (el.maxLength >= 0 && value.length > el.maxLength) ||
          (el instanceof HTMLInputElement && /[\r\n]/.test(value))))) return fail('Check the text length and line breaks.');
    const token = crypto.randomUUID();
    session.pending = { token, index:args.index, value, expires:Date.now()+60000 };
    return { token, ...meta, site:location.origin, value, replaces:meta.kind === 'field' && !!el.value };
  }
  if (operation !== 'apply' || !pending || pending.token !== args.token || pending.index !== args.index ||
      Date.now() >= pending.expires) return fail('Approval expired. Review the action again.');
  // Consume before dispatch. There is no deferred retry or arbitrary "click" operation.
  delete globalThis.museSession;
  switch (meta.kind) {
    case 'link':
      location.assign(meta.url);
      break;
    case 'field': {
      const proto = el instanceof HTMLInputElement ? HTMLInputElement.prototype : HTMLTextAreaElement.prototype;
      Object.getOwnPropertyDescriptor(proto, 'value').set.call(el, pending.value);
      el.dispatchEvent(new Event('input', { bubbles:true }));
      break;
    }
    case 'submit':
      HTMLFormElement.prototype.requestSubmit.call(record.form, el);
      break;
    default: return fail();
  }
  return { ok:true };
}
