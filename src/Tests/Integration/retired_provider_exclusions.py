"""Check the bundled CLIProxyAPI against retired auth files without real credentials."""
import json
import pathlib
import socket
import subprocess
import tempfile
import time
import urllib.error
import urllib.request


RESOURCES = pathlib.Path(__file__).resolve().parents[2] / "Sources/Resources"


def check(kind, model, prefix):
    with tempfile.TemporaryDirectory(prefix="droidproxy-retired-") as directory:
        root = pathlib.Path(directory)
        auth = root / "auth"
        auth.mkdir()
        saved = auth / f"{kind}-test.json"
        credential = json.dumps({
            "type": kind,
            "access_token": "test-token",
            "expired": "2099-01-01T00:00:00Z",
            "device_id": "test-device",
            "base_url": "http://127.0.0.1:1/v1",
        })
        saved.write_text(credential)
        with socket.socket() as sock:
            sock.bind(("127.0.0.1", 0))
            port = sock.getsockname()[1]
        config = root / "config.yaml"
        config.write_text((RESOURCES / "config.yaml").read_text()
                          .replace("port: 8318", f"port: {port}")
                          .replace("~/.cli-proxy-api", str(auth))
                          .replace('proxy-url: ""', 'proxy-url: "http://127.0.0.1:1"'))
        log = root / "backend.log"
        with log.open("w") as output:
            process = subprocess.Popen(
                [str(RESOURCES / "cli-proxy-api"), "--config", str(config)],
                cwd=root, stdout=output, stderr=output,
            )
            try:
                for _ in range(100):
                    if "full client load complete" in log.read_text():
                        break
                    if process.poll() is not None:
                        raise AssertionError("Backend stopped before loading credentials")
                    time.sleep(0.05)
                else:
                    raise AssertionError("Backend did not load credentials")

                base = f"http://127.0.0.1:{port}/v1"
                with urllib.request.urlopen(f"{base}/models", timeout=5) as response:
                    models = json.load(response)["data"]
                assert not any(entry["id"].startswith(prefix) for entry in models), models

                request = urllib.request.Request(f"{base}/chat/completions", data=json.dumps({
                    "model": model, "messages": [{"role": "user", "content": "test"}],
                }).encode(), headers={"Content-Type": "application/json"})
                try:
                    with urllib.request.urlopen(request, timeout=5):
                        raise AssertionError("A retired model is still routable")
                except urllib.error.HTTPError as error:
                    message = json.load(error)["error"]["message"]
                    assert "unknown provider" in message.lower(), (error.code, message)
                assert saved.read_text() == credential
            finally:
                process.terminate()
                try:
                    process.wait(timeout=5)
                except subprocess.TimeoutExpired:
                    process.kill()
                    process.wait()
    print(f"PASS: {kind} credentials stay on disk but expose no {prefix} models")


if __name__ == "__main__":
    for auth_type in ("kimi", "kimi-ai", "kimi.ai", "kimi.com"):
        check(auth_type, "kimi-k3.1-pro", "kimi-")
    for auth_type in ("meta", "muse"):
        check(auth_type, "muse-wonder-1.0", "muse-")
