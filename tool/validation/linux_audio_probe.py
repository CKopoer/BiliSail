import ctypes as c,json,os,sys,time,wave
from pathlib import Path
base=Path("build/mobile-audio-route")
driver=sys.argv[1]
loc=Path(os.environ["AUDIO_LIB"])
lib=c.CDLL(str(loc))
def fn(name,r,*a):
    f=getattr(lib,"mpv_"+name);f.restype=r;f.argtypes=a;return f
V=c.c_void_p;S=c.c_char_p;I=c.c_int
handle=fn("create",V)()
opt=fn("set_option_string",I,V,S,S)
prop=fn("set_property_string",I,V,S,S)
get=fn("get_property_string",V,V,S)
free=fn("free",None,V)
def read(k):
    ptr=get(handle,k.encode())
    if not ptr:return ""
    try:return c.string_at(ptr).decode(errors="replace")
    finally:free(ptr)
def check(rc):
    if rc<0:raise RuntimeError(rc)
def advancing():
    last=None
    for _ in range(75):
        pos=read("time-pos")
        if read("current-ao")==driver and pos:
            pos=float(pos)
            if last is not None and pos>last+0.2:return
            if last is None:last=pos
        time.sleep(.08)
    raise AssertionError((read("current-ao"),read("time-pos")))
fixture=(base/(driver+".wav")).resolve()
with wave.open(str(fixture),"wb") as wav:
    wav.setparams((2,2,48000,0,"NONE","not compressed"));wav.writeframes(b"\0"*(48000*4*8))
try:
    for k,v in {"ao":driver,"vid":"no","audio-display":"no","idle":"yes","loop-file":"inf"}.items():
        check(opt(handle,k.encode(),v.encode()))
    check(fn("initialize",I,V)(handle))
    cmd=fn("command",I,V,c.POINTER(S))
    check(cmd(handle,(S*3)(b"loadfile",os.fsencode(fixture),None)))
    advancing()
    devices=json.loads(read("audio-device-list"))
    print('Output count:', sum(d['name'].startswith(driver+'/') for d in devices))
    chosen=next(d["name"] for d in devices if d["name"].startswith(driver+"/"))
    check(prop(handle,b"audio-device",chosen.encode()));advancing()
    other=next((d["name"] for d in devices if d["name"].startswith(driver+"/") and d["name"]!=chosen),None)
    assert other is not None
    if other:
        check(prop(handle,b"audio-device",other.encode()));advancing();print("Second output advanced")
    check(prop(handle,b"pause",b"yes"));check(prop(handle,b"audio-device",b"auto"))
    check(prop(handle,b"pause",b"no"));advancing()
    print(driver,"48 kHz stereo opened, clock advanced with explicit output and after resuming on auto")
finally:fn("terminate_destroy",None,V)(handle)
