# s3a1_compare_baseline.py -- verify the read-only S2-v2 RTL snapshot hashes and
# report which rtl/ files differ from it. Read-only.
import os, hashlib
mine = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
base = r'C:\Tools\x86_cpu_from_scratch\snapshots\xianli32_s2_v2_930ea9af\rtl'
def sha(p):
    return hashlib.sha256(open(p, 'rb').read()).hexdigest()
sums = {}
for line in open(os.path.join(base, 'SHA256SUMS.txt'), encoding='ascii'):
    line = line.strip()
    if not line:
        continue
    h, n = line.split()
    sums[n] = h
bad = 0
for n, h in sorted(sums.items()):
    a = sha(os.path.join(base, n))
    if a != h:
        bad += 1
        print('BASELINE MISMATCH', n, a, h)
print('baseline snapshot: %d files in SHA256SUMS.txt, %d mismatches' % (len(sums), bad))
print('baseline mmu sha256:', sums.get('xianli32_mmu.sv'))
for n in sorted(sums):
    p = os.path.join(mine, 'rtl', n)
    a = sha(p) if os.path.exists(p) else 'MISSING'
    if a != sums[n]:
        print('DIFF vs baseline: %s %s' % (n, a))
new = [f for f in sorted(os.listdir(os.path.join(mine, 'rtl'))) if f.endswith('.sv') and f not in sums]
print('new rtl files:', new)
for f in new:
    print('NEW', f, sha(os.path.join(mine, 'rtl', f)))
bad_ascii = []
for f in sorted(os.listdir(os.path.join(mine, 'rtl'))):
    if f.endswith('.sv'):
        data = open(os.path.join(mine, 'rtl', f), 'rb').read()
        if any(b > 127 for b in data):
            bad_ascii.append(f)
print('rtl files with non-ASCII bytes:', bad_ascii)
