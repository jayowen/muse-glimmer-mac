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

## Results and limits

The tested build answered a math question and its follow-up, described a landscape, and answered a question about the sky. Stopping a reply and sending another also worked.

- **Long waits.** On this setup, turning reasoning off left the model template at its highest setting. The app selects low effort and starts generation in the final answer field. This helped on the test prompts. Complex questions can still produce incomplete or incorrect answers.
- **Long chats.** The app shares a 4,096-token budget between the prompt, images, and reply. It allows up to 768 tokens per reply and flags when it leaves older messages out.
- **Model won’t load.** Check the three paths in Settings. An “unknown projector type” error can mean your server is too old. Use the revision above and the matching 1.5 projector.

## Test the local setup

With the two source folders side by side and the model files in the default folder, run `bash Tools/test.sh`. It runs its own server and checks the private listener, text, image follow-ups, cancellation, and shutdown. It uses the sample JPEG in the llama.cpp checkout. It ignores paths saved in the app.
