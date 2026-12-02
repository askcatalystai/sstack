#!/usr/bin/env bash
# Exercise local tooling with disposable repositories and synthetic external services.
set -u
# Keep fixture Git operations inside the disposable repositories.
unset GIT_DIR GIT_WORK_TREE GIT_COMMON_DIR GIT_INDEX_FILE GIT_OBJECT_DIRECTORY GIT_ALTERNATE_OBJECT_DIRECTORIES GIT_PREFIX
here=$(cd "$(dirname "$0")" && pwd); t=$(mktemp -d); trap 'rm -rf "$t"' EXIT; fail=0
ok() { if [ "$2" = "$3" ]; then echo "ok   $1"; else echo "FAIL $1 (want $3, got $2)"; fail=1; fi; }
export GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@t GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@t

git init -q "$t/mode"
cd "$t/mode" || exit 1
common=$(git rev-parse --path-format=absolute --git-common-dir)
legacy=$common/sid-''gate
mkdir -p "$legacy"
printf 'lane=full\ncoder=claude\nreviewers=astra\n' > "$legacy/mode"
printf '2026-11-13T00:00:00Z\treviewers\tastra\toperator preference\n' > "$legacy/mode.log"
ok "mode reads saved reviewer preferences" "$("$here/sid-mode.sh" get reviewers)" astra
"$here/sid-mode.sh" set ui sol
"$here/sid-mode.sh" > "$t/mode-out"
grep -q '^reviewers: 2026-11-13T00:00:00Z, operator preference$' "$t/mode-out"
ok "setting a mode preserves saved preferences and notes" "$?" 0
"$here/sid-mode.sh" get lane >/dev/null 2>&1; ok "mode refuses the removed setting" "$?" 1
for pair in 'coder claude' 'ui sol' 'reviewers none'; do
  read -r key value <<< "$pair"; "$here/sid-mode.sh" set "$key" "$value" --note 'operator test'
  ok "mode $key round-trips" "$("$here/sid-mode.sh" get "$key")" "$value"
done
"$here/sid-mode.sh" > "$t/mode-out"; grep -q 'coder: .*operator test' "$t/mode-out"; ok "mode display includes time and reason" "$?" 0
"$here/sid-mode.sh" set surprise fast >/dev/null 2>&1; ok "mode refuses unknown key" "$?" 1
"$here/sid-mode.sh" set ui turbo >/dev/null 2>&1; ok "mode refuses unknown value" "$?" 1
"$here/sid-mode.sh" get surprise >/dev/null 2>&1; ok "mode get refuses unknown key" "$?" 1
git init -q --bare -b main "$t/hook-origin.git"; git clone -q "$t/hook-origin.git" "$t/hook-repo" 2>/dev/null; cd "$t/hook-repo" || exit 1; echo a > a; git add -A; git commit -qm a; ln -s "$here/pre-push.sh" .git/hooks/pre-push
git push -q origin main 2>/dev/null; ok "the hook refuses a direct push to main" "$?" 1; git ls-remote --exit-code origin refs/heads/main >/dev/null; ok "and main doesn't move" "$?" 2
git push -q origin HEAD:refs/heads/work 2>/dev/null; ok "a branch still pushes" "$?" 0
git push -q --no-verify origin main 2>/dev/null; ok "--no-verify bypasses it" "$?" 0
echo m > models.md; git add -A; git commit -qm models; git push -q origin main 2>/dev/null; ok "a models.md change alone can push" "$?" 0
echo n > models.md; echo b > b; git add -A; git commit -qm both; git push -q origin main 2>/dev/null; ok "models.md with anything else can't" "$?" 1
git reset -q --hard HEAD~1; echo r > rules.md; git add -A; git commit -qm rules; git push -q origin main 2>/dev/null; ok "a rules.md change alone can push" "$?" 0
echo n > models.md; echo s > rules.md; git add -A; git commit -qm two; git push -q origin main 2>/dev/null; ok "models.md and rules.md together can push" "$?" 0
echo t > rules.md; echo b > b; git add -A; git commit -qm both; git push -q origin main 2>/dev/null; ok "rules.md with anything else can't" "$?" 1
git reset -q --hard HEAD~1; git rm -q models.md; git commit -qm gone; git push -q --no-verify origin main; echo code > code; git add -A; git commit -qm code; git push -q --no-verify origin main; git mv code models.md; git commit -qm renamed; git push -q origin main 2>/dev/null; ok "a rename into models.md can't hide a deleted file" "$?" 1
git reset -q --hard HEAD~1; git push -q origin --delete main 2>/dev/null; ok "deleting main is refused" "$?" 1
# Docker tests assert observable selections and run arguments, independent of shell/Python internals.
mkdir -p "$t/docker-bin"
export DOCKER_TEST_DIR="$t/docker-fixture"
mkdir -p "$DOCKER_TEST_DIR"
cat > "$t/docker-bin/docker" <<'PY'
#!/usr/bin/env python3
import datetime, json, os, sys
from pathlib import Path
p = Path(os.environ['DOCKER_TEST_DIR']); a = sys.argv[1:]
with (p/'calls').open('a') as f: f.write(json.dumps(a)+'\n')
def emit(data): print(json.dumps(data))
def container(name, hours, status='exited', labels=None, started_at=None, finished_at=None):
    at = (datetime.datetime.now(datetime.timezone.utc) - datetime.timedelta(hours=hours)).isoformat()
    started_at = started_at if started_at is not None else at
    finished_at = finished_at if finished_at is not None else at
    return dict(Created=at, Id=name, Name='/'+name, Config=dict(Labels=labels or {}), State=dict(Status=status, Running=status=='running', StartedAt=started_at, FinishedAt=finished_at), NetworkSettings=dict(Ports={'5432/tcp':[dict(HostIp='127.0.0.1' if name in ('throw-old', 'new-db') else '0.0.0.0', HostPort='54321')]}), Mounts=[dict(Type='volume', Name='precious_named_volume')])
throw = {'sidstack.throwaway':'1'}; compose = {'com.docker.compose.project':'keep'}
unset = '0001-01-01T00:00:00Z'
cs = [container('plain-old', 25), container('throw-exited', .1, labels=throw),
      container('throw-old', 9, 'running', throw), container('compose-running', 50, 'running', {**throw, **compose}),
      container('compose-exited', 50, labels=compose), container('plain-running', 50, 'running'),
      container('plain-young', 23), container('throw-young', 1, 'running', throw),
      container('plain-unset-finished', 50, finished_at=unset),
      container('throw-unset-started', 3, 'running', throw, started_at=unset)]
if (p/'lifecycle').exists():
    cs += [container('throw-session', 3, 'running', throw)]
    for status in ('created', 'dead'):
        for age in (1, 3):
            cs.append(container(f'{status}-{age}', age, status, throw, started_at=unset))
        for value in (unset, 'unreadable', ''):
            c = container(f'{status}-unknown-{len(cs)}', 50, status, throw)
            c['Created'] = value
            cs.append(c)
        c = container(f'{status}-missing', 50, status, throw)
        del c['Created']
        cs.append(c)
    cs.append(container('compose-created', 50, 'created', {**throw, **compose}))
if a == ['info']:
    sys.exit(1 if (p/'down').exists() else 0)
elif a[0] == 'version': emit(dict(Server=dict(Version='29.9.2', ApiVersion='1.56'), Client=dict(ApiVersion='1.56')))
elif a[:2] == ['system','df']:
    if (p/'df-fail').exists(): sys.exit('cannot read system df')
    emit(dict(Size='bad' if (p/'df-invalid').exists() else '1GB'))
elif a[0] == 'ps': print('\n'.join(c['Id'] for c in cs if '--filter' not in a or c['Config']['Labels'].get('sidstack.throwaway') == '1'))
elif a[0] == 'inspect':
    emit([next((c for c in cs if c['Id']==a[1]), container('new-db', 0, 'running', throw))])
elif a[:2] == ['image','inspect']:
    sys.exit(1 if (p/'missing-image').exists() else 0)
elif a[0] == 'run': print('new-db')
elif a[0] == 'exec': pass
elif a[0] == 'rm':
    if (p/'restart-race').exists() and a[-1] == 'plain-old': sys.exit('container is running')
    if (p/'concurrent-removal').exists() and a[-1] == 'throw-exited': sys.exit('No such container')
elif a[:2] == ['volume','ls']:
    print('anonymous-volume\nanonymous-later\ncompose-project-volume\ncompose-volume' if 'label=com.docker.volume.anonymous' in a else 'anonymous-volume\nprecious_named_volume')
elif a[:2] == ['volume','inspect']:
    labels = {'com.docker.compose.project':'keep'} if a[-1]=='compose-project-volume' else {'com.docker.compose.volume':'keep'} if a[-1]=='compose-volume' else {'com.docker.volume.anonymous':''}
    emit([dict(Name=a[-1], Labels=labels)])
elif a[:2] == ['volume','rm']:
    if (p/'volume-fail').exists() and a[-1]=='anonymous-volume': sys.exit('volume is in use')
elif a[:2] == ['image','ls']: print('dangling-image')
elif a[1:2] == ['prune']:
    if (p/'image-fail').exists() and a[0]=='image': sys.exit('image prune failed')
else: sys.exit('unexpected docker command: '+repr(a))
PY
chmod +x "$t/docker-bin/docker"
export PATH="$t/docker-bin:$PATH"
unset DOCKER_API_VERSION
"$here/sid-docker-clean.sh" > "$t/clean-out"; ok "janitor runs" "$?" 0
python3 - <<'PY'
import json, os
from pathlib import Path
calls = [json.loads(s) for s in (Path(os.environ['DOCKER_TEST_DIR'])/'calls').read_text().splitlines()]
removed = {a[-1]:a[1] for a in calls if a[0]=='rm'}
assert removed == {'throw-exited':'-fv', 'throw-old':'-fv', 'plain-old':'-v'}, removed
assert 'plain-unset-finished' not in removed and 'throw-unset-started' not in removed
assert ['volume','ls','-q','--filter','dangling=true','--filter','label=com.docker.volume.anonymous'] in calls
assert [a[-1] for a in calls if a[:2]==['volume','rm']] == ['anonymous-volume', 'anonymous-later']
assert not any(a[:2]==['volume','prune'] for a in calls)
assert ['image','prune','-f'] in calls
assert ['builder','prune','-f','--filter','until=72h'] in calls
assert not any('precious_named_volume' in a or '--all' in a or '-a' in a for a in calls)
PY
ok "janitor expires exactly eligible containers; preserves Compose, running and recent containers and named volumes" "$?" 0
: > "$DOCKER_TEST_DIR/calls"
"$here/sid-docker-clean.sh" --dry-run > "$t/clean-dry"; ok "janitor dry-run succeeds" "$?" 0
python3 - "$t/clean-dry" <<'PY'
import json, os, sys
from pathlib import Path
calls = [json.loads(s) for s in (Path(os.environ['DOCKER_TEST_DIR'])/'calls').read_text().splitlines()]
assert not any('rm' in a or 'prune' in a for a in calls)
out=Path(sys.argv[1]).read_text()
for name in ['throw-exited','throw-old','plain-old','anonymous-volume','anonymous-later','dangling-image']: assert name in out, name
for name in ['compose-running','compose-exited','plain-running','plain-young','throw-young','plain-unset-finished','throw-unset-started','precious_named_volume','compose-project-volume','compose-volume']: assert name not in out, name
PY
ok "dry-run lists eligible resources without any removal" "$?" 0
touch "$DOCKER_TEST_DIR/lifecycle"; : > "$DOCKER_TEST_DIR/calls"
"$here/sid-docker-clean.sh" > "$t/lifecycle" 2>&1
ok "created/dead and session cleanup succeeds" "$?" 0
python3 - <<'PYTEST'
import json, os
from pathlib import Path
calls=[json.loads(s) for s in (Path(os.environ['DOCKER_TEST_DIR'])/'calls').read_text().splitlines()]
removed={a[-1] for a in calls if a[0]=='rm'}
assert removed == {'throw-exited', 'throw-old', 'plain-old', 'created-3', 'dead-3'}, removed
PYTEST
ok "created/dead expire after 2h using known creation time; running sessions survive 3h and expire at 9h" "$?" 0
rm "$DOCKER_TEST_DIR/lifecycle"
for scenario in restart-race concurrent-removal volume-fail df-fail df-invalid image-fail; do
  touch "$DOCKER_TEST_DIR/$scenario"; : > "$DOCKER_TEST_DIR/calls"
  "$here/sid-docker-clean.sh" > "$t/failure-out" 2>&1
  ok "$scenario returns failure after cleanup" "$?" 1
  python3 - "$t/failure-out" "$scenario" <<'PYTEST'
import json, os, sys
from pathlib import Path
calls=[json.loads(s) for s in (Path(os.environ['DOCKER_TEST_DIR'])/'calls').read_text().splitlines()]
assert [a[-1] for a in calls if a[0]=='rm'] == ['plain-old','throw-exited','throw-old']
assert ['volume','rm','anonymous-volume'] in calls
assert ['volume','rm','anonymous-later'] in calls
assert ['image','prune','-f'] in calls
assert ['builder','prune','-f','--filter','until=72h'] in calls
assert sum(a[:2]==['system','df'] for a in calls)==2
out=Path(sys.argv[1]).read_text()
assert 'sid-docker-clean:' in out, out
if sys.argv[2].startswith('df-'): assert 'space reclaimed unavailable' in out, out
PYTEST
  ok "$scenario reports failure and still attempts later containers, volumes, image/cache cleanup and totals" "$?" 0
  rm "$DOCKER_TEST_DIR/$scenario"
done
touch "$DOCKER_TEST_DIR/down"; : > "$DOCKER_TEST_DIR/calls"
"$here/sid-docker-clean.sh" > "$t/clean-down" 2>&1; ok "Docker down is a successful janitor no-op" "$?" 0
ok "Docker down makes no further calls" "$(wc -l < "$DOCKER_TEST_DIR/calls")" 1
"$here/sid-db.sh" start > "$t/db-down" 2>&1; ok "database helper fails clearly when Docker is down" "$?" 1
rm "$DOCKER_TEST_DIR/down"
: > "$DOCKER_TEST_DIR/calls"
"$here/sid-db.sh" start test-db > "$t/db-url"; ok "database helper starts" "$?" 0
python3 - "$t/db-url" <<'PY'
import json, os, sys
from pathlib import Path
from urllib.parse import urlparse
calls = [json.loads(s) for s in (Path(os.environ['DOCKER_TEST_DIR'])/'calls').read_text().splitlines()]
a = next(a for a in calls if a[0]=='run')
assert '--rm' in a and '--pull=never' in a
assert a[a.index('--tmpfs')+1] == '/var/lib/postgresql/data'
assert 'sidstack.throwaway=1' in a
assert any(s.startswith('sidstack.started-at=') and s.split('=')[1].isdigit() for s in a)
assert a[a.index('-p')+1] == '127.0.0.1::5432'
assert a[-1]=='pgvector/pgvector:pg17'
u=urlparse(Path(sys.argv[1]).read_text().strip())
assert u.scheme=='postgres' and u.hostname=='127.0.0.1' and u.port==54321 and u.password and u.path=='/sid'
assert any(a[0]=='exec' and 'pg_isready' in a for a in calls)
PY
ok "database starts with automatic removal, tmpfs, labels, loopback port, readiness and one URL" "$?" 0
"$here/sid-db.sh" list > "$t/db-list"
python3 - "$t/db-list" <<'PYTEST'
import sys
from pathlib import Path
rows=Path(sys.argv[1]).read_text().splitlines()
assert {r.split()[0] for r in rows} == {'throw-old', 'throw-young', 'throw-unset-started'}
assert all('age=' in r for r in rows)
PYTEST
ok "database list includes only running owned databases with age" "$?" 0
: > "$DOCKER_TEST_DIR/calls"
"$here/sid-db.sh" stop "$(cat "$t/db-url")" > "$t/db-stop"; ok "database stop resolves a local URL" "$?" 0
: > "$DOCKER_TEST_DIR/calls"
"$here/sid-db.sh" stop compose-running > "$t/db-stop" 2>&1; ok "database stop refuses Compose even if labelled throwaway" "$?" 1
"$here/sid-db.sh" stop plain-running > "$t/db-stop" 2>&1; ok "database stop refuses unlabelled containers" "$?" 1
"$here/sid-db.sh" stop throw-old > "$t/db-stop"; ok "database stop accepts owned container name" "$?" 0
python3 - <<'PY'
import json, os
from pathlib import Path
calls = [json.loads(s) for s in (Path(os.environ['DOCKER_TEST_DIR'])/'calls').read_text().splitlines()]
assert [a for a in calls if a[0]=='rm'] == [['rm','-fv','throw-old']]
PY
ok "database stop only removes owned non-Compose container" "$?" 0
touch "$DOCKER_TEST_DIR/missing-image"; : > "$DOCKER_TEST_DIR/calls"
"$here/sid-db.sh" start > "$t/db-missing" 2>&1; ok "missing image fails instead of pulling" "$?" 1
grep -q 'not pulled' "$t/db-missing"; ok "missing image explains the failure" "$?" 0
grep -Eq '"(pull|run)"' "$DOCKER_TEST_DIR/calls"; ok "missing image never pulls or runs" "$?" 1

# MCP reaper: synthetic process identities and signals only; never signal host MCPs.
SID_REAP_MODULE_DIR="$here" python3 - <<'PY'
from dataclasses import replace
from datetime import datetime, timezone
import json
import os
from pathlib import Path
import signal
import sqlite3
import sys
import tempfile
import unittest
sys.path.insert(0, os.environ['SID_REAP_MODULE_DIR'])
import sid_mcp_reap as reaper

class ReaperTests(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.addCleanup(self.tmp.cleanup)
        self.db = Path(self.tmp.name) / 'state.sqlite'
        with sqlite3.connect(self.db) as db:
            db.execute('CREATE TABLE orchestration_v2_projection_threads '
                       '(thread_id TEXT, title TEXT, payload_json TEXT)')
            db.execute('CREATE TABLE orchestration_v2_projection_runs '
                       '(thread_id TEXT, requested_at TEXT, status TEXT, provider_instance_id TEXT)')
        self.now = 1800000000
        self.rows = {}
        self.calls, self.waits, self.output = [], [], []
        self.add(100, 1, ('/opt/codex', 'app-server', '--listen', 'stdio://'))
        self.add(101, 1, ('codex', 'app-server'))

    def add(self, pid, parent, argv, age=7201, pgid=None):
        self.rows[pid] = reaper.Process(pid, parent, pid if pgid is None else pgid,
                                        pid * 10, age, 1024, tuple(argv))

    def thread(self, name, age, running=False, subagent=False, provider='codex', status=None,
               created_by='user'):
        requested = datetime.fromtimestamp(self.now - age, timezone.utc).isoformat()
        payload = {'createdBy': 'agent' if subagent else created_by}
        if subagent:
            payload['lineage'] = {'parentThreadId': 'parent'}
        with sqlite3.connect(self.db) as db:
            db.execute('INSERT INTO orchestration_v2_projection_threads VALUES (?, ?, ?)',
                       (name, name, json.dumps(payload)))
            db.execute('INSERT INTO orchestration_v2_projection_runs VALUES (?, ?, ?, ?)',
                       (name, requested, status or ('running' if running else 'completed'), provider))

    def run_reaper(self, dry=False, table=None, send=None):
        def fake_kill(target, sig):
            self.calls.append((target, sig))
            # TERM-resistant processes force the five-second escalation path.
            if sig == signal.SIGKILL:
                self.rows = {pid: p for pid, p in self.rows.items()
                             if not (p.pgid == -target if target < 0 else pid == target)}
        return reaper.reap(self.db, dry, table or (lambda: self.rows.copy()),
                           send or fake_kill, self.waits.append, self.output.append, now=lambda: self.now)

    def test_selection_and_signal_targets(self):
        commands = [('railway', 'mcp', 'proxy'), ('npm', 'exec', 'rea-agents@1', 'mcp'),
                    ('/usr/lib/chatgpt/resources/cua_node/bin/node_repl',), ('/usr/lib/chatgpt/resources/cua_node/bin/cua_repl',),
                    ('node', str(Path.home() / '.codex/plugins/data/mcp/launch.mjs')), (str(Path.home() / '.cache/codex-runtimes/apps/launch_codex_app_tools_mcp'),)]
        for i, cmd in enumerate(commands, 200):
            self.add(i, 100 if i % 2 else 101, cmd, pgid=100 if i == 200 else i)
        keep = [(300, 100, commands[0], 7200), (301, 100, commands[1], 50),
                (302, 100, ('node', 'ordinary.js'), 9000), (303, 999, commands[0], 9000),
                (304, 200, commands[2], 9000),
                (305, 100, ('codex-code-mode', 'node_repl'), 9000),
                (306, 100, ('node', '/a/not-mcp/launch.mjs'), 9000),
                (307, 100, ('codex', 'app-server', '-c', 'rea-agents'), 9000)]
        for pid, parent, argv, age in keep:
            self.add(pid, parent, argv, age, pgid=100 if pid == 307 else None)
        self.assertEqual(self.run_reaper(), 0)
        targets = {200, -201, -202, -203, -204, -205}
        self.assertEqual(set(self.calls), {(t, signal.SIGTERM) for t in targets} | {(abs(t), signal.SIGKILL) for t in targets})
        self.assertEqual(set(self.rows), {100, 101, *(p[0] for p in keep)})
        self.assertEqual(self.waits, [5])
        self.assertIn('stopped 6 server(s); RSS freed 6144 bytes', self.output[-1])
        self.assertEqual(sum(line.startswith('Stopped pid=') for line in self.output), 6)

    def test_every_run_can_match_a_fresh_server(self):
        for status in ('running', 'waiting', 'completed'):
            with self.subTest(status=status):
                with sqlite3.connect(self.db) as db:
                    db.execute('DELETE FROM orchestration_v2_projection_threads')
                    db.execute('DELETE FROM orchestration_v2_projection_runs')
                self.thread('resumed child', age=20000, subagent=True)
                requested = datetime.fromtimestamp(self.now - 8050, timezone.utc).isoformat()
                with sqlite3.connect(self.db) as db:
                    db.execute('INSERT INTO orchestration_v2_projection_runs VALUES (?, ?, ?, ?)',
                               ('resumed child', requested, status, 'codex'))
                self.add(200, 100, ('/usr/lib/chatgpt/resources/cua_node/bin/node_repl',), age=8000)
                self.calls.clear()
                self.output.clear()
                self.run_reaper()
                self.assertEqual(bool(self.calls), status == 'completed')
                reason = 'subagent resumed child finished' if status == 'completed' else 'running thread'
                self.assertTrue(any('reason=' + reason in line for line in self.output))

    def test_unfinished_thread_matching_later_run_blocks_closer_finished_thread(self):
        self.thread('live child', age=20000, subagent=True, running=True)
        requested = datetime.fromtimestamp(self.now - 8050, timezone.utc).isoformat()
        with sqlite3.connect(self.db) as db:
            db.execute('INSERT INTO orchestration_v2_projection_runs VALUES (?, ?, ?, ?)',
                       ('live child', requested, 'completed', 'codex'))
        self.thread('closer finished child', age=8020, subagent=True)
        self.add(200, 100, ('/usr/lib/chatgpt/resources/cua_node/bin/node_repl',), age=8000)
        self.run_reaper()
        self.assertEqual(self.calls, [])

    def test_only_user_created_threads_are_operator_threads(self):
        for creator in ('agent', None, 'unknown', 'user'):
            with self.subTest(creator=creator):
                with sqlite3.connect(self.db) as db:
                    db.execute('DELETE FROM orchestration_v2_projection_threads')
                    db.execute('DELETE FROM orchestration_v2_projection_runs')
                self.thread('top level', age=30, created_by=creator)
                self.add(200, 100, ('/usr/lib/chatgpt/resources/cua_node/bin/node_repl',), age=20)
                self.calls.clear()
                self.output.clear()
                self.run_reaper()
                self.assertEqual(bool(self.calls), creator != 'user')
                reason = 'operator thread' if creator == 'user' else 'agent thread top level finished'
                self.assertTrue(any('reason=' + reason in line for line in self.output))

    def test_project_lookalikes_and_keyword_arguments_are_kept(self):
        commands = [('/project/node_repl',), ('/project/cua_repl',),
                    ('node', '/project/mcp/launch.mjs'), ('/project/launch_codex_app_tools_mcp',),
                    ('python', '/project/run-diagnostic.py', 'rea-agents'),
                    ('python', '/project/run-diagnostic.py', '/usr/lib/chatgpt/resources/cua_node/bin/node_repl'),
                    ('echo', 'railway', 'mcp', 'proxy'), ('npm', 'exec', 'rea-agents', 'mcp'),
                    ('npm exec rea-agents@1 mcp extra',),
                    ('node', str(Path.home() / '.codex-evil/mcp/launch.mjs'))]
        for pid, command in enumerate(commands, 200):
            self.add(pid, 100, command)
        self.run_reaper()
        self.assertEqual(self.calls, [])
        self.assertTrue(all(pid in self.rows for pid in range(200, 200 + len(commands))))

    def test_relative_launch_paths_and_npm_process_title(self):
        self.add(200, 100, ('node', './mcp/launch.mjs'))
        self.add(201, 100, ('node', './mcp/launch.mjs'))
        self.add(202, 100, ('npm exec rea-agents@6.8.0 mcp',))
        self.add(203, 100, ('node', './mcp/launch.mjs'))
        self.rows[200] = replace(self.rows[200], cwd=str(Path.home() / '.codex/plugins/data'))
        self.rows[201] = replace(self.rows[201], cwd='/project')
        self.rows[203] = replace(self.rows[203], cwd=str(Path.home() / '.cache/codex-runtimes/data'))
        self.run_reaper()
        self.assertEqual({abs(target) for target, _ in self.calls}, {200, 202, 203})
        self.assertIn(201, self.rows)

    def test_orphans_use_the_same_thread_and_age_rules(self):
        for parent in (1, 110):
            with self.subTest(parent=parent):
                self.add(110, 1, ('/usr/lib/systemd/systemd', '--user'))
                self.rows[110] = replace(self.rows[110], uid=os.getuid())
                self.thread('finished orphan child ' + str(parent), age=30, subagent=True)
                self.thread('live orphan child ' + str(parent), age=300, subagent=True, running=True)
                self.thread('orphan operator ' + str(parent), age=600)
                for pid, age in ((200, 20), (201, 290), (202, 590), (203, 8000), (204, 5000)):
                    self.add(pid, parent, ('/usr/lib/chatgpt/resources/cua_node/bin/node_repl',), age=age)
                self.calls.clear()
                self.run_reaper()
                self.assertEqual({abs(target) for target, _ in self.calls}, {200, 203})
                self.assertTrue(all(pid in self.rows for pid in (201, 202, 204)))

    def test_foreign_systemd_and_changed_orphan_parent_are_kept(self):
        self.add(110, 1, ('/usr/lib/systemd/systemd', '--user'))
        self.rows[110] = replace(self.rows[110], uid=os.getuid() + 1)
        self.add(200, 110, ('/usr/lib/chatgpt/resources/cua_node/bin/node_repl',))
        self.run_reaper()
        self.assertEqual(self.calls, [])
        self.add(200, 1, ('/usr/lib/chatgpt/resources/cua_node/bin/node_repl',))
        initial = self.rows.copy()
        self.rows[200] = replace(self.rows[200], ppid=110)
        snapshots = iter([initial, self.rows])
        self.run_reaper(table=lambda: next(snapshots))
        self.assertEqual(self.calls, [])

    def test_group_children_survive_leader_term(self):
        self.add(200, 100, ('/usr/lib/chatgpt/resources/cua_node/bin/node_repl',))
        self.add(201, 200, ('worker',), pgid=200)
        def send(target, sig):
            self.calls.append((target, sig))
            self.rows.pop(200 if sig == signal.SIGTERM else 201, None)
        self.assertEqual(self.run_reaper(send=send), 0)
        self.assertEqual(self.calls, [(-200, signal.SIGTERM), (201, signal.SIGKILL)])
        self.assertIn('RSS freed 2048 bytes', self.output[-1])

    def test_dry_run_never_signals_or_waits(self):
        self.add(200, 100, ('/usr/lib/chatgpt/resources/cua_node/bin/node_repl',))
        self.run_reaper(dry=True)
        self.assertEqual(self.calls, [])
        self.assertEqual(self.waits, [])
        self.assertIn(200, self.rows)
        self.assertTrue(any('Would stop pid=200' in s for s in self.output))

    def test_finished_subagent_stops_even_when_young_and_other_thread_running(self):
        self.add(200, 100, ('/usr/lib/chatgpt/resources/cua_node/bin/node_repl',), age=10)
        self.thread('finished child', age=20, subagent=True)
        self.thread('other active thread', age=500, running=True)
        self.assertEqual(self.run_reaper(), 0)
        self.assertEqual(self.calls, [(-200, signal.SIGTERM), (200, signal.SIGKILL)])
        self.assertTrue(any('reason=subagent finished child finished' in s for s in self.output))

    def test_running_thread_kept(self):
        self.add(200, 100, ('/usr/lib/chatgpt/resources/cua_node/bin/node_repl',))
        self.thread('active operator', age=7250, running=True)
        self.run_reaper()
        self.assertEqual(self.calls, [])
        self.assertTrue(any('reason=running thread' in s for s in self.output))

    def test_running_subagent_kept_including_later_run(self):
        self.add(200, 100, ('/usr/lib/chatgpt/resources/cua_node/bin/node_repl',))
        self.thread('active child', age=7250, subagent=True)
        with sqlite3.connect(self.db) as db:
            requested = datetime.fromtimestamp(self.now - 1, timezone.utc).isoformat()
            db.execute('INSERT INTO orchestration_v2_projection_runs VALUES (?, ?, ?, ?)',
                       ('active child', requested, 'running', 'codex'))
        self.run_reaper()
        self.assertEqual(self.calls, [])
        self.assertTrue(any('reason=running thread' in s for s in self.output))

    def test_finished_operator_thread_kept(self):
        self.add(200, 100, ('/usr/lib/chatgpt/resources/cua_node/bin/node_repl',))
        self.thread('operator', age=7250)
        self.run_reaper()
        self.assertEqual(self.calls, [])
        self.assertTrue(any('reason=operator thread' in s for s in self.output))

    def test_closest_preceding_thread_wins(self):
        for closer_subagent in (True, False):
            with self.subTest(closer_subagent=closer_subagent):
                with sqlite3.connect(self.db) as db:
                    db.execute('DELETE FROM orchestration_v2_projection_threads')
                    db.execute('DELETE FROM orchestration_v2_projection_runs')
                self.thread('earlier', age=130, subagent=not closer_subagent)
                self.thread('closer', age=30, subagent=closer_subagent)
                self.add(200, 100, ('/usr/lib/chatgpt/resources/cua_node/bin/node_repl',), age=20)
                self.calls.clear()
                self.output.clear()
                self.run_reaper()
                self.assertEqual(bool(self.calls), closer_subagent)
                reason = 'subagent closer finished' if closer_subagent else 'operator thread'
                self.assertTrue(any('reason=' + reason in s for s in self.output))

    def test_server_before_any_thread_has_no_match(self):
        self.thread('future operator', age=7200, running=True)
        self.add(200, 100, ('/usr/lib/chatgpt/resources/cua_node/bin/node_repl',), age=10800)
        self.run_reaper()
        self.assertEqual(len(self.calls), 2)
        self.assertTrue(any('reason=no thread, 3h old' in s for s in self.output))

    def test_no_match_age_threshold_and_window(self):
        self.thread('too early operator', age=11000)
        for pid, age in ((200, 10800), (201, 7200), (202, 10)):
            self.add(pid, 100, ('/usr/lib/chatgpt/resources/cua_node/bin/node_repl',), age=age)
        self.run_reaper()
        self.assertEqual(self.calls, [(-200, signal.SIGTERM), (200, signal.SIGKILL)])
        self.assertEqual(sum('reason=no thread, too young' in s for s in self.output), 2)

    def test_match_window_includes_exact_start_and_120_seconds(self):
        self.thread('child', age=200, subagent=True)
        self.add(200, 100, ('/usr/lib/chatgpt/resources/cua_node/bin/node_repl',), age=200)
        self.add(201, 100, ('/usr/lib/chatgpt/resources/cua_node/bin/node_repl',), age=80)
        self.add(202, 100, ('/usr/lib/chatgpt/resources/cua_node/bin/node_repl',), age=79)
        self.run_reaper()
        self.assertEqual({abs(target) for target, _ in self.calls}, {200, 201})
        self.assertTrue(any('Keep pid=202' in s for s in self.output))

    def test_other_provider_does_not_match(self):
        self.thread('claude operator', age=7250, running=True, provider='claude')
        self.add(200, 100, ('/usr/lib/chatgpt/resources/cua_node/bin/node_repl',))
        self.run_reaper()
        self.assertEqual(len(self.calls), 2)
        self.assertTrue(any('reason=no thread,' in s for s in self.output))

    def test_resumed_subagent_is_rechecked_before_signal(self):
        self.thread('resumed child', age=7250, subagent=True)
        self.add(200, 100, ('/usr/lib/chatgpt/resources/cua_node/bin/node_repl',))
        def table():
            with sqlite3.connect(self.db) as db:
                db.execute("UPDATE orchestration_v2_projection_runs SET status='running'")
            return self.rows.copy()
        self.run_reaper(table=table)
        self.assertEqual(self.calls, [])
        self.assertTrue(any('reason=running thread' in s for s in self.output))

    def test_unreadable_database_skips_without_creating_it(self):
        self.add(200, 100, ('/usr/lib/chatgpt/resources/cua_node/bin/node_repl',))
        self.db.unlink()
        self.run_reaper()
        self.assertFalse(self.db.exists())
        self.assertEqual(self.calls, [])
        self.assertTrue(any('cannot be read' in s for s in self.output))
        self.db.write_text('not a sqlite database')
        self.run_reaper()
        self.assertEqual(self.calls, [])

    def test_pid_reuse_and_changed_parent_are_protected(self):
        for change in ({'started': 999}, {'ppid': 1}, {'pgid': 999},
                       {'argv': ('codex-code-mode',)}):
            with self.subTest(change=change):
                self.add(200, 100, ('/usr/lib/chatgpt/resources/cua_node/bin/node_repl',))
                initial = self.rows.copy()
                self.rows[200] = replace(self.rows[200], **change)
                snapshots = iter([initial, self.rows])
                self.run_reaper(table=lambda: next(snapshots))
                self.assertEqual(self.calls, [])

    def test_group_outside_subtree_is_protected(self):
        self.add(200, 100, ('/usr/lib/chatgpt/resources/cua_node/bin/node_repl',))
        for parent, argv in [(1, ('unrelated',)), (100, ('sibling',)),
                             (200, ('codex-code-mode',)), (200, ('codex', 'app-server'))]:
            with self.subTest(parent=parent, argv=argv):
                self.add(201, parent, argv, pgid=200)
                self.run_reaper()
                self.assertEqual(self.calls, [])

    def test_parent_must_start_with_codex_app_server(self):
        for argv in [('node', 'codex', 'app-server'), ('codex-code-mode', 'app-server'),
                     ('codex', 'exec'), ('echo', 'codex app-server')]:
            with self.subTest(argv=argv):
                self.add(100, 1, argv)
                self.add(200, 100, ('/usr/lib/chatgpt/resources/cua_node/bin/node_repl',))
                self.run_reaper()
                self.assertEqual(self.calls, [])

    def test_term_success_does_not_escalate(self):
        self.add(200, 100, ('/usr/lib/chatgpt/resources/cua_node/bin/node_repl',))
        def send(target, sig):
            self.calls.append((target, sig))
            del self.rows[200]
        self.run_reaper(send=send)
        self.assertEqual(self.calls, [(-200, signal.SIGTERM)])

    def test_running_match_blocks_stop_even_if_later_finished_subagent_is_closer(self):
        self.thread('running-sub', age=30, subagent=True, running=True)
        self.thread('finished-sub', age=25, subagent=True)
        self.add(200, 100, ('/usr/lib/chatgpt/resources/cua_node/bin/node_repl',), age=15)
        self.run_reaper()
        self.assertEqual(self.calls, [])
        self.assertTrue(any('reason=running thread' in s for s in self.output))

    def test_unfinished_run_states_keep_the_server(self):
        for status in ('queued', 'preparing', 'starting', 'waiting'):
            with self.subTest(status=status):
                with sqlite3.connect(self.db) as db:
                    db.execute('DELETE FROM orchestration_v2_projection_threads')
                    db.execute('DELETE FROM orchestration_v2_projection_runs')
                self.thread('child', age=30, subagent=True, status=status)
                self.add(200, 100, ('/usr/lib/chatgpt/resources/cua_node/bin/node_repl',), age=20)
                self.calls.clear()
                self.output.clear()
                self.run_reaper()
                self.assertEqual(self.calls, [])
                self.assertTrue(any('reason=running thread' in s for s in self.output))

    def test_process_joining_group_during_grace_is_not_killed(self):
        self.add(200, 100, ('/usr/lib/chatgpt/resources/cua_node/bin/node_repl',))
        def send(target, sig):
            self.calls.append((target, sig))
            if sig == signal.SIGTERM:
                self.add(210, 200, ('codex-code-mode',), pgid=200)
            elif target > 0:
                self.rows.pop(target, None)
        self.run_reaper(send=send)
        self.assertEqual(self.calls, [(-200, signal.SIGTERM), (200, signal.SIGKILL)])
        self.assertIn(210, self.rows)

suite = unittest.defaultTestLoader.loadTestsFromTestCase(ReaperTests)
result = unittest.TextTestRunner(verbosity=2).run(suite)
sys.exit(not result.wasSuccessful())
PY
ok "MCP reaper fixture cases (no host process signals)" "$?" 0

exit "$fail"
