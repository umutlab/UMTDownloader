"""Desktop stand-in for the native `_umt` module: same functions, real ffmpeg and Node.js."""

import json
import subprocess

events = []
cancelled_jobs = set()
tool_calls = []


def event(job, payload):
    events.append((job, json.loads(payload)))


def cancelled(job):
    return job in cancelled_jobs


def run_tool(job, tool, argv):
    tool_calls.append([tool, *argv])
    done = subprocess.run([tool, *argv], capture_output=True, stdin=subprocess.DEVNULL)
    return done.returncode, (done.stdout + done.stderr).decode(errors='replace')


def solve_js(code):
    # Mirrors JSSolver.swift, which passes the same wrapper to callAsyncJavaScript.
    wrapper = r'''
    const AsyncFunction = (async () => {}).constructor;
    const code = require('fs').readFileSync(0, 'utf8');
    const body = `const __out = []; const console = { log: (...a) => __out.push(a.join(" ")) };
    ${code}
    return __out.join("\\n");`;
    new AsyncFunction(body)().then(r => process.stdout.write(r), e => { process.stderr.write(String(e)); process.exit(1); });
    '''
    done = subprocess.run(['node', '-e', wrapper], input=code.encode(), capture_output=True)
    if done.returncode:
        raise RuntimeError(done.stderr.decode())
    return done.stdout.decode()


def aes_cbc_decrypt(key, iv, data):
    from yt_dlp.aes import aes_cbc_decrypt as decrypt
    return bytes(decrypt(*map(list, (data, key, iv))))
