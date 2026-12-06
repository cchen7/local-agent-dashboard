#!/usr/bin/env python3
"""Build both real helper commands with an isolated entry-point binding (no real hooks)."""
import json
import math
import os
from pathlib import Path
import statistics
import subprocess
import tempfile
import time

ROOT = Path(__file__).resolve().parents[2] / "Packages/AgentDashKit/Sources"

def run():
    with tempfile.TemporaryDirectory(prefix="island-roundtrip-",dir="/private/tmp") as d:
        root = Path(d)
        home = root / "profile"; home.mkdir(mode=0o700)
        helpers = root / "test.app/Contents/Helpers"; helpers.mkdir(parents=True)
        for target, tool in (("ADHookCLI","adb-hook"),("ADHooksCLI","adb-hooks")):
            dest = root / target; dest.mkdir()
            main = dest / "main.swift"
            # These bindings exist only in this ephemeral QA build. Neither
            # shipping command accepts a profile/spool override or custom command.
            body = ("try? notify(home: home, arguments: Array(CommandLine.arguments.dropFirst()))" if tool=="adb-hook" else
                    "do { exit(try run(home: home, helpersDirectory: URL(fileURLWithPath:" +json.dumps(str(helpers))+
                    "), arguments: Array(CommandLine.arguments.dropFirst()))) } catch { exit(1) }")
            main.write_text("import Foundation\nimport Darwin\nlet home = URL(fileURLWithPath:"+json.dumps(str(home))+")\n"+body)
            sources = sorted((ROOT/"ADBridgeKit").glob("*.swift")) + (
                sorted((ROOT/"ADHooksKit").glob("*.swift")) if target=="ADHooksCLI" else []) + [
                p for p in sorted((ROOT/target).glob("*.swift")) if p.name!="main.swift"]
            subprocess.run(["/usr/bin/xcrun","swiftc","-swift-version","6","-O","-whole-module-optimization",
                            "-module-cache-path",str(root/"modules"),"-package-name","AgentDashKit",
                            "-D","ADBRIDGE_EMBEDDED",*map(str,sources),str(main),"-o",str(helpers/tool)],check=True)
        (home/".claude").mkdir(mode=0o700)
        (home/".copilot").mkdir(mode=0o700)
        (home/".codex").mkdir(mode=0o700)
        cfg=home/".claude/settings.json"; original=b'{\n  "model":  "unchanged"\n}\n';cfg.write_bytes(original)
        installer=str(helpers/"adb-hooks")
        def cmd(*args):
            return subprocess.run([installer,*args],capture_output=True,check=True).stdout
        cmd("install","--all","--dry-run"); assert cfg.read_bytes()==original and not (home/".agent-dashboard").exists()
        cmd("install","--all","--yes"); installed=cfg.read_bytes()
        cmd("install","--all","--yes"); assert cfg.read_bytes()==installed
        status = json.loads(cmd("status","--json"))["agents"]
        assert all(x["state"]=="installed" for x in status)
        registrations = {r["agent"]:r["installationID"] for r in status}
        spool=home/".agent-dashboard/island"
        bridge=str(home/".agent-dashboard/bin/adb-hook")
        def invocation(agent,event,registration=None):
            return [bridge,"--agent",agent,"--event",event,"--installation",registration or registrations[agent]]
        env={"PATH":"/usr/bin:/bin","TERM_PROGRAM":"Apple_Terminal"}
        latency=[]
        payload={"session_id":"fixture-A","hook_event_name":"SessionStart","cwd":"/demo/private-project",
                 "prompt":"synthetic-private-prompt-not-for-spool","tool_input":{"command":"synthetic-private-command"}}
        for _ in range(40):
            start=time.perf_counter_ns()
            reply=subprocess.run(invocation("claude","SessionStart"),input=json.dumps(payload).encode(),
                                 capture_output=True,env=env,timeout=2,check=True)
            latency.append((time.perf_counter_ns()-start)/1e6)
            assert reply.stdout==reply.stderr==b""
        envelope=list((spool/"events").glob("*.json"));assert len(envelope)==40
        assert all("synthetic-private" not in p.read_text() and p.stat().st_mode & 0o777 == 0o600 for p in envelope)
        assert json.loads(envelope[0].read_text())["terminal"]["bundle_id"]=="com.apple.Terminal"
        reply=subprocess.run(invocation("copilot","sessionStart"),
                             input=b'{"sessionId":"fixture-B","cwd":"/demo"}',capture_output=True,env=env,check=True)
        assert not reply.stdout and len(list((spool/"events").glob("*.json")))==41
        reply=subprocess.run(invocation("codex","SessionStart"),capture_output=True,env=env,check=True,
                             input=b'{"session_id":"fixture-C","hook_event_name":"SessionStart","cwd":"/demo","source":"startup"}')
        assert reply.stdout==reply.stderr==b"" and len(list((spool/"events").glob("*.json")))==42
        for event,body in [("PermissionRequest",b"{}"),("SessionStart",b"{"*300000)]:
            reply=subprocess.run(invocation("claude",event),input=body,capture_output=True,env=env,check=True)
            assert reply.stdout==reply.stderr==b""
        assert len(list((spool/"events").glob("*.json")))==42
        # A producer which forgets to close its stdin must not block the agent.
        with subprocess.Popen(invocation("claude","SessionStart"),
                              stdin=subprocess.PIPE,stdout=subprocess.PIPE,stderr=subprocess.PIPE,env=env) as proc:
            proc.stdin.write(b"{"); proc.stdin.flush()
            assert proc.wait(timeout=1)==0 and not proc.stdout.read() and not proc.stderr.read()
        cmd("uninstall","--all","--yes")
        assert cfg.read_bytes()==original and not (home/".copilot/hooks/agent-dashboard.json").exists()
        assert not (home/".codex/hooks.json").exists()
        assert not os.path.lexists(bridge)
        cmd("install","--agent","claude","--yes")
        fresh = next(x["installationID"] for x in json.loads(cmd("status","--json"))["agents"] if x["agent"] == "claude")
        assert fresh != registrations["claude"]
        reply = subprocess.run(invocation("claude","SessionStart"),input=json.dumps(payload).encode(),
                               capture_output=True,env=env,timeout=2,check=True)
        assert reply.stdout==reply.stderr==b"" and len(list((spool/"events").glob("*.json")))==42
        cmd("uninstall","--agent","claude","--yes")
        assert cfg.read_bytes()==original and not os.path.lexists(bridge)
        p95=sorted(latency)[math.ceil(len(latency)*.95)-1]
        print(f"PASS disposable command round-trip, 40 Claude + 1 Copilot + 1 Codex events, p95={p95:.2f} ms (median={statistics.median(latency):.2f} ms)")
        if p95>50: raise RuntimeError("NFR-I3 local p95 exceeds 50 ms")

if __name__=="__main__":
    run()
