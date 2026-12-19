# s3a1_diff_worktree.py -- list files that differ from the read-only S2-v2 work
# copy (for the report's "added/modified files" section). Read-only.
import os, sys, hashlib
mine = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
base = r'C:\Tools\x86_cpu_from_scratch\build\c190_s2v2_work'
def sha(p):
    return hashlib.sha256(open(p, 'rb').read()).hexdigest()
for sub in ('rtl', 'sim', 'scripts', 'tools'):
    added, changed = [], []
    bd = os.path.join(base, sub)
    md = os.path.join(mine, sub)
    for root, dirs, files in os.walk(md):
        for f in sorted(files):
            rel = os.path.relpath(os.path.join(root, f), md)
            bp = os.path.join(bd, rel)
            if not os.path.exists(bp):
                added.append(rel)
            elif sha(bp) != sha(os.path.join(root, f)):
                changed.append(rel)
    for a in added:
        print('%s ADDED   %s' % (sub, a))
    for c in changed:
        print('%s CHANGED %s' % (sub, c))
