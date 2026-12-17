#!/usr/bin/env python3
"""scrub.py FILE...: same-length replacement of build-machine names inside a binary (debug paths), then the caller re-signs ad hoc.

The names come from the file named by $SCRUB_PAIRS (kept outside the repository; see bundler.conf.example), one rule per line:
    OLD<TAB>NEW     literal replacement, NEW must have the same length as OLD (applied in file order)
    ~OLD            case-insensitive replacement of OLD by the same number of 'x'
    # comment
Without $SCRUB_PAIRS the only rule is: the current user name, case-insensitive, becomes 'x' fill.
"""
import sys,re,os
rules=[]
pf=os.environ.get("SCRUB_PAIRS","")
if pf:
    for ln in open(pf,encoding="utf-8").read().splitlines():
        if not ln.strip() or ln.startswith("#"): continue
        if ln.startswith("~"): rules.append(("i",ln[1:].encode(),None)); continue
        a,b=ln.split("\t"); a=a.encode(); b=b.encode()
        assert len(a)==len(b),(a,b)
        rules.append(("l",a,b))
else:
    import getpass; rules.append(("i",getpass.getuser().encode(),None))
for p in sys.argv[1:]:
    d=open(p,"rb").read(); o=d
    for k,a,b in rules:
        if k=="l": d=d.replace(a,b)
        else: d=re.sub(b"(?i)"+re.escape(a),lambda m:b"x"*len(m.group(0)),d)
    if d!=o: open(p,"wb").write(d); print("scrubbed",p)
