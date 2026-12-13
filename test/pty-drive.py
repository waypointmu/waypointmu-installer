#!/usr/bin/env python3
"""Runs a command on a pseudo-terminal, as a person would: waits for each prompt and types the answer.

    pty-drive.py "COMMAND" "prompt text=>answer" ["prompt text=>answer" ...]

Prints what the command wrote. Exits 1 if a prompt never appeared (within 120 s) and otherwise with the command's own
status, so a test can say "this run must ask this, then this".
"""
import os, pty, select, sys, time

cmd = sys.argv[1]
steps = [a.split("=>", 1) for a in sys.argv[2:]]
pid, fd = pty.fork()
if pid == 0:
    os.execvp("sh", ["sh", "-c", cmd])
seen, used, status = "", 0, None
deadline = time.time() + 120
while time.time() < deadline:
    ready, _, _ = select.select([fd], [], [], 0.5)
    if ready:
        try:
            data = os.read(fd, 4096).decode(errors="replace")
        except OSError:
            data = ""
        if data:
            seen += data
            sys.stdout.write(data.replace("\r", ""))
            sys.stdout.flush()
    if used < len(steps) and steps[used][0] in seen:
        seen = ""
        os.write(fd, (steps[used][1] + "\n").encode())
        used += 1
    done, st = os.waitpid(pid, os.WNOHANG)
    if done:
        status = os.waitstatus_to_exitcode(st)
        break
if status is None:
    os.kill(pid, 9)
    print("\n[pty-drive: timed out]")
    sys.exit(1)
if used < len(steps):
    print("\n[pty-drive: the prompt %r never appeared]" % steps[used][0])
    sys.exit(1)
sys.exit(status)
