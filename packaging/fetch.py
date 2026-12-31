"""Download the parts of the packages into $PARTS and check their published SHA-256 sums."""
import json,urllib.request,hashlib,os,re,sys,subprocess,tarfile,io
from concurrent.futures import ThreadPoolExecutor
sys.path.insert(0,os.path.dirname(os.path.abspath(__file__)))
import tree
LINUX=tree.LINUX+['sdl3','libdav1d7']
D=os.environ.get('PARTS') or os.path.expanduser('~/.cache/video-menu-studio-build/parts')
UA={'User-Agent':'package-build'}
for x in ('pypi','appimage','conda','msys'): os.makedirs(f'{D}/{x}',exist_ok=True)
get=lambda u:urllib.request.urlopen(urllib.request.Request(u,headers=UA),timeout=60).read()
def save(job):
    url,out,sha=job
    if not(os.path.exists(out) and hashlib.sha256(open(out,'rb').read()).hexdigest()==sha):
        for n in range(4):
            try:
                b=get(url)
                if sha and hashlib.sha256(b).hexdigest()!=sha: raise ValueError('checksum '+url)
                open(out,'wb').write(b); break
            except Exception as e:
                if n==3: return f'FAILED {url} {e}'
    return None
jobs=[]
d=json.loads(get('https://pypi.org/pypi/pillow/13.0.0/json'))
for u in d['urls']:
    if 'cp314-cp314-manylinux' in u['filename'] and 'x86_64' in u['filename']: jobs.append((u['url'],f"{D}/pypi/{u['filename']}",u['digests']['sha256']))
for repo,name in (('appimagetool','appimagetool-x86_64.AppImage'),('type2-runtime','runtime-x86_64')):
    r=json.loads(get(f'https://api.github.com/repos/AppImage/{repo}/releases/tags/continuous'))
    a=next(a for a in r['assets'] if a['name']==name); jobs.append((a['browser_download_url'],f'{D}/appimage/{name}',(a.get('digest') or '').replace('sha256:','')))
# conda-forge
P={}
for a in ('linux-64','noarch'):
    j=json.loads(get(f'https://conda.anaconda.org/conda-forge/{a}/current_repodata.json'))
    for k in ('packages','packages.conda'):
        for fn,v in j[k].items():
            if v['name']=='python' and not v['version'].startswith('3.14'): continue
            if v['name']=='python' and 'cp314t' in v['build']: continue
            v=dict(v,fn=fn,ch=a); P.setdefault(v['name'],[]).append(v)
def ver(s):
    s=s.split('!')[-1]
    return [int(x) if x.isdigit() else -1 for x in re.split(r'[._\-+]',s)]
def ok(v,spec):
    p=spec.split(); 
    if len(p)<2: return True
    def one(c):
        m=re.match(r'(>=|<=|==|!=|=|<|>|~=)?(.*)',c); op,x=m.groups(); star=x.endswith('*'); x=x.rstrip('*').rstrip('.'); a,b=ver(v['version']),ver(x.rstrip('a0') if x.endswith('.0a0') else x)
        if x in('',): return True
        n=max(len(a),len(b)); A,B=a+[0]*(n-len(a)),b+[0]*(n-len(b))
        if op in(None,'==','=') : return a[:len(b)]==b if (star or op=='=') else A==B
        return {'>=':A>=B,'<=':A<=B,'<':A<B,'>':A>B,'!=':A!=B,'~=':A>=B}[op]
    if not any(all(one(c) for c in alt.split(',')) for alt in p[1].split('|')): return False
    return len(p)<3 or bool(re.fullmatch(p[2].replace('*','.*'),v['build']))

import itertools
ROOT=['python 3.14.*','python_abi 3.14.* *_cp314','pillow','sdl3','libdav1d7']
rank=lambda v:(not v.get('track_features'),ver(v['version']),v['build_number'],v.get('timestamp',0))
def solve(fixed):
    """Pick the newest build of everything that agrees with the fixed packages; grow the fixed set on conflicts."""
    for rnd in range(60):
        seen={}; specs={}; q=[(x,'') for x in ROOT]; who={}
        while q:
            s,by=q.pop(0); n=s.split()[0]
            if n.startswith('__'): continue
            specs.setdefault(n,set()).add(s); who.setdefault(n,[]).append((s,by))
            if n in seen: continue
            c=[v for v in P.get(n,[]) if (n not in fixed or v['fn']==fixed[n]['fn']) and (n,v['fn']) not in ban
               and all(ok(fixed[d.split()[0]],d) for d in v['depends'] if d.split()[0] in fixed) and all(ok(v,x) for x in specs[n])]
            if not c: return None,f'nothing fits {n} {who[n][:4]}'
            seen[n]=max(c,key=rank); q+=[(d,n) for d in seen[n]['depends']]
        viol=[n for n,v in seen.items() if not all(ok(v,x) for x in specs[n])]
        if not viol: return seen,'ok'
        n=viol[0]; c=[v for v in P[n] if all(ok(v,x) for x in specs[n])]
        if c: fixed=dict(fixed,**{n:max(c,key=rank)}); continue
        # two packages disagree: try each version of the shared one
        best=None
        for v in sorted(P[n],key=rank,reverse=True)[:6]:
            r,w=solve(dict(fixed,**{n:v}))
            if r: return r,w
            best=w
        return None,f'{n}: {best}'
    return None,'rounds'
ban=set()
P['python_abi']=[{'name':'python_abi','version':'3.14','build':'8_cp314','build_number':8,'fn':'python_abi','depends':[],'size':0,'ch':'','sha256':'','license':''}]   # a rule only, no files
py=max((v for v in P['python'] if ok(v,'python 3.14.*')),key=rank); abi=max((v for v in P['python_abi'] if ok(v,'python_abi 3.14.* *_cp314')),key=rank)
seen,why=solve({'python':py,'python_abi':abi})
if not seen: sys.exit('solver: '+why)
rnd,viol,bad=0,[],[]
print('conda',len(seen),round(sum(v['size'] for v in seen.values())/1e6),'MB; rounds',rnd,'unmet',viol,[b for b in bad if b[0]==rnd])
lack=[n for n in LINUX if n not in seen]
if lack: sys.exit('not among the packages: '+' '.join(lack))
seen={n:seen[n] for n in LINUX}                    # the rest only helped to choose versions that fit together
for v in seen.values(): jobs.append((f"https://conda.anaconda.org/conda-forge/{v['ch']}/{v['fn']}",f"{D}/conda/{v['fn']}",v['sha256']))
# MSYS2
M='https://repo.msys2.org/mingw/ucrt64/'; raw=subprocess.run(['zstd','-dc'],input=get(M+'ucrt64.db.tar.zst'),capture_output=True).stdout
W={};prov={}
t=tarfile.open(fileobj=io.BytesIO(raw))
for m in t:
    if m.name.endswith('/desc'):
        f={k:v.split('\n') for k,v in re.findall(r'%(\w+)%\n(.*?)\n\n',t.extractfile(m).read().decode()+'\n',re.S)}; W[f['NAME'][0]]=f
        for x in f.get('PROVIDES',[]): prov.setdefault(re.split('[<>=]',x)[0],f['NAME'][0])
pre='mingw-w64-ucrt-x86_64-'; win={n:W[pre+n] for n in tree.WINDOWS+['dav1d']}   # tree.py says if one is missing
print('msys',len(win),round(sum(int(f['CSIZE'][0]) for f in win.values())/1e6),'MB')
for f in win.values(): jobs.append((M+f['FILENAME'][0],f"{D}/msys/{f['FILENAME'][0]}",f['SHA256SUM'][0]))
# NSIS makes the Windows installer
U='http://archive.ubuntu.com/ubuntu/pool/universe/n/nsis/'
NS=[('nsis_3.10-2ubuntu2_amd64.deb','a467b73f6498fa77eb7f5e69dbb3a740bff67fb5a136b74e2d85d5f077478538'),('nsis-common_3.10-2ubuntu2_all.deb','85235ccadf16de6ea9d9893f06e37e4767fba23c18030a0b6f29e484adb57bf8')]
os.makedirs(D+'/nsis-deb',exist_ok=True)
for f,h in NS: jobs.append((U+f,f'{D}/nsis-deb/{f}',h))
json.dump({'conda':list(seen.values()),'msys':[{k:v for k,v in f.items() if k in('NAME','VERSION','LICENSE','URL','FILENAME')} for f in win.values()]},open(D+'/list.json','w'))
if '--dry' in sys.argv: sys.exit()
with ThreadPoolExecutor(6) as ex: r=[x for x in ex.map(save,jobs) if x]
print('downloaded',len(jobs)-len(r),'of',len(jobs)); print('\n'.join(r)); print([(os.path.basename(j[1]),'no checksum published') for j in jobs if not j[2]])
if not r:
    for f,_ in NS: subprocess.run(['dpkg-deb','-x',f'{D}/nsis-deb/{f}',D+'/nsis'],check=True)
else: os.remove(D+'/list.json'); sys.exit('some parts are missing; run this again')
