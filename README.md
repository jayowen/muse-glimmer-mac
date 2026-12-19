# Muse Glimmer for Mac

Chat with Meta’s Muse Glimmer 1.5 30B on your Mac. Ask a question, attach a photo, and watch the answer arrive. The app uses SwiftUI and AppKit. It starts a local `llama-server` when you open it and stops that server when you quit.

[![Watch the app read a coffee sales chart and answer a follow-up](Demo/Preview.png)](Demo/Muse-Glimmer.mp4)

[Watch the 22-second demo](https://raw.githubusercontent.com/jayowen/muse-glimmer-mac/main/Demo/Muse-Glimmer.mp4) · [Captions](Demo/Muse-Glimmer.srt)

The demo uses sample data and a real response from the Mac app. Playback is sped up. Jay’s narration was generated with his HeyGen voice.

## What you need

- An Apple silicon Mac with macOS 15 or later, Xcode, and CMake. The minimum memory needed has not been measured.
- The two files below from [Meta’s Muse Glimmer 1.5 GGUF release](https://huggingface.co/meta-models/Muse-Glimmer-1.5-30B-GGUF). Together they take about 17.4 GB on disk. Both are required, even for text chat.

| File | Purpose |
| --- | --- |
| `Muse-Glimmer-1.5-30B-INT4-Q4_K.gguf` | Language model |
| `mmproj-Muse-Glimmer-1.5-30B-INT4.gguf` | Image projector |

Keep existing files where they are. The app checks `~/.lmstudio/models/meta-models/Muse-Glimmer-1.5-30B-GGUF/` by default. You can select files elsewhere in Settings. LM Studio does not need to run.

## Build once

Start in an empty folder in Terminal. These commands put the two projects side by side and use the [tested llama.cpp revision](https://github.com/ggml-org/llama.cpp/commit/e922afc6eaafefa3aafe1ef5a806643171b46841). If you already have that server build, skip to the second block.

```sh
git clone https://github.com/ggml-org/llama.cpp.git
git -C llama.cpp checkout --detach e922afc6eaafefa3aafe1ef5a806643171b46841
cmake -S llama.cpp -B llama.cpp/build -DCMAKE_BUILD_TYPE=Release
cmake --build llama.cpp/build --config Release --target llama-server -j 4
```

```sh
git clone https://github.com/jayowen/muse-glimmer-mac.git
cd muse-glimmer-mac
bash Tools/build.sh
open 'App/Muse Glimmer.app'
```

The build saves the path to your sibling `llama.cpp/build/bin/llama-server` in the local app. If that build is missing, it checks `~/llama.cpp/build/bin/llama-server`. If you keep the files elsewhere, choose them in Settings on first launch.

Click the gear or press **⌘,**. Choose the `llama.cpp/build/bin/llama-server` you built and select both model files if needed. Click **Save and reload**. Leave the server alongside its libraries in the build folder.

Next time, double-click **Muse Glimmer.app** in Finder. No Terminal window is needed.

## Try it

1. Wait for **Ready**. Type a question and press **Return**. Use **Shift + Return** for a new line.
2. Click **Attach image** or drop one photo into the message box. Try asking “What’s in the foreground?” The app uses a resized copy up to 1,024 pixels on the long side. Choose a file under 40 MB.
3. Press **Esc** to stop a reply or **⌘N** to start a new chat. **Settings → Unload model** frees the model’s memory without closing your chats.

Chats live in memory until you quit. The server listens only on `127.0.0.1` and uses a fresh port and access key each time. The app leaves existing servers alone.

## Web and offline reading

Click **Web** beside **Attach image** or press **⇧⌘B**. Normal chat and image questions still run locally. The app never searches the web on its own.

- **Without internet**, choose **Open file** for a text, Markdown or HTML file, or **Saved** to search your local library. **Offline only** blocks live requests until you switch it off or quit. It does not change your Mac’s network settings.
- **To search**, type keywords and click **Search Bing**. Review the query and click **Allow once**. Choose a result to read the page, or click **Ask Muse** to answer from the first six snippets. Source links appear under the reply. Opening one requires a new approval.
- **To browse**, enter a public HTTPS address and click **Open URL**. Use **Links** or **Forms**. You can also type “Open the pricing link” or “Fill Name with Alex” in the lower box and click **Use controls**. Muse picks one of the first 50 controls. Check its choice. Filling a field only edits a local draft.
- **To ask about a page**, enter your question in the lower box and click **Ask Muse**. Leave it blank for a summary. Muse uses selected passages from long pages. Check important answers against the original text.
- **To keep a page**, click **Save offline**. The title, host, time and readable text stay in a plain text file at `~/Library/Application Support/com.jayowen.MuseGlimmerMac/Pages.json` until you remove the copy in **Saved**. This can include personal details visible on the page. The library holds 100 copies and does not keep live controls. Search within the library works offline.

### Before anything is sent

Every live search, page visit, form and redirect requires a separate click. Check the destination and exact data, including hidden form values. **Submit once** sends that form. **Cancel** discards the pending request. Stopping an already approved request cannot undo it. Bing sees approved search terms. A site you contact sees your IP address and the approved request. Your chat, attached images and model access key are never automatically added.

The built-in browser reads text and links, with simple same-site GET and POST forms. It does not connect to signed-in browser tabs, run page scripts, load remote media or keep cookies. Sites that require JavaScript, sign-in, uploads, passwords or complex controls may not work. Avoid sensitive transactions. Pages must be under 2 MB. The reader keeps up to 100,000 characters of text. Bing’s public results feed can change or be unavailable.

## Optional Chrome extension for signed-in tabs

Use **Muse Glimmer for Mac** in Chrome to ask about a tab where you are already signed in. The Mac app and the built-in Web reader also work without the extension.

### Set up once

1. Build the Mac app above. Quit it after saving anything you need from your chats. In the repository folder, run `bash Tools/install-chrome.sh`. Reopen **Muse Glimmer.app** and wait for **Ready**.
2. In desktop Google Chrome 126 or newer, open `chrome://extensions`. Enable **Developer mode**, click **Load unpacked**, and select the **ChromeExtension** folder inside this repository. Keep that folder in place. See [Chrome’s local installation guide](https://developer.chrome.com/docs/extensions/get-started/tutorial/hello-world#load-unpacked).
3. Open an HTTPS page. From the Extensions menu choose **Muse Glimmer for Mac**. Pin it for quicker access.

The installer registers a [native messaging helper](https://developer.chrome.com/docs/extensions/develop/concepts/native-messaging) for this extension ID in your macOS account. The helper uses a local message port. There is no new network listener. The extension uses [temporary access to the active tab](https://developer.chrome.com/docs/extensions/develop/concepts/activeTab), scripting and native messaging. It requests no cookie, history or all-sites permissions. Chrome’s Developer mode stays on for local extension development. Only load code you trust.

### Use it

- Optionally select text, then choose **Read this tab**. Expand the text preview before asking. Without a selection, the extension reads up to 55,000 characters of rendered text from the main page. This can include private information. The text, page title, site and question go to the local model when you click **Ask on my Mac**. Each question opens a fresh chat. Closing the popup discards its draft. You can still read or stop a running answer in the app.
- To draft a reply, ask for one and edit it in the popup. Choose a **Fill** field, click **Use reply as draft**, and review the exact text. Nothing is typed into the site while drafting. **Fill once** changes the field. A site may save or transmit that edit immediately.
- Choose **Open** to review a link. For supported forms, choose **Submit**, then **Review action**. Check the site, destination, method and fields before clicking **Submit once**. Each approval is single-use and expires after 60 seconds. A changed document, destination or form value requires a new review. Re-read the tab after an action.
- **Offline only** in the app blocks the extension’s live actions. You can still ask about an already open page. This setting does not stop Chrome or sites themselves from connecting to the internet.

The popup offers up to 180 controls. It skips complex submissions, hidden fields, password forms and cross-site submissions. Rich text editors, embedded frames and some web apps require manual interaction. Sites can run their own scripts when a field changes or a form is submitted. Muse cannot guarantee what those scripts do or intercept actions you take yourself. Avoid sensitive transactions. Test safely by reviewing a draft and clicking **Cancel**.

### Update or remove

After updating the code, rebuild the app, rerun the installer, restart Muse and click the extension’s reload icon in Chrome. To disconnect, remove **Muse Glimmer for Mac** in `chrome://extensions`. To remove the local helper too, quit Muse and remove only the following files from `~/Library/Application Support/` in Finder.

- `Google/Chrome/NativeMessagingHosts/com.jayowen.muse_glimmer.json`
- `com.jayowen.MuseGlimmerMac/MuseChromeHost`
- `com.jayowen.MuseGlimmerMac/BridgeID`

Keep `Pages.json` if you want to keep saved pages.

## Results and limits

The tested build answered a math question and its follow-up, described a landscape, and answered a question about the sky. Stopping a reply and sending another also worked.

- **Long waits.** On this setup, turning reasoning off left the model template at its highest setting. The app selects low effort and starts generation in the final answer field. This helped on the test prompts. Complex questions can still produce incomplete or incorrect answers.
- **Long chats.** The app shares a 4,096-token budget between the prompt, images, and reply. It allows up to 768 tokens per reply and flags when it leaves older messages out.
- **Model won’t load.** Check the three paths in Settings. An “unknown projector type” error can mean your server is too old. Use the revision above and the matching 1.5 projector.

## Test the local setup

With the two source folders side by side and the model files in the default folder, run `bash Tools/test.sh`. It runs its own server and checks the private listener, text, image follow-ups, cancellation, and shutdown. It uses the sample JPEG in the llama.cpp checkout. It ignores paths saved in the app.

The suite also tests browser commands with the local model, saved text after reopening, offline blocking, stale approvals, form encoding and redirects. It uses simulated sites and makes no live submissions. For a live check, search for “Swift programming language”, review the address, open Swift.org, save the text, turn on **Offline only**, and ask about the saved copy.


### Optional Chrome checks

With the app ready and the helper installed, `python3 Tests/ChromeHost.py` checks the local connection and adds one sample chat. If Playwright and Chromium are already available, `node Tests/ChromeControls.cjs` runs the popup and page logic with simulated Chrome APIs and a synthetic site. You can set `CHROMIUM_PATH` to a Chromium executable. The test intercepts submissions locally. For a live read-only check, open this repository in Chrome, ask which model it runs, then review and cancel a field edit.
