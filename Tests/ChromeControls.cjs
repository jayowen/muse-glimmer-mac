// Offline browser QA. Two synthetic pages stand in for a signed-in tab and Chrome's popup.
// Chrome API plumbing is simulated. All page requests are answered in memory.
const { chromium } = require("playwright");
const assert = require("node:assert/strict");
const path = require("node:path");
const fs = require("node:fs");
const root = path.resolve(__dirname, "../ChromeExtension");
const manifest = require(path.join(root, "manifest.json"));
assert.deepEqual(manifest.permissions, ["activeTab","scripting","nativeMessaging"]);
assert(!manifest.content_scripts && !manifest.host_permissions && !manifest.background);
const fixture = '<title>Sample account</title><h1>Welcome back</h1><p>Friday sales: 63 cups.</p>' +
  '<p hidden>INVISIBLE</p><textarea hidden>NOTES</textarea><p contenteditable>UNSENT</p>' +
  '<form method="post" action="/sample"><label>Name <input name="person" value="Old"></label>' +
  '<button type="submit">Join</button></form><a href="/prices">Pricing</a>' +
  '<form><input type="password" value="SECRET"><button>Unsafe</button></form>' +
  '<form action="https://other.example/"><button>Cross origin</button></form>' +
  '<form><input type="hidden" name="token" value="HIDDEN"><button>Hidden</button></form>';

async function main() {
  const browser = await chromium.launch({executablePath: process.env.CHROMIUM_PATH || undefined, headless:true});
  try {
    const context = await browser.newContext();
    context.setDefaultTimeout(5000);
    const navigations = [];
    await context.route("**/*", route => {
      const {hostname,pathname} = new URL(route.request().url());
      if (hostname === "fixture.example") {
        navigations.push(pathname);
        return route.fulfill({contentType:"text/html",body:fixture});
      }
      if (hostname === "popup.example" && ["/popup.html","/popup.js","/tab.js","/popup.css","/icon32.png"].includes(pathname))
        return route.fulfill({path:path.join(root,pathname)});
      return route.abort();
    });
    const tab = await context.newPage();
    await tab.goto("https://fixture.example/");
    await tab.evaluate(() => {
      window.submits = window.edits = 0;
      document.addEventListener("submit", e => { e.preventDefault(); window.submits++; });
      document.addEventListener("input", () => { window.edits++; });
    });
    const source = fs.readFileSync(path.join(root,"tab.js"),"utf8");
    await tab.addScriptTag({content:source.replace("export function inTab", "window.inTab = function inTab")});
    const popup = await context.newPage();
    const errors = [];
    popup.on("pageerror", err => errors.push(err.message));
    let lastApply;
    const inject = async args => tab.evaluate(args => window.inTab(...args),args);
    await popup.exposeFunction("inject", async args => {
      if (args[0] === "apply") lastApply = args;
      return inject(args);
    });
    await popup.addInitScript(() => {
      window.chrome = window.chrome || {};
      chrome.tabs = {query: async () => [{id:1,url:"https://fixture.example/"}]};
      chrome.scripting = {executeScript: async ({args,target}) => {
        if (args[0] !== "read" && target.documentIds?.[0] !== "fixture") throw Error("Document not pinned");
        return [{result:await window.inject(args), documentId:"fixture"}];
      }};
      chrome.runtime = {sendNativeMessage:async (_,request) =>
        request.op === "status" ? {offline:!!window.offline} : {answer:"Draft name"}};
    });
    await popup.goto("https://popup.example/popup.html");
    const click = id => popup.locator("#"+id).click();
    const choose = label => popup.locator("#control").selectOption({label});
    const counts = () => tab.evaluate(() => [window.edits,window.submits]);
    const initial = await inject(["read",{}]);
    const index = initial.controls.find(item => item.kind === "submit").index;
    const target = { id:initial.id, index };
    assert((await inject(["apply",target])).error);
    const expired = await inject(["review",target]);
    await tab.evaluate(() => { window.museSession.pending.expires = Date.now()-1; });
    assert((await inject(["apply",{...target,token:expired.token}])).error);
    const denied = await inject(["review",target]);
    await inject(["cancel",target]);
    assert((await inject(["apply",{...target,token:denied.token}])).error);
    const stale = await inject(["review",target]);
    await tab.evaluate(() => { document.querySelector("form").action = "/other"; });
    assert((await inject(["apply",{...target,token:stale.token}])).error);
    await tab.evaluate(() => { document.querySelector("form").action = "/sample"; });
    assert.deepEqual(await counts(),[0,0]);
    await click("read");
    await popup.locator("#workspace").waitFor();
    const extract = await popup.textContent("#extract");
    assert.match(extract,/Friday sales/);
    assert(!/INVISIBLE|NOTES|UNSENT|SECRET|HIDDEN|Old/.test(extract));
    assert.deepEqual(await popup.locator("option").allTextContents(),["Fill · Name","Open · Pricing","Submit · Join"]);
    await click("ask");
    await click("useDraft");
    await click("review");
    await popup.locator("#approval").waitFor();
    assert.match(await popup.innerText("#summary"), /Draft name/);
    assert.deepEqual(await counts(),[0,0]);
    await click("cancel");
    await click("review");
    await click("approve");
    await popup.locator("#start").waitFor();
    assert.deepEqual(await counts(),[1,0]);
    assert((await inject(lastApply)).error);
    await click("read");
    await choose("Submit · Join");
    await click("review");
    await popup.locator("#approval").waitFor();
    assert.match(await popup.innerText("#summary"),/Draft name/);
    await tab.evaluate(() => document.querySelector("input").value = "Changed");
    await click("approve");
    await popup.getByText(/page changed/).waitFor();
    assert.deepEqual(await counts(),[1,0]);
    await click("refresh");
    await choose("Submit · Join");
    await click("review");
    await popup.locator("#approval").waitFor();
    await popup.keyboard.press("Enter");
    await popup.locator("#workspace").waitFor();
    assert.deepEqual(await counts(),[1,0]);
    await click("review");
    await click("approve");
    await popup.locator("#start").waitFor();
    assert((await inject(lastApply)).error);
    assert.deepEqual(await counts(),[1,1]);
    await click("read");
    await choose("Open · Pricing");
    await click("review");
    await popup.locator("#approval").waitFor();
    await popup.evaluate(() => window.offline = true);
    await click("approve");
    await popup.getByText(/blocked/).waitFor();
    assert.deepEqual(navigations,["/"]);
    await popup.evaluate(() => window.offline = false);
    await click("review");
    await click("approve");
    await tab.waitForURL("https://fixture.example/prices");
    assert.deepEqual(navigations,["/","/prices"]);
    assert.deepEqual(errors,[]);
    console.log("PASS tab extraction, draft, expiry, cancel, one-time fill, stale form and destination, Return, explicit submit, replay, offline and navigation");
  } finally {
    await browser.close();
  }
}
main().catch(error => {console.error(error); process.exitCode = 1;});
