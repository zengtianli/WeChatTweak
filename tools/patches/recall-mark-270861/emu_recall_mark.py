"""Run the real CoReplaceOriginMessageByRevoke and the real chat-view insert loop of build
270861 in unicorn, stock vs patched. Callees are stubbed and recorded; nothing touches WeChat.
Usage: emu_recall_mark.py <pristine WeChat.app, build 270861>   (needs unicorn, numpy, capstone)"""
import json,os,random,struct,sys
from unicorn import *
from unicorn.arm64_const import *
H=os.path.dirname(os.path.abspath(__file__)); ROOT=os.path.dirname(os.path.dirname(os.path.dirname(H)))
sys.path.insert(0,ROOT+'/tools')
from port_build import slices  # noqa: E402
IMG=slices(sys.argv[1])['arm64']; ENT=json.load(open(H+'/entries.json'))['entries']
X=[globals()['UC_ARM64_REG_X%d'%i] for i in range(29)]+[UC_ARM64_REG_X29,UC_ARM64_REG_X30]
F0,F1=0x32295ac,0x322b2f4; U0,U1=0x9bc5cc,0x9bcf78; CAVE=(0x5c06620,0x5c07000)
HEAP=0x20000000; STK=0x40000000; STUB=0x50000000
p64=lambda v:struct.pack('<Q',v&(2**64-1)); p32=lambda v:struct.pack('<I',v&0xffffffff)
class M:
    def __init__(s,patched):
        u=s.u=Uc(UC_ARCH_ARM64,UC_MODE_ARM); u.ctl_set_cpu_model(UC_CPU_ARM64_MAX)
        n=(len(IMG)+0xfff)&~0xfff; u.mem_map(0,n+0x100000); u.mem_write(0,IMG)
        u.mem_map(HEAP,0x400000); u.mem_map(STK,0x100000); u.mem_map(STUB,0x1000)
        if patched:
            for e in ENT: u.mem_write(int(e['addr'],16),bytes.fromhex(e['asm']))
        s.h=HEAP; s.out=False
        u.hook_add(UC_HOOK_CODE,s._c)
        s.rng=(0,0)
    def _c(s,u,a,n,_):
        if not(s.rng[0]<=a<s.rng[1] or CAVE[0]<=a<CAVE[1]): s.out=True; u.emu_stop()
    def r(s,i): return s.u.reg_read(X[i])
    def w(s,i,v): s.u.reg_write(X[i],v)
    def alloc(s,n,fill=b'\0'): a=s.h; s.h+=(n+31)&~15; s.u.mem_write(a,(fill*n)[:n]); return a
    def q(s,a): return struct.unpack('<Q',s.u.mem_read(a,8))[0]
    def d(s,a): return struct.unpack('<I',s.u.mem_read(a,4))[0]
    def string(s,a,t,force_long=False):
        b=t.encode() if isinstance(t,str) else t
        if len(b)<=22 and not force_long: s.u.mem_write(a,b+b'\0'*(23-len(b))+bytes([len(b)]))
        else:
            h=s.alloc(len(b)+16); s.u.mem_write(h,b); s.u.mem_write(a,struct.pack('<QQQ',h,len(b),(len(b)+16)|1<<63))
    def rdstr(s,a):
        n=s.u.mem_read(a+23,1)[0]
        if n&0x80: return bytes(s.u.mem_read(s.q(a),s.q(a+8)))
        return bytes(s.u.mem_read(a,n))
    def run(s,rng,start,stubs,sp,end=STUB+0x800,limit=4000):
        s.rng=rng; s.u.reg_write(UC_ARM64_REG_SP,sp); s.w(30,end); pc=start; log=[]
        for _ in range(limit):
            s.out=False; s.u.emu_start(pc,0xffffffffffff,count=400000)
            pc=s.u.reg_read(UC_ARM64_REG_PC)
            assert s.out,'no progress at %x'%pc
            if pc==end: return log
            f=stubs.get(pc); ret=s.r(30)
            x0=f(s) if f else 0
            log.append(pc)
            # clobber caller-saved like a real call would
            for i in range(1,18): s.w(i,0xc10bbe7000+i)
            s.w(0,x0 or 0); pc=ret
        raise Exception('limit')
def msg(m,a,local,server,seq,ctime,typ=1,sub=0,src=1,sess='friend',sender='friend'):
    m.u.mem_write(a,b'\0'*0x268)
    m.string(a+0x18,sess); m.string(a+0x30,sender)
    m.u.mem_write(a+0xc,p32(typ)+p32(sub)); m.u.mem_write(a+0xdc,p32(local)+p64(server)+p64(seq)[:8])
    m.u.mem_write(a+0xfc,p32(ctime)); m.u.mem_write(a+0x110,p32(src))
def fields(m,a): return dict(local=m.d(a+0xdc),server=m.q(a+0xe0),seq=m.q(a+0xe8),ctime=m.d(a+0xfc),src=m.d(a+0x110),type=m.d(a+0xc))
SID=0x1122334455667788
def recall(patched,tip,found,pat=False,force_long=False,final=0):
    m=M(patched); ev=[]; obj=m.alloc(0x400); vt=m.alloc(0x400)
    for i in range(0,0x400,8): m.u.mem_write(vt+i,p64(STUB))
    m.u.mem_write(obj,p64(vt)); selfname=m.alloc(32); m.string(selfname,'me')
    ext=m.alloc(0x400); m.u.mem_write(ext,p64(vt)); m.u.mem_write(ext+0x1c8,p64(SID)); m.string(ext+0x1d0,tip,force_long); m.string(ext+0x1e8,'friend')
    ext2=m.alloc(0x400); m.u.mem_write(ext2,p64(vt))
    add=m.alloc(0x268); msg(m,add,0,999,1700000900000,1700000900,typ=10002,src=7); m.u.mem_write(add+0x210,p64(ext))
    this=m.alloc(0x400); m.u.mem_write(this+0x130,p64(obj)); out=m.alloc(0x300,b'\xcc')
    orig=dict(local=41,server=SID,seq=1700000100000,ctime=1700000100,typ=49 if pat else 1,sub=62 if pat else 0,src=3)
    def sp_(s): s.u.mem_write(s.r(8),p64(obj)+p64(0))
    def estr(s): s.u.mem_write(s.r(8),b'\0'*24)
    def getorig(flag):
        def f(s):
            a=s.r(8); s.u.mem_write(a,b'\0'*0x270)
            if flag: msg(s,a,**orig); s.u.mem_write(a+0x268,b'\1')
        return f
    def ctor(s): s.u.mem_write(s.r(0),b'\0'*0x268)
    def settype(s): s.u.mem_write(s.r(0)+0xc,p32(s.r(1)))
    def copyopt(s):
        s.u.mem_write(s.r(0),bytes(s.u.mem_read(s.r(1),0x268)))
    def ins(kind):
        def f(s):
            a=s.r(1); ev.append((kind,fields(s,a))); b=bytearray(s.u.mem_read(a,0x268))
            if kind=='insert_auto_id': b[0xdc:0xe0]=p32(77)
            s.u.mem_write(s.r(8),bytes(b))
        return f
    def dele(s): ev.append(('DELETE',fields(s,s.r(1)),'flag',s.r(2)))
    def lose(s): ev.append(('remember_lost_original',))
    st={STUB:lambda s:selfname,0x6ebee10:lambda s:s.r(0),0x437f8a4:lambda s:obj,0x5b78004:lambda s:0,0x6ebe24c:lambda s:s.alloc(s.r(0)+64),
        0x4380718:sp_,0x4296db8:sp_,0x27e0594:sp_,0x2f01090:sp_,0x321eef8:estr,0x486f92c:estr,0x48cdf78:estr,
        0x2f1b154:getorig(found),0x2f10c40:getorig(final==2),0x2f32c4c:lambda s:12345 if final else 0,
        0x486ae90:ctor,0x486d470:settype,0x2a88054:copyopt,0x2a89f1c:copyopt,0x2f43228:ins('insert_auto_id'),0x2f432ac:ins('insert_keep_id'),
        0x2f19280:dele,0x48711a8:lambda s:s.u.mem_write(s.r(0)+0x210,p64(ext2)),0x4a0e10:lambda s:None,
        0x6ebe2ac:lambda s:s.u.mem_write(s.r(0),bytes([s.r(1)&255])*s.r(2)),
        0x1afd0:lambda s:None,0x1b050:lambda s:None}
    keep=[0xabc000+i for i in range(19,29)]
    for i,v in zip(range(19,29),keep): m.w(i,v)
    m.w(29,STK+0xf0000); m.w(0,this); m.w(1,add); m.w(8,out); sp=STK+0xe0000
    log=m.run((F0,F1),F0,st,sp)
    assert [m.r(i) for i in range(19,29)]==keep and m.u.reg_read(UC_ARM64_REG_SP)==sp and m.r(29)==STK+0xf0000,'callee-saved registers damaged'
    ret=fields(m,out) if m.u.mem_read(out+0x268,1)[0]==1 else None
    return ev,ret,m.q(ext+0x1c8)
def key(ev): return [e[0] for e in ev]
bad=0
def chk(n,c,extra=''):
    global bad; bad+=not c; print(('ok   ' if c else 'FAIL ')+n,extra)
OTH='"张三" 撤回了一条消息'; ME='你撤回了一条消息'
# --- stock behaviour, to prove the harness reproduces the real thing
e,r,_=recall(False,OTH,True); chk('stock: other, found -> original deleted and replaced',key(e)==['DELETE','insert_keep_id'] and e[1][1]['local']==41,e)
e,r,_=recall(False,OTH,False); chk('stock: original missing -> placeholder at recall time',key(e)==['insert_auto_id'] and e[0][1]['seq']==1700000900000 and e[0][1]['server']==SID,e)
stock_self=recall(False,ME,True); stock_pat=recall(False,ME,True,pat=True)
# --- patched
for lng in(False,True):
  for tip in(OTH,'x recalled','"Alice" recalled a message','"李四" 撤回了一条消息，重新编辑','','撤'):
    e,r,nid=recall(True,tip,True,force_long=lng)
    ok=key(e)==['insert_auto_id'] and e[0][1]==dict(local=0,server=0,seq=1700000100000,ctime=1700000100,src=3,type=10000) and r and r['local']==77
    chk('patched other long=%d %r: no delete, tip takes original position'%(lng,tip[:14]),ok,'' if ok else (e,r))
  for tip in(ME,'你收回了一条消息','你回收了一条消息','You recalled a message'):
    e,r,nid=recall(True,tip,True,force_long=lng); s=recall(False,tip,True,force_long=lng)
    chk('patched self long=%d %r: identical to stock'%(lng,tip[:14]),(e,r,nid)==s and key(e)==['DELETE','insert_keep_id'])
e,r,nid=recall(True,OTH,False); chk('patched other, missing: id 0 like today',key(e)==['insert_auto_id'] and e[0][1]==dict(local=0,server=0,seq=1700000900000,ctime=1700000900,src=7,type=10000) and nid==0,e)
e,r,nid=recall(True,ME,False); chk('patched self, missing: identical to stock',(e,r,nid)==recall(False,ME,False))
e,r,_=recall(True,OTH,True,pat=True); chk('patched other, pat: kept, tip below',key(e)==['insert_auto_id'] and e[0][1]['seq']==1700000100000,e)
chk('patched self, pat: identical to stock',recall(True,ME,True,pat=True)==stock_pat,key(stock_pat[0]))
e,r,_=recall(True,OTH,False,final=2); chk('patched other, found through final svrid (file): kept',key(e)==['insert_auto_id'] and e[0][1]['seq']==1700000100000,e)
e,r,_=recall(True,ME,False,final=2); chk('patched self, final svrid: identical to stock',(e,r)==recall(False,ME,False,final=2)[:2],key(e))
# --- chat view insert position: run the real loop 0x9bcafc..0x9bccb8
def view(patched,items,new,bottom=1,top=1):
    m=M(patched); this=m.alloc(0x400); arr=m.alloc(16*len(items)+16)
    for i,(seq,loc) in enumerate(items):
        o=m.alloc(0x200); m.u.mem_write(o+0xa0,p64(seq)); m.u.mem_write(o+0x74,p32(loc)); m.u.mem_write(arr+16*i,p64(o)+p64(0))
    m.u.mem_write(this+0x90,p64(arr)+p64(arr+16*len(items))); m.u.mem_write(this+0x370,bytes([top,bottom]))
    n=m.alloc(0x200); m.u.mem_write(n+0xa0,p64(new[0])); m.u.mem_write(n+0x74,p32(new[1]))
    m.w(28,this+0x90); m.w(20,this); m.w(19,n); m.w(27,arr+16*len(items)); m.w(29,STK+0xf0000); m.u.reg_write(UC_ARM64_REG_SP,STK+0xe0000)
    pc=0x9bcafc; m.rng=(0x9bcafc,0x9bccb8)
    for _ in range(500):
        m.out=False; m.u.emu_start(pc,0xffffffffffff,count=100000); pc=m.u.reg_read(UC_ARM64_REG_PC)
        if pc in(0x6ebee10,0x5dd240): pc=m.r(30); continue
        if pc==0x9bcab8: return None
        if pc==0x9bccb8:
            v=m.r(25)&0xffffffff; return None if v>>31 else v
        raise Exception(hex(pc))
L=[(1000,1),(2000,2),(3000,3)]
chk('view stock: same sort_seq is not shown live',view(False,L,(2000,9)) is None)
chk('view patched: tip under middle message',view(True,L,(2000,9))==2)
chk('view patched: tip under last message',view(True,L,(3000,9))==3)
chk('view patched: tip under first message',view(True,L,(1000,9))==1)
chk('view patched: burst in one second',view(True,[(5000,1),(5001,2),(5002,3)],(5001,9))==2)
chk('view patched: second recall next to first',view(True,[(1000,1),(1000,8),(2000,2)],(2000,9))==3)
chk('view patched: tip at the end (today\'s behaviour) unchanged',view(True,L,(9000,9))==view(False,L,(9000,9))==3)
chk('view patched: older than loaded range, not at top -> skipped as stock',view(True,L,(500,9),top=0) is None and view(False,L,(500,9),top=0) is None)
# --- marker scanner vs the field-tested payload, random strings
def old_self(text):
    import subprocess  # config.json now ships this patch; 82916b4 is the last commit with the payload it replaced
    cfg=json.loads(subprocess.check_output(['git','-C',ROOT,'show','82916b4:config.json']))
    pl=[e for v in cfg if v['version']=='270861' for t in v['targets'] if t['identifier']=='revoke-keeptip' for e in t['entries'] if e['addr'].lower()=='5c06620'][0]['asm']
    return bytes.fromhex(pl)
OLD=old_self('')
def scanvm(code):
    u=Uc(UC_ARCH_ARM64,UC_MODE_ARM); u.mem_map(0x5c06000,0x1000); u.mem_map(0x48c1000,0x1000); u.mem_map(HEAP,0x10000); u.mem_map(STK,0x10000)
    u.mem_write(0x5c06620,code); return u
NEW=bytes.fromhex([e for e in ENT if e['addr']=='5c06620'][0]['asm'])
UO,UN=scanvm(OLD),scanvm(NEW)
frag=[b'\xe4\xbd\xa0',b'\xe6\x92\xa4',b'\xe5\x9b\x9e',b'\xe6\x94\xb6',b'You ',b'You reca',b'recalled',b'lled',b'a',b'\xe4',b'\xbd\xa0',b'"',b'\xe4\xba\x86',b'\x9e',b'\xb6']
random.seed(7); diff=pos=0; N=6000
for k in range(N):
    t=b''.join(random.choice(frag) for _ in range(random.randint(0,9)))
    lng=len(t)>22 or random.random()<.5
    so=struct.pack('<QQQ',HEAP+0x800,len(t),(len(t)+16)|1<<63) if lng else t+b'\0'*(23-len(t))+bytes([len(t)])
    for u in(UO,UN):
        u.mem_write(HEAP+0x800,t+b'\xe5\x9b\x9elled')  # bytes after the end must not matter
        u.mem_write(HEAP+0x1d0,so); u.mem_write(STK+0x2f0,p64(HEAP)); u.reg_write(UC_ARM64_REG_SP,STK); u.mem_write(HEAP+0x11c8,p64(5))
    UO.reg_write(X[21],HEAP+0x1d0); UO.reg_write(X[19],HEAP+0x1000); UO.reg_write(X[20],1)
    UO.emu_start(0x5c06620,0x48c1f24,count=100000); a=struct.unpack('<Q',UO.mem_read(HEAP+0x11c8,8))[0]==5
    UN.reg_write(X[30],0x48c1f00); UN.emu_start(0x5c06620+76,0x48c1f00,count=100000); b=UN.reg_read(X[0])==1
    diff+=a!=b; pos+=b
chk('marker scan equals the shipped payload on %d random strings (%d positive)'%(N,pos),diff==0,'' if not diff else diff)
print('FAILED %d'%bad if bad else 'ALL OK'); sys.exit(bool(bad))
