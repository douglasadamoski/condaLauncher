#!/usr/bin/env python3
"""Run a command on a pseudo terminal, answering prompts: pty_drive.py STEPS.json CMD ARGS...
STEPS.json = [["text to wait for", "line to send"], ...]. Prints the whole transcript, exits with the command's rc
(97 when a prompt never showed up)."""
import json, os, pty, select, sys, time
steps = json.load(open(sys.argv[1])); cmd = sys.argv[2:]
pid, fd = pty.fork()
if pid == 0:
    env = {k: v for k, v in os.environ.items() if k != "CL_NO_TTY"}; env["TERM"] = "xterm"
    os.execvpe(cmd[0], cmd, env)
buf = ""; whole = ""; rc = None; deadline = time.time() + 40; si = 0
def pump(t):
    global buf, whole
    r, _, _ = select.select([fd], [], [], t)
    if not r: return True
    try: d = os.read(fd, 4096)
    except OSError: return False
    if not d: return False
    s = d.decode("utf-8", "replace"); buf += s; whole += s; return True
def child_done():
    global rc
    p, st = os.waitpid(pid, os.WNOHANG)
    if p: rc = os.waitstatus_to_exitcode(st); return True
    return False
while time.time() < deadline:
    if si < len(steps) and steps[si][0] in buf:
        buf = buf.split(steps[si][0], 1)[1]; time.sleep(0.15)
        os.write(fd, (steps[si][1] + "\n").encode()); si += 1; continue
    pump(0.1)
    if child_done(): break
# the child has exited; a detached server may still hold the terminal open, so drain only what is there
while select.select([fd], [], [], 0.3)[0] and pump(0.1): pass
if rc is None:
    os.kill(pid, 9); os.waitpid(pid, 0); rc = 98
sys.stdout.write(whole.replace("\r", ""))
sys.exit(97 if si < len(steps) else rc)
