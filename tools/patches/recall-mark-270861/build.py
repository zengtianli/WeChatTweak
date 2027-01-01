"""Assemble the cave, resolve branches, write entries.json.
Usage: build.py <pristine WeChat.app, build 270861> [--check]   (needs clang and numpy/capstone; --check compares only)"""
import json,os,struct,subprocess,re,sys,tempfile
H=os.path.dirname(os.path.abspath(__file__)); ROOT=os.path.dirname(os.path.dirname(os.path.dirname(H)))
sys.path.insert(0,ROOT+'/tools')
from port_build import slices  # noqa: E402
W=tempfile.mkdtemp(prefix='recall-mark-')
CAVE=0x5c06620
EXT={'T_INSERT':0x322a770,'T_FOUND_NEXT':0x322a244,'T_MISSING_NEXT':0x322a5dc,'T_NORMAL':0x3229ee4,'T_PAT_DELETE':0x3229d90}
src=open(H+'/wechat-270861-keeptip-recall-mark.s').read()
order=[]
def rep(m): order.append(m.group(1)); return '.long 0xdead%04x'%(len(order)-1)
src=re.sub(r'\bb\s+(T_\w+)',rep,src)
open(W+'/cave.s','w').write(src)
subprocess.run(['clang','-arch','arm64','-c',W+'/cave.s','-o',W+'/cave.o'],check=True)
o=open(W+'/cave.o','rb').read()
ot=subprocess.run(['otool','-l',W+'/cave.o'],capture_output=True,text=True).stdout
sec=ot[ot.index('sectname __text'):];size=int(re.search(r'size (0x\w+)',sec).group(1),16);off=int(re.search(r'offset (\d+)',sec).group(1))
assert 'nreloc 0' in sec[:600],'unexpected relocations'
code=bytearray(o[off:off+size])
def b(frm,to): d=(to-frm)>>2; assert -(1<<25)<=d<(1<<25); return struct.pack('<I',0x14000000|(d&0x3ffffff))
for i in range(0,size,4):
    w=struct.unpack('<I',code[i:i+4])[0]
    if w>>16==0xdead: code[i:i+4]=b(CAVE+i,EXT[order[w&0xffff]])
nm=subprocess.run(['nm',W+'/cave.o'],capture_output=True,text=True).stdout
sym={l.split()[2]:int(l.split()[0],16) for l in nm.splitlines() if len(l.split())==3}
SLOT=348  # same slot length as the keeptip payload already in config.json
assert size<=SLOT,size
code+=b'\0'*(SLOT-size)
cfg=json.load(open(ROOT+'/config.json'))
v=[x for x in cfg if x['version']=='270861'][0]
old=[e for t in v['targets'] if t['identifier']=='revoke-keeptip' for e in t['entries'] if e['addr'].lower()=='5c06620'][0]['asm']
D=slices(sys.argv[1])['arm64']
orig=lambda a,n=4:D[a:a+n].hex().upper()
assert D[CAVE:CAVE+SLOT]==b'\0'*SLOT
U=lambda x:bytes(x).hex().upper()
E=[dict(arch='arm64',addr='48c1ab8',expected=['60060034','33000014'],asm='60060034'),
   dict(arch='arm64',addr='48c1e90',expected=['60E600F9','7FE600F9'],asm='60E600F9'),
   dict(arch='arm64',addr='48c1f20',expected=['93020052','C0114D14'],asm='93020052'),
   dict(arch='arm64',addr='5c06620',expected=['00'*SLOT,old],asm=U(code)),
   dict(arch='arm64',addr='322a240',expected=orig(0x322a240),asm=U(b(0x322a240,CAVE+sym['HookFound']))),
   dict(arch='arm64',addr='322a5d8',expected=orig(0x322a5d8),asm=U(b(0x322a5d8,CAVE+sym['HookMissing']))),
   dict(arch='arm64',addr='3229d8c',expected=orig(0x3229d8c),asm=U(b(0x3229d8c,CAVE+sym['HookPat']))),
   dict(arch='arm64',addr='9bcba8',expected=orig(0x9bcba8),asm='1F2003D5')]
for e in E[:3]: assert orig(int(e['addr'],16))==e['asm']
OUT=dict(version='270861',identifier='revoke-keeptip',entries=E)
if '--check' in sys.argv: assert json.load(open(H+'/entries.json'))==OUT,'entries.json differs'
else: json.dump(OUT,open(H+'/entries.json','w'),indent=2)
print('payload',size,'bytes',sym)
for e in E: print(e['addr'],e['expected'] if isinstance(e['expected'],str) else '[..]',e['asm'][:40])
