#!/usr/bin/env python3
"""Generate synthetic Connected records only under a fresh, private, UUID-named temp root."""
import argparse
import base64
import datetime
import json
import os
import re
import stat
import time
import uuid
from contextlib import ExitStack

flags = os.O_DIRECTORY | os.O_RDONLY | os.O_NOFOLLOW

def run():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("action", choices=["prepare", "start", "prompt", "end"])
    parser.add_argument("--id", required=True, type=uuid.UUID)
    parser.add_argument("--session", default="qa-island-unindexed")
    parser.add_argument("--terminal", choices=["Terminal", "Ghostty"])
    parser.add_argument("--precise-jump-fixture", action="store_true", help="use only the SyntheticQA mock driver stamp")
    opts = parser.parse_args()
    if not re.fullmatch(r"qa-[a-z0-9-]{1,64}", opts.session):
        parser.error("use a synthetic qa- session ID")
    if opts.precise_jump_fixture and opts.terminal != "Ghostty":
        parser.error("the precise fixture requires --terminal Ghostty")
    installation = str(opts.id).upper()
    leaf = "AgentDashboard-IslandQA-" + installation
    with ExitStack() as cleanup:
        def keep(fd):
            cleanup.callback(os.close, fd)
            return fd
        def child(parent, name, create=False):
            if create:
                os.mkdir(name, mode=0o700, dir_fd=parent)
            fd = keep(os.open(name,flags,dir_fd=parent))
            info = os.fstat(fd)
            if info.st_uid != os.getuid() or stat.S_IMODE(info.st_mode) != 0o700:
                raise ValueError("fixture directory is not private")
            return fd
        def put(folder, name, obj):
            tmp = ".adb-" + str(uuid.uuid4()).upper() + ".tmp"
            fd = os.open(tmp,os.O_CREAT|os.O_EXCL|os.O_WRONLY|os.O_NOFOLLOW,0o600,dir_fd=folder)
            with os.fdopen(fd,"w") as f:
                json.dump(obj,f)
            os.rename(tmp,name,src_dir_fd=folder,dst_dir_fd=folder)
        preparing = opts.action == "prepare"
        temp = keep(os.open("/private/tmp",flags))
        root = child(temp,leaf,preparing)  # preparation refuses every existing root
        home = child(root,"home",preparing)
        base = child(home,".agent-dashboard",preparing)
        spool = child(base,"island",preparing)
        events = child(spool,"events",preparing)
        sessions = child(spool,"sessions",preparing)
        now = time.time()
        iso = datetime.datetime.fromtimestamp(now,datetime.timezone.utc).isoformat(timespec="milliseconds").replace("+00:00","Z")
        if preparing:
            put(spool,"installer-status.json",{"v":1,"updatedAt":iso,"agents":[
                {"agent":"claude","state":"installed","configPath":"~/.claude/settings.json","installationID":installation},
                {"agent":"copilot","state":"notInstalled","configPath":"~/.copilot/hooks/agent-dashboard.json"}]})
        eid = str(uuid.uuid4()).upper()
        event = {"v":1,"kind":"event","id":eid,"agent":"claude","installation_id":installation,"session_id":opts.session,"ts":iso,
                 "event":{"prepare":"session_start","start":"session_start","prompt":"prompt_submit","end":"session_end"}[opts.action]}
        if opts.terminal and opts.action in ("prepare","start"):
            event["terminal"] = {"bundle_id":{"Terminal":"com.apple.Terminal","Ghostty":"com.mitchellh.ghostty"}[opts.terminal],
                                 "cwd":"/example/island-demo","tty":"/dev/ttys990"}
            if opts.precise_jump_fixture:
                event["terminal"]["process"] = {"pid":4242,"startedAtMicros":1234567}
        journal_name = "claude-" + installation + "-" + base64.b32encode(opts.session.encode()).decode().rstrip("=").lower()
        try:
            os.mkdir(journal_name,mode=0o700,dir_fd=sessions)
        except FileExistsError:
            pass
        journal = child(sessions,journal_name)
        order = {"session_start":0,"prompt_submit":1,"session_end":2}[event["event"]]
        filename = f"{int(now*1000)*10+order:016d}-{eid}.json"
        put(journal,filename,event)
        if not preparing:
            put(events,filename,event)
        print(f"/private/tmp/{leaf}/home/.agent-dashboard/island")

if __name__ == "__main__":
    run()
