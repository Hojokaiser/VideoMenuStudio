"""Checks an exported MKV against the official Matroska rules (RFC 9559).

  python3 -I check_mkv.py ebml_matroska.xml film.mkv [more files that its chapters link to]

The schema is in https://github.com/ietf-wg-cellar/matroska-specification. On top of it come rules that
the schema does not hold: one segment per EBML document, and what linked chapters may point to.
"""
import sys,xml.etree.ElementTree as ET,struct,collections
S={};N={}
for e in ET.parse(sys.argv[1]).getroot():
    if not e.tag.endswith('element'):continue
    a=e.attrib;S[int(a['id'],16)]=a;N[a['path']]=a
    a['enum']=[x.get('value') for r in e if r.tag.endswith('restriction') for x in r]
clean=lambda p:p.replace('+','')
import re
norm=lambda p:re.sub(r'\([^)]*\)','',p).replace('+','')
P={i:norm(a['path']) for i,a in S.items()}
G={0xEC:'Void',0xBF:'CRC-32'}
bad=collections.Counter()
f=open(sys.argv[2],'rb');import os;end=os.path.getsize(sys.argv[2])
def hd(p):
    f.seek(p);d=f.read(12);il=9-d[0].bit_length();i=int.from_bytes(d[:il],'big');sl=9-d[il].bit_length();n=int.from_bytes(d[il:il+sl],'big')&((1<<7*sl)-1);return i,p+il+sl,n
def walk(p,e,path,depth):
    seen=collections.Counter()
    while p<e:
        i,d,n=hd(p)
        if d+n>e:bad[f'{path}: element {i:X} longer than its parent']+=1;return
        p=d+n
        if i in G:continue
        if i not in S:bad[f'{path}: unknown element {i:X}']+=1;continue
        a=S[i];seen[i]+=1
        pp=P[i].rsplit('\\',1)[0]
        if pp!=path and not(a.get('recursive')=='1' and P[i]==path):bad[f"{a['name']} not allowed in {path}"]+=1
        if a.get('maxver')=='0' or (a.get('minver') and int(a['minver'])>4):bad[f"{a['name']} belongs to another version (minver {a.get('minver')} maxver {a.get('maxver')})"]+=1
        t=a['type']
        if t=='master':
            if a['name']!='Cluster' or depth<3:walk(d,d+n,P[i],depth+1)
        else:
            f.seek(d);v=f.read(min(n,64))
            if t=='uinteger':
                x=int.from_bytes(v,'big')
                if n>8:bad[a['name']+' longer than 8 bytes']+=1
                if a.get('range')=='not 0' and x==0:bad[a['name']+' is 0']+=1
                if a['enum'] and str(x) not in a['enum']:bad[f"{a['name']}={x} not in list"]+=1
                if a['name'].endswith('UID') or a['name']=='TrackNumber':U[(seg,a['name'])].append(x)
            if a.get('length','').isdigit() and int(a['length'])!=n:bad[f"{a['name']} length {n}, must be {a['length']}"]+=1
    for i,c in seen.items():
        m=S[i].get('maxOccurs')
        if m and c>int(m) and S[i].get('recurring')!='1':bad[f"{S[i]['name']} {c}x in {path}, at most {m}"]+=1
    for i,a in S.items():
        if P[i].rsplit('\\',1)[0]==path and int(a.get('minOccurs') or 0)>0 and not seen[i] and 'default' not in a:bad[f"{a['name']} missing in {path}"]+=1
U=collections.defaultdict(list);seg=0;p=0;top=[]
while p<end:
    i,d,n=hd(p);top.append('EBML' if i==0x1A45DFA3 else 'Segment' if i==0x18538067 else hex(i))
    if i==0x18538067:seg+=1;walk(d,d+n,'\\Segment',1)
    p=d+n
for (s,k),v in U.items():
    if k in('ChapterUID','TrackUID','TrackNumber','FileUID','EditionUID') and len(set(v))!=len(v):bad[f'{k} repeated in segment {s}']+=1
kids=lambda b:list(_kids(b))
def _kids(b):
    p=0
    while p<len(b):
        il=9-b[p].bit_length();i=int.from_bytes(b[p:p+il],'big');sl=9-b[p+il].bit_length();n=int.from_bytes(b[p+il:p+il+sl],'big')&((1<<7*sl)-1);d=p+il+sl;yield i,b[d:d+n];p=d+n
for a,b in zip([None]+top,top):
    if b=='Segment' and a!='EBML':bad['a segment without its own EBML header']+=1
    if b not in('EBML','Segment','0xec'):bad['unexpected element at the top level: '+b]+=1
def infos(name):
  global f
  f=open(name,'rb');end=os.path.getsize(name);info=[];p=0
  while p<end:
      i,d,n=hd(p)
      if i==0x18538067:
          x={'chap':b''};q=d
          while q<d+n:
              j,e,m=hd(q)
              if j in(0x1549A966,0x1043A770):
                  f.seek(e);x['info' if j==0x1549A966 else 'chap']=f.read(m)
              q=e+m
          k=dict(kids(x['info']));t=k[0x4489];x['uid']=k.get(0x73A4)
          x['ns']=struct.unpack('>f' if len(t)==4 else '>d',t)[0]*int.from_bytes(k.get(0x2AD7B1,b'\x0f\x42\x40'),'big');info.append(x)
      p=d+n
  return info
info=infos(sys.argv[2]);others=[x for n in sys.argv[3:] for x in infos(n)]
length={x['uid']:x['ns'] for x in info+others}
if len(length)!=len(info+others):bad['two segments with the same SegmentUUID']+=1
atoms=0
for x in info:
    for i,ed in kids(x['chap']):
        for j,at in kids(ed) if i==0x45B9 else ():
            if j!=0xB6:continue
            c=dict(kids(at));atoms+=1;to=c.get(0x6E67);a,b=(int.from_bytes(c.get(k,b''),'big') for k in(0x91,0x92))
            if to==x['uid']:bad['a chapter names its own segment']+=1
            if to and to not in length:bad['a chapter names a segment that is not in these files']+=1
            if b<a:bad['a chapter ends before it starts']+=1
            if b>length.get(to or x['uid'],0)+1e6:bad['a chapter reaches past the end of its video']+=1
print('top level:',top);print('problems:',dict(bad) or 'none')
print('chapters:',atoms);sys.exit(1 if bad else 0)
