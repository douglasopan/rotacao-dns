"""Build a small native Windows x64 launcher with GNU as/ld; no downloads."""
from pathlib import Path
import base64, gzip, struct, subprocess, tempfile
from brand import make_icon, make_tray_ico

dll = 'KERNEL32.dll'
apis = ['GetSystemDirectoryW','CreateProcessW','WaitForSingleObject',
        'GetExitCodeProcess','CloseHandle','GetStdHandle','WriteFile','ExitProcess',
        'GetModuleFileNameW','GetCommandLineW','SetEnvironmentVariableW']
marker = 'PANDOT_UI_SECTION_3A76'
engine = Path('Engine.ps1').read_text(encoding='utf-8')
icon_text=base64.b64encode(make_tray_ico()).decode('ascii')
script = engine + '\n' + marker + '\n' + "$script:embeddedIcon='" + icon_text + "'\n" + Path('Interface.ps1').read_text(encoding='utf-8')
# Compression only keeps the embedded source under the Windows command-line limit.
packed = base64.b64encode(gzip.compress(script.encode('utf-8'),mtime=0)).decode('ascii')
bootstrap = "$m=[IO.MemoryStream]::new([Convert]::FromBase64String('" + packed + "'));$g=[IO.Compression.GzipStream]::new($m,[IO.Compression.CompressionMode]::Decompress);$r=[IO.StreamReader]::new($g,[Text.Encoding]::UTF8);try{$s=$r.ReadToEnd()}finally{$r.Dispose()};$p=$s -split '" + marker + "',2;$script:embeddedEngine=$p[0];& ([scriptblock]::Create($p[1]))"
assert '"' not in bootstrap
cmd = 'powershell.exe -NoLogo -NoProfile -NonInteractive -STA -Command "' + bootstrap + '"' 
assert len(cmd) < 32767, len(cmd)
def wide(s):
    return '\n'.join('.short ' + ','.join(str(ord(c)) for c in s[i:i+150]) for i in range(0,len(s),150)) + '\n.short 0\n'

a = r"""
.intel_syntax noprefix
.section .text
.global entry
entry:
    sub rsp, 88
    xor ecx,ecx
    lea rdx,[rip+selfpath]
    mov r8d,2048
    call QWORD PTR [rip+iat_GetModuleFileNameW]
    xor edx,edx
    test eax,eax
    jz publish_path
    cmp eax,2048
    jae publish_path
    lea rdx,[rip+selfpath]
publish_path:
    lea rcx,[rip+path_name]
    call QWORD PTR [rip+iat_SetEnvironmentVariableW]
    call QWORD PTR [rip+iat_GetCommandLineW]
    mov rdx,rax
    lea rcx,[rip+args_name]
    call QWORD PTR [rip+iat_SetEnvironmentVariableW]
    lea rcx, [rip+pathbuf]
    mov edx, 520
    call QWORD PTR [rip+iat_GetSystemDirectoryW]
    test eax,eax
    jz fail
    cmp eax, 450
    jae fail
    lea rdi,[rip+pathbuf]
    lea rdi,[rdi+rax*2]
    lea rsi,[rip+suffix]
copy:
    mov ax,WORD PTR [rsi]
    mov WORD PTR [rdi],ax
    add rsi,2
    add rdi,2
    test ax,ax
    jnz copy
    lea rcx,[rip+pathbuf]
    lea rdx,[rip+command]
    xor r8d,r8d
    xor r9d,r9d
    mov QWORD PTR [rsp+32],0
    mov QWORD PTR [rsp+40],0x08000000
    mov QWORD PTR [rsp+48],0
    mov QWORD PTR [rsp+56],0
    lea rax,[rip+startup]
    mov QWORD PTR [rsp+64],rax
    lea rax,[rip+process]
    mov QWORD PTR [rsp+72],rax
    call QWORD PTR [rip+iat_CreateProcessW]
    test eax,eax
    jz fail
    mov rcx,QWORD PTR [rip+process]
    mov edx,-1
    call QWORD PTR [rip+iat_WaitForSingleObject]
    mov rcx,QWORD PTR [rip+process]
    lea rdx,[rip+exitcode]
    call QWORD PTR [rip+iat_GetExitCodeProcess]
    mov rcx,QWORD PTR [rip+process+8]
    call QWORD PTR [rip+iat_CloseHandle]
    mov rcx,QWORD PTR [rip+process]
    call QWORD PTR [rip+iat_CloseHandle]
    mov ecx,DWORD PTR [rip+exitcode]
    call QWORD PTR [rip+iat_ExitProcess]
fail:
    mov ecx,-12
    call QWORD PTR [rip+iat_GetStdHandle]
    mov rcx,rax
    lea rdx,[rip+failure]
    mov r8d,failure_end-failure
    lea r9,[rip+written]
    mov QWORD PTR [rsp+32],0
    call QWORD PTR [rip+iat_WriteFile]
    mov ecx,1
    call QWORD PTR [rip+iat_ExitProcess]
.balign 4096
data_start:
.balign 8
startup: .long 104
.zero 100
process: .zero 24
exitcode: .long 1
written: .long 0
pathbuf: .zero 1040
selfpath: .zero 4096
failure: .ascii "Nao foi possivel iniciar o Windows PowerShell.\r\n"
failure_end:
.balign 2
suffix:
"""
a += wide(r'\WindowsPowerShell\v1.0\powershell.exe')
a += 'command:\n' + wide(cmd)
a += 'path_name:\n' + wide('PANDOT_DNS_IMAGE') + 'args_name:\n' + wide('PANDOT_DNS_ARGS')

a += '.balign 4096\nimports:\n'
def rva(label):
    return f'.long {label} - entry + 4096\n'
a += rva('lookup') + '.long 0,0\n' + rva('dll_name') + rva('iat') + '.zero 20\n'
a += 'lookup:\n'
for name in apis:
    a += rva(f'hint_{name}') + '.long 0\n'
a += '.quad 0\niat:\n'
for name in apis:
    a += f'iat_{name}:\n' + rva(f'hint_{name}') + '.long 0\n'
a += '.quad 0\niat_end:\n'
for name in apis:
    a += f'.balign 2\nhint_{name}: .short 0\n.asciz "{name}"\n'
a += f'dll_name: .asciz "{dll}"\n'

def pad(n, alignment):
    return (n+alignment-1) & -alignment

with tempfile.TemporaryDirectory() as tmp:
    asm, obj, raw = [Path(tmp)/n for n in ('launcher.s','launcher.o','launcher.bin')]
    asm.write_text(a, encoding='ascii')
    subprocess.run(['as','--64','-o',str(obj),str(asm)],check=True)
    # Check that everything is resolved within the single assembled section.
    rel = subprocess.check_output(['readelf','-r',str(obj)],text=True)
    assert 'no relocations' in rel, rel
    subprocess.run(['objcopy','-O','binary','-j','.text',str(obj),str(raw)],check=True)
    code = raw.read_bytes()
    sym = {l.split()[2]:int(l.split()[0],16) for l in subprocess.check_output(
        ['nm','--defined-only',str(obj)],text=True).splitlines() if len(l.split())==3}
assert sym['entry']==0
resource_start = pad(len(code),4096)
code = code.ljust(resource_start,b'\0')
manifest = b"""<?xml version="1.0" encoding="UTF-8" standalone="yes"?>
<assembly xmlns="urn:schemas-microsoft-com:asm.v1" manifestVersion="1.0">
  <assemblyIdentity version="5.1.1.0" processorArchitecture="amd64" name="PanDot.RotacaoDNS" type="win32"/>
  <trustInfo xmlns="urn:schemas-microsoft-com:asm.v3"><security><requestedPrivileges>
    <requestedExecutionLevel level="asInvoker" uiAccess="false"/>
  </requestedPrivileges></security></trustInfo>
</assembly>"""
# Win32 resources: icon images, icon group, and manifest.
imgs = [make_icon(n) for n in (16,32,48,64)]
group = struct.pack('<HHH',0,1,len(imgs))
for i,(side,img) in enumerate(zip((16,32,48,64),imgs),1):
    group += struct.pack('<BBBBHHIH',side,side,0,0,1,32,len(img),i)
resources = {3:{i+1:img for i,img in enumerate(imgs)},14:{1:group},24:{1:manifest}}
class ResourceDirectory:
    def __init__(self): self.buf=bytearray(); self.leaves=[]
    def reserve(self, size):
        at=len(self.buf); self.buf.extend(b'\0'*size); return at
    def write_directory(self, items):
        at=self.reserve(16+8*len(items))
        struct.pack_into('<IIHHHH',self.buf,at,0,0,0,0,0,len(items))
        for i,(ident,value) in enumerate(sorted(items.items())):
            if isinstance(value,dict):
                target=self.write_directory(value)|0x80000000
            else:
                target=self.reserve(16); self.leaves.append((target,value))
            struct.pack_into('<II',self.buf,at+16+8*i,ident,target)
        return at
rd=ResourceDirectory()
rd.write_directory({t:{i:{1033:data} for i,data in items.items()} for t,items in resources.items()})
for descriptor,data in rd.leaves:
    rd.reserve((-len(rd.buf))%4)
    offset=len(rd.buf);rd.buf.extend(data)
    struct.pack_into('<IIII',rd.buf,descriptor,4096+resource_start+offset,len(data),0,0)
rsrc=bytes(rd.buf)
code += rsrc
segments = [(b'.text',0,sym['data_start'],0x60000020),
            (b'.data',sym['data_start'],sym['imports'],0xc0000040),
            (b'.idata',sym['imports'],resource_start,0xc0000040),
            (b'.rsrc',resource_start,len(code),0x40000040)]
dos = bytearray(128)
dos[:2] = b'MZ'
struct.pack_into('<I',dos,0x3c,len(dos))
fh = struct.pack('<4sHHIIIHH',b'PE\0\0',0x8664,len(segments),0,0,0,240,0x23)
export = [0]*32
export[2:4]=[4096+sym['imports'],40]
export[4:6]=[4096+resource_start,len(rsrc)]
export[24:26]=[4096+sym['iat'],sym['iat_end']-sym['iat']]
opt = struct.pack('<HBBIIIIIQIIHHHHHHIIIIHHQQQQII',
    0x20b,1,0,pad(segments[0][2],512),sum(pad(e-s,512) for _,s,e,_ in segments[1:]),0,
    4096,4096,0x140000000,4096,512,6,0,0,0,6,0,0,pad(4096+len(code),4096),
    1024,0,2,0x0100,1048576,4096,1048576,4096,0,16) + struct.pack('<32I',*export)
assert len(opt)==240
table, payload = b'',b''
for name,start,end,flags in segments:
    n=end-start
    size=pad(n,512)
    table+=struct.pack('<8sIIIIIIHHI',name,n,4096+start,size,1024+len(payload),0,0,0,0,flags)
    payload+=code[start:end].ljust(size,b'\0')
header=dos+fh+opt+table
assert len(header)<=1024
Path('RotacaoDNS-Bandeja.exe').write_bytes(header.ljust(1024,b'\0')+payload)
