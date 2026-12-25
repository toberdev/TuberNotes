"""Paths for the icons: parse SVG path data to lines and cubics, move them, print them."""
import re, math
def arc(x1,y1,rx,ry,phi,fa,fs,x2,y2):
    if rx==0 or ry==0 or (x1==x2 and y1==y2): return [('L',[(x2,y2)])]
    p=math.radians(phi); c,s=math.cos(p),math.sin(p)
    dx,dy=(x1-x2)/2,(y1-y2)/2; xp,yp=c*dx+s*dy,-s*dx+c*dy
    rx,ry=abs(rx),abs(ry); l=xp*xp/rx/rx+yp*yp/ry/ry
    if l>1: rx*=math.sqrt(l); ry*=math.sqrt(l)
    q=max(0,(rx*rx*ry*ry-rx*rx*yp*yp-ry*ry*xp*xp)/(rx*rx*yp*yp+ry*ry*xp*xp)); q=math.sqrt(q)*(-1 if fa==fs else 1)
    cxp,cyp=q*rx*yp/ry,-q*ry*xp/rx; cx,cy=c*cxp-s*cyp+(x1+x2)/2,s*cxp+c*cyp+(y1+y2)/2
    t1=math.atan2((yp-cyp)/ry,(xp-cxp)/rx); t2=math.atan2((-yp-cyp)/ry,(-xp-cxp)/rx); d=t2-t1
    if fs and d<0: d+=2*math.pi
    if not fs and d>0: d-=2*math.pi
    n=max(1,math.ceil(abs(d)/(math.pi/2)-1e-9)); out=[]; h=d/n; k=4/3*math.tan(h/4)
    pt=lambda u,v:(cx+c*rx*u-s*ry*v,cy+s*rx*u+c*ry*v)
    for i in range(n):
        a=t1+i*h; b=a+h
        out.append(('C',[pt(math.cos(a)-k*math.sin(a),math.sin(a)+k*math.cos(a)),pt(math.cos(b)+k*math.sin(b),math.sin(b)-k*math.cos(b)),pt(math.cos(b),math.sin(b))]))
    return out
def parse(d):
    tk=re.findall(r'[A-Za-z]|-?(?:\d+\.\d*|\.\d+|\d+)(?:e-?\d+)?',d); i=0; x=y=sx=sy=0; out=[]; cmd=None; last=None
    def num():
        nonlocal i; v=float(tk[i]); i+=1; return v
    while i<len(tk):
        if tk[i].isalpha(): cmd=tk[i]; i+=1
        r=cmd.islower(); u=cmd.upper(); ox,oy=(x,y) if r else (0,0)
        if u=='M': x,y=ox+num(),oy+num(); sx,sy=x,y; out.append(('M',[(x,y)])); cmd='l' if r else 'L'
        elif u=='L': x,y=ox+num(),oy+num(); out.append(('L',[(x,y)]))
        elif u=='H': x=ox+num(); out.append(('L',[(x,y)]))
        elif u=='V': y=oy+num(); out.append(('L',[(x,y)]))
        elif u=='C': p=[(ox+num(),oy+num()) for _ in range(3)]; out.append(('C',p)); x,y=p[2]; last=p[1]
        elif u=='S':
            f=(2*x-last[0],2*y-last[1]) if out and out[-1][0]=='C' else (x,y)
            p=[f]+[(ox+num(),oy+num()) for _ in range(2)]; out.append(('C',p)); x,y=p[2]; last=p[1]
        elif u=='A':
            rx,ry,ph,fa,fs=num(),num(),num(),num(),num(); nx,ny=ox+num(),oy+num()
            a=arc(x,y,rx,ry,ph,int(fa),int(fs),nx,ny); out+=a; x,y=nx,ny; last=a[-1][1][-2] if a[-1][0]=='C' else None
        elif u=='Z': out.append(('Z',[])); x,y=sx,sy
    return out
def show(p): return ''.join(c+' '.join(f'{a:.2f} {b:.2f}' for a,b in q) for c,q in p)
def tf(d,m):
    a,b,c,e,f,g=m; return show([(k,[(a*x+c*y+f,b*x+e*y+g) for x,y in q]) for k,q in parse(d)])
def rot(d,deg,cx=12,cy=12):
    """local coordinates round the origin, turned and put at the centre"""
    t=math.radians(deg); return tf(d,(math.cos(t),math.sin(t),-math.sin(t),math.cos(t),cx,cy))
def flip(d): return tf(d,(-1,0,0,1,24,0))
def circ(cx,cy,r): return f'M{cx-r} {cy}A{r} {r} 0 1 1 {cx+r} {cy}A{r} {r} 0 1 1 {cx-r} {cy}Z'
def rr(x,y,w,h,r): return f'M{x+r} {y}H{x+w-r}A{r} {r} 0 0 1 {x+w} {y+r}V{y+h-r}A{r} {r} 0 0 1 {x+w-r} {y+h}H{x+r}A{r} {r} 0 0 1 {x} {y+h-r}V{y+r}A{r} {r} 0 0 1 {x+r} {y}Z'
def roundpoly(pts,r):
    n=len(pts); s=''
    for i in range(n):
        (ax,ay),(bx,by),(cx,cy)=pts[i-1],pts[i],pts[(i+1)%n]; R=r[i] if isinstance(r,list) else r
        la,lc=math.hypot(ax-bx,ay-by),math.hypot(cx-bx,cy-by); k=min(R,la/2,lc/2)
        p=(bx+(ax-bx)*k/la,by+(ay-by)*k/la); q=(bx+(cx-bx)*k/lc,by+(cy-by)*k/lc); m=.62
        s+=f"{'M' if i==0 else 'L'}{p[0]} {p[1]}C{p[0]+(bx-p[0])*m} {p[1]+(by-p[1])*m} {q[0]+(bx-q[0])*m} {q[1]+(by-q[1])*m} {q[0]} {q[1]}"
    return s+'Z'
def star(cx,cy,R,r,n=5,round_=1.2,inner=.5,turn=-90):
    pts=[];rs=[]
    for i in range(2*n):
        a=math.radians(turn+180*i/n); k=R if i%2==0 else r; pts.append((cx+k*math.cos(a),cy+k*math.sin(a))); rs.append(round_ if i%2==0 else inner)
    return roundpoly(pts,rs)
def gear(cx,cy,R,r,n=8,top=.42,bot=.62,rd=.9):
    pts=[]
    for i in range(n):
        a=2*math.pi*i/n-math.pi/2; h=math.pi/n
        for k,o in ((r,-h*bot),(R,-h*top),(R,h*top),(r,h*bot)): pts.append((cx+k*math.cos(a+o),cy+k*math.sin(a+o)))
    return roundpoly(pts,rd)
def spark(cx,cy,R,w=.16):
    """four points with hollow sides"""
    k=R*w; return f'M{cx} {cy-R}C{cx+k*.6} {cy-k*2.2} {cx+k*2.2} {cy-k*.6} {cx+R} {cy}C{cx+k*2.2} {cy+k*.6} {cx+k*.6} {cy+k*2.2} {cx} {cy+R}C{cx-k*.6} {cy+k*2.2} {cx-k*2.2} {cy+k*.6} {cx-R} {cy}C{cx-k*2.2} {cy-k*.6} {cx-k*.6} {cy-k*2.2} {cx} {cy-R}Z'
