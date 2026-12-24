#!/usr/bin/env python3
"""Two live Codex threads, a disposable MCP and a local Unix socket. No model turns."""
import json
import os
from pathlib import Path
import signal
import subprocess
import tempfile
import time

from refresh_mcp import Codex, MARKER, refresh, timeout


def install(exe, version):
    staged = exe.with_suffix(".new")
    staged.write_text("""#!/usr/bin/env python3
import json, sys, time
from pathlib import Path
v = """ + repr(version) + """
for line in sys.stdin:
    r = json.loads(line)
    if 'id' not in r:
        continue
    p = r.get('params', {})
    if r['method'] == 'tools/call' and p['arguments'].get('old') == 'hold':
        Path(__file__).with_name('running').touch()
        time.sleep(3)
    tool = {'name': 'generation', 'description': v,
            'inputSchema': {'type': 'object', 'properties': {v: {'type': 'string'}}}}
    result = {
        'initialize': {'serverInfo': {'name': 'divetap', 'version': v},
                       'protocolVersion': p.get('protocolVersion'), 'capabilities': {'tools': {}}},
        'tools/list': {'tools': [tool]},
        'tools/call': {'content': [{'type': 'text', 'text': v}]},
    }.get(r['method'], {})
    print(json.dumps({'jsonrpc': '2.0', 'id': r['id'], 'result': result}), flush=True)
""")
    staged.chmod(0o700)
    staged.replace(exe)


def exercise(home, exe):
    with Codex(home) as client:
        threads = [client.call("thread/start", {"cwd": str(home), "ephemeral": True})["thread"]["id"]
                   for _ in range(2)]

        def request(thread, args):
            return {"threadId": thread, "server": "divetap", "tool": "generation", "arguments": args}

        def generations():
            for tid in threads:
                data = client.call("mcpServerStatus/list", {"threadId": tid, "serverName": "divetap"})["data"]
                catalog = next(row["tools"] for row in data if row["name"] == "divetap")
                schema = catalog["generation"]["inputSchema"]["properties"]
                reply = client.call("mcpServer/tool/call", request(tid, {}))
                yield list(schema), reply["content"][0]["text"]

        assert list(generations()) == [(["old"], "old")] * 2
        client.send({"method": "mcpServer/tool/call", "id": 9000, "params": request(threads[0], {"old": "hold"})})
        for _ in range(100):
            if exe.with_name("running").exists():
                break
            time.sleep(0.03)
        assert exe.with_name("running").exists()
        install(exe, "new")
        assert refresh(home, automatic=True)
        while True:
            reply = client.receive()
            if reply.get("id") == 9000 and "method" not in reply:
                assert reply["result"]["content"][0]["text"] == "old"
                break
        for _ in range(30):
            if list(generations()) == [(["new"], "new")] * 2:
                break
            time.sleep(.1)
        else:
            raise AssertionError("Old implementation or catalog persisted")
        saved = (home / "config.toml").read_bytes()
        assert refresh(home, automatic=True)
        assert (home / "config.toml").read_bytes() == saved
        assert MARKER.encode() in saved
        assert b"keep-me" in saved and b"KEEP_SETTING" in saved
        assert b"# preserve comment" in saved
        print("Two existing threads, in-flight reply, updated schemas, settings and repeated install passed.")


def main():
    with tempfile.TemporaryDirectory(dir="/tmp") as tmp:
        home = Path(tmp).resolve()
        os.environ["CODEX_HOME"] = str(home)
        exe = home / "skills/divetap/scripts/divetap"
        exe.parent.mkdir(parents=True)
        install(exe, "old")
        (home / "config.toml").write_text(
            '# preserve comment\n[mcp_servers.keep-me]\nenabled = false\ncommand = "/usr/bin/false"\n'
            '[mcp_servers.divetap]\ncommand = ' + json.dumps(str(exe)) +
            '\nargs = ["mcp"]\n[mcp_servers.divetap.env]\nKEEP_SETTING = "yes"\n')
        assert not refresh(home)
        path = Codex(home).path
        path.parent.mkdir(exist_ok=True)
        proc = subprocess.Popen(["codex", "--no-daemon", "app-server", "--listen", "unix://" + str(path)],
                                cwd=home, start_new_session=True, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
        try:
            for _ in range(100):
                if path.is_socket() or proc.poll() is not None:
                    break
                time.sleep(.05)
            assert path.is_socket()
            exercise(home, exe)
        finally:
            if proc.poll() is None:
                os.killpg(proc.pid, signal.SIGTERM)
                proc.wait(timeout=5)


if __name__ == "__main__":
    signal.signal(signal.SIGALRM, timeout)
    signal.alarm(45)
    main()
