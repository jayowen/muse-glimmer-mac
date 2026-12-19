import { inTab } from './tab.js';

const $ = id => document.getElementById(id);
const status = text => { $('status').textContent = text; };
let session, pending, busy = false;
async function native(request) {
  const result = await chrome.runtime.sendNativeMessage('com.jayowen.muse_glimmer', request);
  if (result.error) throw Error(result.error);
  return result;
}

async function active() {
  const [tab] = await chrome.tabs.query({active:true, currentWindow:true});
  if (!tab?.id || !tab.url?.startsWith('https://') || tab.incognito)
    throw Error('Choose a normal HTTPS tab and open Muse again.');
  return tab.id;
}

async function run(op, extra = {}) {
  const tabId = await active();
  const target = { tabId };
  if (op !== 'read') {
    if (tabId !== session.tabId) throw Error('The tab changed. Read it again.');
    target.documentIds = [session.documentId];
  }
  const [frame] = await chrome.scripting.executeScript({
    target, world:'ISOLATED', func:inTab, args:[op, { id:session?.id, ...extra }]
  });
  if (!frame?.result || frame.result.error) throw Error(frame?.result?.error || 'Action unavailable on this page.');
  return { ...frame.result, tabId, documentId:frame.documentId };
}

function action(id, fn) {
  $(id).addEventListener('click', async event => {
    if (busy || !event.isTrusted) return;
    busy = true;
    $('home').inert = true;
    status('');
    try { await fn(); }
    catch (error) { status(error.message + (id === 'approve' ? ' Check the site before retrying.' : '')); }
    finally { busy = false; $('home').inert = false; }
  });
}

function selected() { return session.controls.find(item => item.index === Number($('control').value)); }
function updateControl() {
  $('draftBox').hidden = selected()?.kind !== 'field';
  $('draft').value = '';
}
$('control').addEventListener('change', updateControl);

async function read() {
  session = undefined;
  $('workspace').hidden = true;
  $('start').hidden = false;
  session = await run('read');
  $('site').textContent = session.origin;
  $('scope').textContent = (session.selected ? 'Selection' : 'Page text') + ' · ' + session.text.length.toLocaleString() + ' characters';
  $('extract').textContent = session.text;
  $('control').replaceChildren();
  for (const [type, name] of [['field','Fill'],['link','Open'],['submit','Submit']]) {
    for (const item of session.controls.filter(c => c.kind === type)) {
      $('control').add(new Option(name + ' · ' + item.label, String(item.index)));
    }
  }
  $('answerBox').hidden = $('useDraft').hidden = true;
  $('answer').value = $('question').value = '';
  $('ask').disabled = !session.text;
  $('actions').hidden = !session.controls.length;
  updateControl();
  $('start').hidden = true;
  $('workspace').hidden = false;
  if (!session.text) status('No readable text here. Select some page text and try again.');
}
action('read', read);
action('refresh', read);
action('ask', async () => {
  await run('check');
  status('Thinking on your Mac. You can also see the reply in Muse Glimmer.');
  const result = await native({ op:'ask', text:session.text, title:session.origin+' · '+session.title,
    question:$('question').value.trim() || 'Summarize this page in three bullets.' });
  $('answer').value = result.answer;
  $('answerBox').hidden = $('useDraft').hidden = false;
  status(result.limited ? 'Reply reached the model limit.' : 'Draft ready. The page has not been edited.');
});
action('useDraft', () => { $('draft').value = $('answer').value; });

async function liveAllowed() {
  const state = await native({op:'status'});
  if (state.offline !== false) throw Error('Live actions are blocked. Check Offline only in Muse Glimmer.');
}

function resetApproval() {
  pending = undefined;
  $('approve').disabled = true;
  $('approval').hidden = true;
  $('home').hidden = false;
  $('summary').textContent = '';
}

action('review', async () => {
  await liveAllowed();
  const index = selected().index;
  const info = await run('review', {index, value:$('draft').value});
  const field = info.kind === 'field', submit = info.kind === 'submit';
  const details = [info.site, info.label];
  if (field) details.push(info.replaces ? 'Replace current text with:' : 'Insert:', JSON.stringify(info.value));
  if (submit) details.push(info.method, info.url, 'Fields', ...info.fields.map(pair => JSON.stringify(pair)));
  if (info.kind === 'link') details.push(info.url);
  $('summary').textContent = details.join('\n').replace(/[\u202a-\u202e\u2066-\u2069]/g, c => '\\u'+c.charCodeAt(0).toString(16));
  $('heading').textContent = field ? 'Change this field?' : submit ? 'Submit this form?' : 'Follow this link?';
  $('warning').textContent = field ? 'This site may save or send your text immediately, even before you press Submit.' :
    'This uses your signed-in session. The site can run its own actions. Check details before proceeding.';
  $('approve').textContent = field ? 'Fill once' : submit ? 'Submit once' : 'Open once';
  $('approval').hidden = false;
  $('home').hidden = true;
  $('approve').disabled = true;
  $('cancel').focus();
  pending = { index, token:info.token };
  setTimeout(() => { if (pending?.token === info.token) $('approve').disabled = false; }, 650);
  setTimeout(() => {
    if (pending?.token === info.token) { resetApproval(); status('Review expired. Nothing was sent.'); }
  }, 60000);
});
action('cancel', async () => { resetApproval(); await run('cancel'); status('Cancelled. No action taken.'); });
action('approve', async () => {
  const once = pending;
  resetApproval();
  if (!once) return;
  await liveAllowed();
  await run('apply', once);
  $('workspace').hidden = true;
  $('start').hidden = false;
  status('Action requested. Check the site for the result. Read again for another action.');
});
