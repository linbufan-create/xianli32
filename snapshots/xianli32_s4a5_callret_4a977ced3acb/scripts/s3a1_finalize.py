# s3a1_finalize.py -- generate rtl/SHA256SUMS.txt and S3A1_MANIFEST.json for the
# isolated S3a-1 rebuild draft, and re-verify the read-only S2-v2 baseline hashes.
import os, sys, json, time, hashlib

mine = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
base = r'C:\Tools\x86_cpu_from_scratch\snapshots\xianli32_s2_v2_930ea9af\rtl'

def sha(p):
    h = hashlib.sha256()
    with open(p, 'rb') as f:
        for chunk in iter(lambda: f.read(1 << 20), b''):
            h.update(chunk)
    return h.hexdigest()

# 1. baseline snapshot verification (read-only)
sums = {}
for line in open(os.path.join(base, 'SHA256SUMS.txt'), encoding='ascii'):
    line = line.strip()
    if line:
        h, n = line.split()
        sums[n] = h
bad = [n for n, h in sums.items() if sha(os.path.join(base, n)) != h]
if bad:
    print('BASELINE MISMATCH', bad)
    sys.exit(1)

# 2. rtl/SHA256SUMS.txt (16 files)
rtl_dir = os.path.join(mine, 'rtl')
rtl_sv = sorted(f for f in os.listdir(rtl_dir) if f.endswith('.sv'))
rtl_info = {}
for f in rtl_sv:
    p = os.path.join(rtl_dir, f)
    h = sha(p)
    if f not in sums:
        rel = 'new'
    elif sums[f] == h:
        rel = 'same_as_baseline'
    else:
        rel = 'changed_vs_baseline'
    rtl_info[f] = {'sha256': h, 'size': os.path.getsize(p), 'baseline': rel}
with open(os.path.join(rtl_dir, 'SHA256SUMS.txt'), 'w', encoding='ascii', newline='\n') as f:
    for n in rtl_sv:
        f.write('%s  %s\n' % (rtl_info[n]['sha256'], n))
print('rtl/SHA256SUMS.txt written: %d files; changed=%s new=%s' % (
    len(rtl_sv),
    [n for n in rtl_sv if rtl_info[n]['baseline'] == 'changed_vs_baseline'],
    [n for n in rtl_sv if rtl_info[n]['baseline'] == 'new']))

# 3. manifest of source / test / evidence / report files (not build/ artifacts)
manifest = {
    'name': 'xianli32 S3a-1 base TLB isolated rebuild draft',
    'status': 'DRAFT - self-tested only; not independently verified, not frozen, not official sign-off',
    'generated_utc': time.strftime('%Y-%m-%dT%H:%M:%SZ', time.gmtime()),
    'baseline': {
        'path': r'C:\Tools\x86_cpu_from_scratch\snapshots\xianli32_s2_v2_930ea9af\rtl',
        'files_checked': len(sums),
        'mismatches': 0,
        'mmu_sha256': sums.get('xianli32_mmu.sv'),
        'note': 'read-only S2-v2 candidate (restricted sign-off: mmu first-request stale translation fix only)'
    },
    'rtl': rtl_info,
    'files': []
}
for sub in ('rtl', 'sim', 'scripts', 'tools', 'hotfix1_snapshot', 'logs_s3a1'):
    d = os.path.join(mine, sub)
    for root, dirs, files in os.walk(d):
        dirs.sort()
        for f in sorted(files):
            p = os.path.join(root, f)
            rel = os.path.relpath(p, mine).replace('\\', '/')
            manifest['files'].append({'path': rel, 'size': os.path.getsize(p), 'sha256': sha(p)})
for f in ('S3A1_REBUILD_REPORT.md',):
    p = os.path.join(mine, f)
    if os.path.exists(p):
        manifest['files'].append({'path': f, 'size': os.path.getsize(p), 'sha256': sha(p)})
with open(os.path.join(mine, 'S3A1_MANIFEST.json'), 'w', encoding='ascii', newline='\n') as f:
    json.dump(manifest, f, indent=1, sort_keys=False)
    f.write('\n')
print('S3A1_MANIFEST.json written: %d files' % len(manifest['files']))
