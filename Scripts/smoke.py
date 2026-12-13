#!/usr/bin/env python3
"""Talks to katex-language-server over standard input and output: initialize,
open a broken formula, read its diagnostics, shut down, exit."""
import json, subprocess, sys

def frame(message):
    body = json.dumps(message).encode()
    return b"Content-Length: %d\r\n\r\n" % len(body) + body

def read(stream):
    length = None
    while True:
        line = stream.readline()
        if not line:
            sys.exit("server closed the stream")
        if line in (b"\r\n", b"\n"):
            break
        name, _, value = line.decode().partition(":")
        if name.lower() == "content-length":
            length = int(value)
    return json.loads(stream.read(length))

server = subprocess.Popen([sys.argv[1]], stdin=subprocess.PIPE, stdout=subprocess.PIPE)
def send(message):
    server.stdin.write(frame(message)); server.stdin.flush()

send({"jsonrpc": "2.0", "id": 1, "method": "initialize", "params": {"capabilities": {}}})
result = read(server.stdout)
assert result["id"] == 1 and "completionProvider" in result["result"]["capabilities"], result
send({"jsonrpc": "2.0", "method": "initialized", "params": {}})
send({"jsonrpc": "2.0", "method": "textDocument/didOpen", "params": {"textDocument": {
    "uri": "file:///a.katex", "languageId": "katex", "version": 1, "text": "\\frac{a}{"}}})
while True:
    message = read(server.stdout)
    if message.get("method") == "textDocument/publishDiagnostics":
        assert message["params"]["diagnostics"], message
        print("diagnostic:", message["params"]["diagnostics"][0]["message"])
        break
send({"jsonrpc": "2.0", "id": 2, "method": "shutdown"})
while read(server.stdout).get("id") != 2:
    pass
send({"jsonrpc": "2.0", "method": "exit"})
code = server.wait(timeout=30)
assert code == 0, code
print("ok")
