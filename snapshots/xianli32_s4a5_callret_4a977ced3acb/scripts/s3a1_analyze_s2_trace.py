# s3a1_analyze_s2_trace.py -- condense TLBEV trace lines into a per-VPN
# timeline (fill / invlpg / flush events plus grouped lookup hit/miss stats).
# Read-only analysis of logs; writes the summary to stdout (redirect as needed).
import re, sys, collections
path = sys.argv[1]
ev_re = re.compile(r'^TLBEV cycle=(\d+) (FILL vpn=(\w+) pfn=(\w+) rw=(\d) us=(\d) repl=(\d+)|INVLPG vpn=(\w+)|FLUSH_ALL|LOOKUP vpn=(\w+) hit=(\d) pfn=(\w+) rw=(\d) us=(\d) perm_ok=(\d) cpl3=(\d) wr=(\d) ctx=(\d) cpl=(\d) cr0=(\w+))')
events = collections.defaultdict(list)   # vpn -> list of (cycle, text)
lookups = collections.defaultdict(list)  # vpn -> list of dict
flushes = []
summary = []
dump = []
for line in open(path, 'r', encoding='ascii', errors='replace'):
    line = line.rstrip('\n')
    if line.startswith('SUMMARY') or line.startswith('TLB_DUMP') or line.startswith('TLB_ENTRY') or line.startswith('CHECK FAIL'):
        summary.append(line)
    m = ev_re.match(line)
    if not m:
        continue
    cyc = int(m.group(1))
    if m.group(2).startswith('FILL'):
        vpn = m.group(3).lower()
        events[vpn].append((cyc, 'FILL pfn=%s rw=%s us=%s repl=%s' % (m.group(4), m.group(5), m.group(6), m.group(7))))
    elif m.group(2).startswith('INVLPG'):
        vpn = m.group(8).lower()
        events[vpn].append((cyc, 'INVLPG'))
    elif m.group(2) == 'FLUSH_ALL':
        flushes.append(cyc)
    else:
        vpn = m.group(9).lower()
        lookups[vpn].append(dict(cyc=cyc, hit=int(m.group(10)), pfn=m.group(11), rw=int(m.group(12)),
                                 us=int(m.group(13)), ok=int(m.group(14)), cpl3=int(m.group(15)),
                                 wr=int(m.group(16)), ctx=int(m.group(17)), cpl=int(m.group(18)), cr0=int(m.group(19), 16)))

print('== LOG:', path)
for s in summary:
    print(s)
print('FLUSH_ALL cycles:', flushes)
vnps = sorted(set(list(events.keys()) + list(lookups.keys())))
for vpn in vnps:
    evs = events.get(vpn, [])
    lks = lookups.get(vpn, [])
    if not lks and not evs:
        continue
    hits = [l for l in lks if l['hit'] == 1]
    misses = [l for l in lks if l['hit'] == 0]
    fails = [l for l in lks if l['hit'] == 1 and l['ok'] == 0]
    print('VPN %s: lookups=%d hit=%d miss=%d hit_perm_fail=%d' % (vpn, len(lks), len(hits), len(misses), len(fails)))
    # group lookups by (hit, ok, cpl3, wr, rw, us, ctx) and print cycle range
    groups = collections.OrderedDict()
    for l in lks:
        key = (l['hit'], l['ok'], l['cpl3'], l['wr'], l['rw'], l['us'], l['ctx'])
        groups.setdefault(key, []).append(l)
    for key, arr in groups.items():
        hit, ok, cpl3, wr, rw, us, ctx = key
        print('    LOOKUP hit=%d perm_ok=%d cpl3=%d wr=%d ctx=%d cached_rw=%d cached_us=%d : n=%d cycles %d..%d (first pfn=%s)' % (
            hit, ok, cpl3, wr, ctx, rw, us, len(arr), arr[0]['cyc'], arr[-1]['cyc'], arr[0]['pfn']))
    for cyc, t in evs:
        print('    EVENT cycle=%d %s' % (cyc, t))
