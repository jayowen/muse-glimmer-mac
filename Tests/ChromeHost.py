"""Exercise the installed connector against a running Muse with disposable sample text."""
import json
import pathlib
import struct
import subprocess

host = pathlib.Path.home() / "Library/Application Support/com.jayowen.MuseGlimmerMac/MuseChromeHost"
origin = "chrome-extension://agjangiacjcajalllmanpdefnlkfocjp/"


def send(request, source=origin):
    body = json.dumps(request).encode()
    result = subprocess.run([host, source], input=struct.pack("<I", len(body)) + body,
                            capture_output=True, check=True, timeout=130).stdout
    assert len(result) >= 4 and struct.unpack("<I", result[:4])[0] == len(result) - 4
    return json.loads(result[4:])


assert "error" in send({"op": "status"}, "chrome-extension://wrong/")
assert "error" in send({"op": "submit"})
assert "error" in send({"op": "poll", "id": "other"})
state = send({"op": "status"})
print("Chrome bridge", state, flush=True)
assert state.get("ready")
answer = send({"op": "ask", "title": "Coffee sales", "text": "Coffee sold on Friday: 63 cups.",
               "question": "How many cups sold on Friday? Answer with the number."})
assert "63" in answer.get("answer", ""), answer
print("PASS native messaging, isolation, unsupported command rejection and local model answer")
