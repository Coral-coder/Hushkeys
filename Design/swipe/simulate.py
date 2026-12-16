import math, random, sys
words=[];zipf=[]
for line in open(sys.argv[1]):
    w,z=line.rstrip('\n').split('\t'); words.append(w); zipf.append(int(z)/100)
unit=(390-6)/10
keys={}
for i,c in enumerate("qwertyuiop"): keys[c]=(3+(i+.5)*unit,70)
for i,c in enumerate("asdfghjkl"): keys[c]=(3+(1+i)*unit,122)
for i,c in enumerate("zxcvbnm"): keys[c]=(3+(2+i)*unit,174)
byends={}
for idx,w in enumerate(words):
    l=[c for c in w.lower() if 'a'<=c<='z']
    if len(l)<2: continue
    byends.setdefault((l[0],l[-1]),[]).append(idx)
def length(p): return sum(math.dist(a,b) for a,b in zip(p,p[1:]))
def resample(p,n):
    tot=length(p)
    if tot==0: return [p[0]]*n
    step=tot/(n-1); res=[p[0]]; carried=0; prev=p[0]; i=1
    while i<len(p) and len(res)<n:
        nx=p[i]; seg=math.dist(prev,nx)
        if carried+seg>=step and seg>0:
            t=(step-carried)/seg; pt=(prev[0]+t*(nx[0]-prev[0]),prev[1]+t*(nx[1]-prev[1])); res.append(pt); prev=pt; carried=0
        else: carried+=seg; prev=nx; i+=1
    while len(res)<n: res.append(p[-1])
    return res
SIG=float(sys.argv[2]) if len(sys.argv)>2 else 0.32
FW=float(sys.argv[3]) if len(sys.argv)>3 else 0.55
EW=float(sys.argv[4]) if len(sys.argv)>4 else 0.0
def nearest(pt):
    s=sorted(keys.items(),key=lambda kv: math.dist(kv[1],pt))
    return [s[0][0]]+[k for k,v in s[1:3] if math.dist(v,pt)<unit*1.0]
def decode(path,limit=4):
    user=resample(path,40); dense=resample(path,120); pl=length(path)
    scored=[];seen=set()
    for s in nearest(path[0]):
        for e in nearest(path[-1]):
            for idx in byends.get((s,e),[]):
                w=words[idx]; lw=w.lower()
                if lw in seen: continue
                letters=[]
                for c in lw:
                    if 'a'<=c<='z' and (not letters or letters[-1]!=c): letters.append(c)
                if len(letters)<2: continue
                pts=[keys[c] for c in letters]
                ideal=length(pts); r=pl/max(ideal,unit*.6)
                if not (0.4<r<2.8): continue
                ok=True
                for p in pts[1:-1]:
                    if min(math.dist(p,q) for q in dense)>unit*1.2: ok=False;break
                if not ok: continue
                tmpl=resample(pts,40)
                d=sum(math.dist(a,b) for a,b in zip(user,tmpl))/40/unit
                de=math.dist(user[-1],tmpl[-1])/unit; ds=math.dist(user[0],tmpl[0])/unit
                cost=(d*d+EW*(de*de+ds*ds))/(2*SIG*SIG)-FW*zipf[idx]
                seen.add(lw); scored.append((cost,w))
    scored.sort(); return [w for _,w in scored[:limit]]
def simulate(word,noise=0.28,rng=random):
    letters=[]
    for c in word:
        if not letters or letters[-1]!=c: letters.append(c)
    pts=[keys[c] for c in letters]
    pts=[(x+rng.gauss(0,noise*unit),y+rng.gauss(0,noise*unit*0.8)) for x,y in pts]
    # densify with slight curve
    out=[]
    for a,b in zip(pts,pts[1:]):
        for t in range(8):
            f=t/8; out.append((a[0]+(b[0]-a[0])*f, a[1]+(b[1]-a[1])*f+math.sin(f*math.pi)*rng.gauss(0,4)))
    out.append(pts[-1]); return out
test="the hello world keyboard swipe tie test good going thanks love you meeting tomorrow probably great sounds rocket launch work home dinner tonight what when where because people really think about could would should please morning".split()
random.seed(1)
correct=0;tot=0;miss=[]
for w in test:
    for k in range(10):
        r=decode(simulate(w)); tot+=1
        if r and r[0].lower()==w: correct+=1
        else: miss.append((w,r[:3]))
print(f"sigma={SIG} fw={FW} top1 {correct}/{tot}")
from collections import Counter
print(Counter(m[0] for m in miss).most_common(12))
print(miss[:15])
