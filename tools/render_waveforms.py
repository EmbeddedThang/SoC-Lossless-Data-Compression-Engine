"""Render exact VCD transitions with Python's standard library (no GUI needed)."""
from pathlib import Path
from html import escape
ROOT = Path(__file__).resolve().parents[1]
SIGNALS = ['clk','rst_n','in_valid','in_ready','in_data','in_last',
           'out_valid','out_ready','out_data','out_last','busy']
for kind in ['encoder','decoder']:
    f=ROOT/'results'/f'tb_rle_{kind}.vcd'
    codes={}; widths={}; changes={}; scope=[]; t=0; body=False
    for line in f.read_text().splitlines():
        a=line.split()
        if not a: continue
        if not body:
            if a[0]=='$scope': scope.append(a[2])
            elif a[0]=='$upscope': scope.pop()
            elif a[0]=='$var' and len(scope)==1 and a[4] in SIGNALS:
                codes[a[3]]=a[4]; widths[a[4]]=int(a[2]); changes[a[4]]=[]
            elif a[0]=='$enddefinitions': body=True
        elif line.startswith('#'): t=int(line[1:])
        elif line.startswith('b'):
            val,code=a[0][1:],a[1]
            if code in codes: changes[codes[code]].append((t,val))
        elif line[0] in '01xz':
            val,code=line[0],line[1:]
            if code in codes: changes[codes[code]].append((t,val))
    stop=2000000 # VCD timescale is 1 ps; display first 2000 ns.
    x0=145; w=1080; row=48; h=100+len(SIGNALS)*row
    x=lambda time:x0+w*time/stop
    svg=[f'<svg xmlns="http://www.w3.org/2000/svg" width="1280" height="{h}" viewBox="0 0 1280 {h}">',
         '<rect width="100%" height="100%" fill="#101827"/>',
         '<g font-family="monospace" font-size="13" fill="#e5e7eb">',
         f'<text x="20" y="28" font-size="18">RLE {kind}: actual Icarus Verilog simulation (first 2000 ns)</text>']
    for tick in range(0,2001,200):
        xx=x(tick*1000)
        svg += [f'<path d="M{xx} 60 V{h-20}" stroke="#293548"/>',f'<text x="{xx}" y="52">{tick}</text>']
    for idx,name in enumerate(SIGNALS):
        y=80+idx*row
        svg.append(f'<text x="12" y="{y+14}">{name}</text>')
        events=changes[name]+[(stop,'x')]
        for z,((start,val),(end,_)) in enumerate(zip(events,events[1:])):
            if start>=stop: break
            end=min(end,stop); xa=x(start); xb=x(end)
            if widths[name]==1:
                yy=y+(0 if val=='1' else 22)
                svg.append(f'<path d="M{xa} {y} V{y+22} M{xa} {yy} H{xb}" stroke="#59d5a5" fill="none"/>')
            else:
                svg.append(f'<path d="M{xa} {y+11} l3 -11 H{max(xa+3,xb-3)} L{xb} {y+11} l-3 11 H{xa+3} Z" stroke="#60a5fa" fill="none"/>')
                label=f'{int(val,2):02X}' if set(val)<=set('01') else val
                if xb-xa>25: svg.append(f'<text x="{(xa+xb)/2}" y="{y+16}" text-anchor="middle">{escape(label)}</text>')
    svg+=['</g></svg>']
    (ROOT/'images'/f'waveform_{kind}.svg').write_text('\n'.join(svg))
