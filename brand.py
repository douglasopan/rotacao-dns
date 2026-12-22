"""Source artwork and deterministic PNG icons for Rotação DNS."""
import math
import struct
import zlib

def make_icon(side=64):
    def triangle(p,a,b,c):
        def cross(u,v): return (p[0]-u[0])*(v[1]-u[1])-(p[1]-u[1])*(v[0]-u[0])
        arr=[cross(a,b),cross(b,c),cross(c,a)]
        return min(arr)>=0 or max(arr)<=0
    def sample(x,y):
        edge=math.hypot(max(abs(x-32)-18,0),max(abs(y-32)-18,0))
        if edge>12: return (0,0,0,0)
        t=min(1, max(0, (x+y)/128))
        bg=(int(18+14*t),int(38+40*t),int(62+31*t),255)
        if edge>10.8 and y<34: bg=(77,133,157,255)
        r=math.hypot(x-32,y-32)
        a=math.degrees(math.atan2(y-32,x-32))%360
        if (14.8<r<19.6 and 208<a<331) or triangle((x,y),(45,15),(54,17),(51,28)):
            return (98,245,222,255)
        if (14.8<r<19.6 and 28<a<153) or triangle((x,y),(18,49),(9,48),(12,37)):
            return (139,187,255,255)
        for px,py,z in ((25,32,2.6),(32,32,2.6),(39,32,2.6)):
            if (px-x)**2+(py-y)**2<=z*z: return (235,251,255,255)
        return bg
    n=4
    raw=bytearray()
    for j in range(side):
        raw.append(0)
        for i in range(side):
            pixels=[sample(64*(i+(a+.5)/n)/side,64*(j+(b+.5)/n)/side) for a in range(n) for b in range(n)]
            opaque=[p for p in pixels if p[3]]
            if opaque:
                raw.extend([round(sum(p[c] for p in opaque)/len(opaque)) for c in range(3)])
                raw.append(round(255*len(opaque)/len(pixels)))
            else: raw.extend((0,0,0,0))
    def chunk(tag,data):
        return struct.pack('>I',len(data))+tag+data+struct.pack('>I',zlib.crc32(tag+data)&0xffffffff)
    return b'\x89PNG\r\n\x1a\n'+chunk(b'IHDR',struct.pack('>IIBBBBB',side,side,8,6,0,0,0))+chunk(b'IDAT',zlib.compress(raw,9))+chunk(b'IEND',b'')
