#!/usr/bin/env python3
"""Runs every test of this repository once and records each case.

    python3 tool/test_all.py                 run everything
    python3 tool/test_all.py --with X.json   also show another app's last run
    python3 tool/test_all.py --only F...     a quick run of these test files or folders,
                                             put into the last run's results

`python3 tool/test_live.py` shows the run while it goes: each case as it starts
and as it passes or fails.

Every run, quick ones too, is listed on the tracker with what failed in it.
Writes build/test-report/results.json (one row per case) and tracker.html (a
page listing them). Exits non-zero unless everything passed.

Flutter can't run two test processes in one folder, so each part runs in its
own temporary copy, at the same time as the others.
"""
import argparse, datetime, json, os, re, shutil, subprocess, sys, tempfile, threading, time
from collections import Counter
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
CONFIG = json.loads((ROOT / 'tool' / 'test_all.json').read_text())
OUT = ROOT / CONFIG['out']
SKIP = {'build', '.git', 'node_modules', '.claude', 'ios', 'macos', 'windows', 'linux', 'web', 'Pods'}
TIMEOUT = 600

# How a case's kind is read from the group (or name) it is in.
KINDS = ['Works', 'Wrong input', 'Nothing there', 'Offline and errors', 'Edge case', 'Past bug']


def feature_of(path):
    """The feature a test file is about, from the names in test_all.json."""
    for prefix, name in CONFIG['features']:
        if path.startswith(prefix):
            return name
    return None


KIND_WORDS = [
    ('Past bug', r'regression|no longer|td-\d|bug-'),
    ('Offline and errors', r'offline|fail|error|unavailable|timeout|times out|retry|retries|unreachable|'
                           r'crash|throws|no connection|network|down\b|quota'),
    ('Wrong input', r'invalid|reject|refus|malformed|denied|denies|cannot|can\'t|must|not allowed|unauth|'
                    r'garbage|bad\b|wrong|unknown'),
    ('Nothing there', r'empty|nothing|without|missing|none\b|absent|no [a-z]+|not found|null\b'),
    ('Edge case', r'overflow|large|long\b|huge|duplicate|same\b|twice|again|only|never|still|even|both|'
                  r'midnight|leap|zero|limit|boundary|small|2x'),
]


def kind_of(groups, name):
    for text in [*groups, name]:
        for kind in KINDS:
            if text.lower().startswith(kind.lower()):
                return kind
    if name in CONFIG.get('kinds', {}):
        return CONFIG['kinds'][name]
    # Cases written before the groups: read from their words, most telling first.
    text = ' '.join([*groups, name]).lower()
    return next((kind for kind, words in KIND_WORDS if re.search(rf'\b({words})', text)), 'Works')


class Live:
    """The run as it goes, one line per change, for the page of test_live.py."""

    def __init__(self, waiting, quick):
        OUT.mkdir(parents=True, exist_ok=True)
        self.lock, self.seen = threading.Lock(), Counter()
        # A new file each time, so a page following the last run starts over.
        (OUT / 'live.jsonl').unlink(missing_ok=True)
        self.file = open(OUT / 'live.jsonl', 'a')
        ids = Counter()
        rows = []
        for r in waiting:
            key = self.key(r)
            ids[key] += 1
            rows.append([f'{key}#{ids[key]}', r['feature'], r['groups'], r['name']])
        self.write(run=round(time.time() * 1000), app=CONFIG['app'], quick=quick, waiting=rows)

    @staticmethod
    def key(r):
        return '|'.join([r['file'], *r['groups'], r['name']])

    def write(self, **line):
        with self.lock:
            self.file.write(json.dumps(line) + '\n')
            self.file.flush()

    def start(self, r):
        """Says the case [r] is running; its id is for [end]."""
        key = self.key(r)
        with self.lock:
            self.seen[key] += 1
            ident = f'{key}#{self.seen[key]}'
        self.write(id=ident, feature=feature_of(r['file']), groups=r['groups'], name=r['name'], result='running')
        return ident

    def end(self, ident, r):
        self.write(id=ident, result=r['result'], ms=r['ms'], error=r['error'])


LIVE = None


def lines_of(cmd, **how):
    """[cmd]'s output, line by line as it comes; stopped after TIMEOUT."""
    run = subprocess.Popen(cmd, stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True,
                           start_new_session=True, **how)
    late = []

    def stop():
        late.append(True)
        os.killpg(run.pid, 15)
    timer = threading.Timer(TIMEOUT, stop)
    timer.start()
    try:
        yield from run.stdout
    finally:
        timer.cancel()
        if run.poll() is None and sys.exc_info()[0]:
            os.killpg(run.pid, 15)
        code = run.wait()
    yield (1 if late else code), (f'Took longer than {TIMEOUT} seconds.' if late else '')


def copy_tree(dest):
    def ignore(folder, names):
        return [n for n in names if n in SKIP and not (n == 'build' and 'lib' in Path(folder).parts)]
    if sys.platform == 'darwin':
        # Clones files instead of copying their bytes.
        dest.mkdir(parents=True)
        for item in ROOT.iterdir():
            if item.name not in SKIP:
                subprocess.run(['cp', '-Rc', str(item), str(dest / item.name)], check=False,
                               stderr=subprocess.DEVNULL)
        for heavy in ['app/build', 'functions/node_modules/.cache']:
            shutil.rmtree(dest / heavy, ignore_errors=True)
    else:
        shutil.copytree(ROOT, dest, ignore=ignore, symlinks=True)


def flutter_part(part, copies):
    base = copies / part['name'].replace(' ', '-')
    copy_tree(base)
    folder = base / part.get('dir', '.')
    paths = part.get('paths') or sorted(
        str(p.relative_to(folder)) for p in (folder / 'test').rglob('*_test.dart')
        if not any(str(p.relative_to(folder)).startswith(x) for x in part.get('except', [])))
    cmd = ['flutter', 'test', '--no-pub', '--timeout', '60s', '-j', str(part.get('jobs', 2)),
           '-r', 'json']
    if part.get('shards', 1) > 1:
        cmd += ['--total-shards', str(part['shards']), '--shard-index', str(part['shard'])]
    suites, groups, tests, errors, rows, other, code = {}, {}, {}, {}, [], [], 1
    for line in lines_of(cmd + paths, cwd=folder):
        if isinstance(line, tuple):
            code, late = line
            other.append(late)
            break
        try:
            event = json.loads(line)
            kind = event.get('type')
        except (ValueError, AttributeError):
            other.append(line)
            continue
        if kind == 'suite':
            path = event['suite']['path']
            suites[event['suite']['id']] = os.path.relpath(path, folder) if path.startswith('/') else path
        elif kind == 'group':
            groups[event['group']['id']] = event['group']
        elif kind == 'testStart':
            test = event['test']
            chain = [groups[g]['name'] for g in test['groupIDs'] if groups.get(g, {}).get('name')]
            name, outer, names = test['name'], '', []
            for full in chain:
                names.append(full[len(outer):].strip())
                outer = full
            name = name[len(outer):].strip() if outer and name.startswith(outer) else name
            row = dict(file=suites.get(test['suiteID'], ''), groups=names, name=name)
            # Loading a file, and what runs before or after all its cases, aren't cases.
            own = test['groupIDs'] and name not in ('(setUpAll)', '(tearDownAll)')
            tests[test['id']] = (row, event['time'], LIVE.start(row) if own else None)
        elif kind == 'print' and 'EXCEPTION CAUGHT' in event['message']:
            # The error that follows only says "See exception logs above".
            why = [l for l in event['message'].splitlines()[1:] if l.strip()]
            errors.setdefault(event['testID'], '\n'.join(why)[:600])
        elif kind == 'error':
            errors.setdefault(event['testID'], event['error'][:600])
        elif kind == 'testDone':
            row, started, ident = tests.pop(event['testID'])
            if event.get('hidden') and event['result'] == 'success':
                continue
            row.update(result='skipped' if event.get('skipped') else
                              'passed' if event['result'] == 'success' else 'failed',
                       ms=event['time'] - started, error=errors.get(event['testID'], ''))
            rows.append(row)
            LIVE.end(ident or LIVE.start(row), row)
    # Started and never finished: the run was stopped during it.
    for row, _, ident in tests.values():
        row.update(result='failed', ms=0, error='Did not finish.')
        rows.append(row)
        LIVE.end(ident or LIVE.start(row), row)
    return rows, code, ''.join(other)[-3000:]


def node_part(part, copies):
    folder = ROOT / part['dir']
    if not (folder / 'node_modules').exists():
        return [], 1, f"Run `npm ci` in {part['dir']} first."
    report = copies / (part['name'].replace(' ', '-') + '.json')
    vitest = f"npx vitest run {part['args']} --reporter=json --outputFile={report} --reporter={ROOT}/tool/vitest_live.mjs"
    cmd = part['wrap'].replace('{cmd}', vitest) if 'wrap' in part else vitest
    other, running, code = [], {}, 1

    def row_of(t):
        return dict(file=part['dir'] + '/' + os.path.relpath(t['file'], folder), groups=t['groups'], name=t['name'],
                    result=t.get('result'), ms=round(t.get('ms') or 0), error=(t.get('error') or '')[:600])
    for line in lines_of(cmd, cwd=folder, shell=True):
        if isinstance(line, tuple):
            code, late = line
            other.append(late)
            break
        # The emulators put their own words around what the tests print.
        found = re.search(r'@@live (\{.*\})', line)
        if not found:
            other.append(line)
            continue
        t = json.loads(found[1])
        if t['id'] not in running:
            running[t['id']] = LIVE.start(row_of(t))
        if t.get('result'):
            LIVE.end(running[t['id']], row_of(t))
    rows = []
    if report.exists():
        for suite in json.loads(report.read_text())['testResults']:
            for t in suite['assertionResults']:
                rows.append(dict(
                    file=part['dir'] + '/' + os.path.relpath(suite['name'], folder),
                    groups=[a for a in t['ancestorTitles'] if a], name=t['title'],
                    result={'passed': 'passed', 'failed': 'failed'}.get(t['status'], 'skipped'),
                    ms=round(t.get('duration') or 0),
                    error='\n'.join(t.get('failureMessages') or [])[:600]))
    return rows, code, ''.join(other)[-3000:]


def quick_parts(paths):
    """The parts that run only [paths] (from the repository's root)."""
    parts, flutter = [], {}
    for path in paths:
        for p in CONFIG['parts']:
            base = p.get('dir', '.')
            inside = path if base == '.' else path.removeprefix(base + '/')
            if base != '.' and inside == path:
                continue
            if p['kind'] == 'flutter':
                flutter.setdefault(base, []).append(inside)
                break
            under = re.search(r'--dir (\S+)', p['args'])
            if not under or inside.startswith(under[1]):
                same = next((q for q in parts if q['name'] == p['name']), None)
                if same:
                    same['args'] += ' ' + inside
                else:
                    parts.append({**p, 'args': p['args'] + ' ' + inside})
                break
        else:
            sys.exit(f'No part of tool/test_all.json runs {path}')
    return parts + [dict(name='app', kind='flutter', dir=d, paths=ps, jobs=4) for d, ps in flutter.items()]


def main():
    args = argparse.ArgumentParser()
    args.add_argument('--with', dest='others', action='append', default=[])
    args.add_argument('--only', nargs='+', default=[])
    args = args.parse_args()
    others, only = args.others, [o.rstrip('/') for o in args.only]
    parts = quick_parts(only) if only else CONFIG['parts']
    last = json.loads((OUT / 'results.json').read_text()) if (OUT / 'results.json').exists() else {}
    if only and not last:
        sys.exit('Run everything once first: a quick run is put into the last results.')
    global LIVE
    app_dir = next((p['dir'] + '/' for p in CONFIG['parts'] if p['kind'] == 'flutter' and 'dir' in p), '')

    def inside(r):
        path = app_dir + r['file'] if r['file'].startswith('test/') else r['file']
        return not only or path.startswith(tuple(only))
    LIVE = Live([r for r in last.get('cases', []) if inside(r)], bool(only))
    started = time.time()
    copies = Path(tempfile.mkdtemp(prefix='test-all-')).resolve()
    try:
        with ThreadPoolExecutor(len(parts)) as pool:
            jobs = [(p, pool.submit(flutter_part if p['kind'] == 'flutter' else node_part, p, copies))
                    for p in parts]
            cases, problems = [], []
            for part, job in jobs:
                rows, code, tail = job.result()
                for r in rows:
                    r['app'] = CONFIG['app']
                    r['feature'] = feature_of(r['file'])
                    r['kind'] = kind_of(r['groups'], r['name'])
                cases += rows
                failed = sum(r['result'] == 'failed' for r in rows)
                print(f"{part['name']}: {len(rows)} cases, {failed} failed", flush=True)
                if code or not rows:
                    problems.append(part['name'])
                    if not failed:
                        print(tail)
    except BaseException as e:
        LIVE.write(done=True, seconds=round(time.time() - started), problems=[f'The run was stopped: {e!r}'])
        raise
    finally:
        shutil.rmtree(copies, ignore_errors=True)

    cases.sort(key=lambda r: (r['feature'] or '', r['file']))
    for r in cases:
        if r['result'] == 'failed':
            print('\nFAILED', r['file'], '>', ' > '.join([*r['groups'], r['name']]), '\n' + r['error'])
    unnamed = sorted({r['file'] for r in cases if not r['feature']})
    if unnamed:
        problems.append('files with no feature in tool/test_all.json: ' + ', '.join(unnamed))
    OUT.mkdir(parents=True, exist_ok=True)
    at, seconds = datetime.datetime.now().astimezone().isoformat(timespec='seconds'), round(time.time() - started)
    LIVE.write(done=True, seconds=seconds, problems=problems)
    count = lambda what: sum(r['result'] == what for r in cases)
    entry = dict(at=at, seconds=seconds, quick=bool(only), passed=count('passed'), failed=count('failed'),
                 problems=problems, failures=[dict(feature=r['feature'], name=' > '.join([*r['groups'], r['name']]),
                                                   error=r['error']) for r in cases if r['result'] == 'failed'])
    history = [entry, *last.get('history', [])][:40]
    if only:
        ran = {r['file'] for r in cases}
        merged = [r for r in last['cases'] if r['file'] not in ran] + cases
        merged.sort(key=lambda r: (r['feature'] or '', r['file']))
        result = {**last, 'cases': merged, 'history': history}
    else:
        result = dict(app=CONFIG['app'], at=at, seconds=seconds, problems=problems, cases=cases, history=history)
    (OUT / 'results.json').write_text(json.dumps(result))
    runs = [result, *(json.loads(Path(o).read_text()) for o in others)]
    page = (ROOT / 'tool' / 'test_tracker.html').read_text()
    data = json.dumps(runs).replace('<', '\\u003c')
    (OUT / 'tracker.html').write_text(page.replace('/*RUNS*/[]', data))

    print(f"\n{CONFIG['app']}: {count('passed')} passed, {count('failed')} failed, "
          f"{count('skipped')} skipped in {seconds} s")
    for p in problems:
        print('PROBLEM:', p)
    sys.exit(1 if problems or count('failed') else 0)


if __name__ == '__main__':
    main()
