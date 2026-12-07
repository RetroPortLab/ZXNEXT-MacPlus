# Vivado-like check: read build.tcl's read_verilog calls in order, one compilation unit, slang strict.
import re,sys,glob,os
import pyslang
root=sys.argv[1]; rtl=root+'/rtl'
tcl=open(root+'/vivado/build.tcl').read()
files=[]
for m in re.finditer(r'^read_verilog\s+(-sv\s+)?(\[list\s+(.*?)\]|\[glob\s+(\S+)\])', tcl, re.S|re.M):
    body=m.group(3) or ''
    if m.group(4):
        files += sorted(glob.glob(m.group(4).replace('$root',root).replace('$rtl',rtl)), key=str.lower)
    else:
        files += [f.replace('$root',root).replace('$rtl',rtl) for f in body.replace('\\\n',' ').split()]
for f in files: assert os.path.exists(f),f
inc=re.search(r'-include_dirs \[list (.*?)\]',tcl).group(1).replace('$rtl',rtl).replace('$root',root).split()
top=re.search(r'synth_design -top (\S+)',tcl).group(1)
args=['slang','--single-unit','--top',top,'--std','1800-2017','--error-limit','2000','--ignore-unknown-modules' if '--unk' in sys.argv else '']+['-I'+i for i in inc]+sys.argv[2:]+files
args=[a for a in args if a and a!='--unk']
d=pyslang.driver.Driver(); d.addStandardArgs()
ok=d.parseCommandLine(' '.join(args), pyslang.driver.CommandLineOptions())
assert ok and d.processOptions() and d.parseAllSources()
comp=d.createCompilation()
d.reportCompilation(comp,False)
nerr=sum(1 for x in comp.getAllDiagnostics() if x.isError())
print('files:',len(files),'top:',top,'errors:',nerr)

# ---- Vivado-specific extras
# 1) `default_nettype must not leak from one file into the next (Vivado reads all files as one unit)
state='wire'; leaks=[]
for f in files:
    if state!='wire': leaks.append((f,state))
    for m in re.finditer(r'^\s*`default_nettype\s+(\w+)', re.sub(r'//.*','',open(f,errors='replace').read()), re.M): state=m.group(1)
for f,s in leaks: print('NETTYPE LEAK: %s starts with `default_nettype %s'%(f,s))
# 2) top ports vs XDC: each port needs PACKAGE_PIN and IOSTANDARD
xdc=open(root+'/vivado/nextmacplus_ks3.xdc').read()
xdc=re.sub(r'#.*','',xdc)
topi=[i for i in comp.getRoot().topInstances if i.name==top][0]
ports=[]
for p in topi.body.portList:
    t=p.type; w=t.bitWidth if hasattr(t,'bitWidth') else 1
    rng=t.fixedRange if t.isPackedArray else None
    if rng is not None: ports += ['%s[%d]'%(p.name,i) for i in range(min(rng.left,rng.right),max(rng.left,rng.right)+1)]
    else: ports.append(p.name)
import fnmatch

def gp_lists(txt):
    out=[]
    for m in re.finditer(r'\[get_ports\s+(\{([^}]*)\}|(\S+?))\]',txt):
        out.append((m.start(), (m.group(2) if m.group(2) is not None else m.group(3)).split()))
    return out
def match(pat,p):
    if '*' in pat or '?' in pat:
        return fnmatch.fnmatchcase(p.replace('[','<').replace(']','>'),pat.replace('[','<').replace(']','>'))
    return p==pat
pin={};std={}
for line in xdc.split('\n'):
    m=re.match(r'\s*set_property\s+(-dict\s+\{([^}]*)\}|(\S+)\s+(\S+))\s+(.*)',line)
    if not m or 'get_ports' not in line: continue
    props=dict(zip(m.group(2).split()[::2],m.group(2).split()[1::2])) if m.group(2) else {m.group(3):m.group(4)}
    for _,pats in gp_lists(m.group(5)):
        for pat in pats:
            for p in ports:
                if match(pat,p):
                    if 'PACKAGE_PIN' in props: pin[p]=props['PACKAGE_PIN']
                    if 'IOSTANDARD' in props: std[p]=props['IOSTANDARD']
print('top ports (bits):',len(ports))
for p in ports:
    if (p not in pin or p not in std) and not p.startswith('hdmi_n_o'): print('XDC MISSING for port %s: pin=%s iostd=%s'%(p,pin.get(p),std.get(p)))
for _,pats in gp_lists(xdc):
    for pat in pats:
        if not any(match(pat,p) for p in ports): print('XDC names no port:',pat)
dup={}
for p,v in pin.items(): dup.setdefault(v,[]).append(p)
for v,ps in dup.items():
    if len(ps)>1: print('XDC pin %s used by %s'%(v,ps))
# hierarchical cells named in get_pins/get_cells
for m in re.finditer(r'\[get_(pins|cells)\s+(\{([^}]*)\}|(\S+?))\]',xdc):
    for pat in (m.group(3) if m.group(3) is not None else m.group(4)).split():
        path=pat.split('/')[:-1] if m.group(1)=='pins' else pat.split('/')
        inst=topi.body
        okp=True
        for seg in path:
            c=inst.find(seg); sub=[c] if c is not None and hasattr(c,'body') else []
            if not sub: okp=False; break
            inst=sub[0].body
        if not okp: print('XDC names missing cell:',pat)
# 3) $readmem files must be in the synthesis folder (build.tcl copies microrom/nanorom + fw_?.hex)
