import re,sys,subprocess,time
NL,RAMA,MUT=sys.argv[1],sys.argv[2],(sys.argv[3] if len(sys.argv)>3 else '')
s=open(NL).read(); cab=s[:s.index(' wire ')]; wires=re.findall(r'^\s*wire .*?;',s,re.M)
I=[(t,n.strip(),p) for t,n,p in re.findall(r"(sky130_\w+?_sc_hd__\w+)\s+(\\\S+ |\w+)\s*\((.*?)\);",s,re.S) if not re.search(r'diode|tap|decap|fill|antenna',t,re.I)]
if MUT=='votador':            # un votador de la rama A mira dos veces la misma copia
    k=next(i for i,(t,n,p) in enumerate(I) if 'maj3' in t and 'u_lane_a.u_local_vote.gen_bit[28]' in n)
    t,n,p=I[k]; a=re.search(r'\.B\s*\((.*?)\)\s*[,)]',p+')',re.S)[1]; p2=re.sub(r'\.C\s*\((.*?)\)(\s*,|\s*$)',lambda m:'.C('+a+')'+m[2],p,flags=re.S); assert p2!=p; I[k]=(t,n,p2)
lane=lambda n:(re.search(r'u_lane_([abc])\.',n) or [0,'m'])[1]
ff=[(n,re.search(r'\.Q\s*\(\s*(.*?)\s*\)\s*(?:,|$)',p,re.S)[1]) for t,n,p in I if '__df' in t]
key=lambda n:re.sub(r'^.*u_lane_[abc]\.','',n.lstrip('\\'))
ff.sort(key=lambda x:(lane(x[0]),key(x[0]))); N=len(ff)
def modulo(nom,rota):
    o=[]; k=0
    for t,n,p in I:
        if rota and lane(n)==rota:
            def f(m):
                nonlocal k; k+=1; o.append(f' assign {m[2]} = x[{k-1}];'); return f'.{m[1]}()'
            p=re.sub(r'\.(X|Y|Q|HI|LO)\s*\(\s*(.*?)\s*\)(?=\s*,|\s*$)',f,p,flags=re.S)
        o.append(f' {t} {n} ({p});')
    h=cab.replace('radlink_soc_v52_top',nom).replace('(clk,','(x, q, clk,',1)
    return h+f' input [{max(k,1)-1}:0] x;\n output [{N-1}:0] q;\n'+'\n'.join(wires)+'\n'+'\n'.join(o)+'\n'+'\n'.join(f' assign q[{i}] = {q} ;' for i,(_,q) in enumerate(ff))+'\nendmodule\n',k
m1,_=modulo('sano',None); m2,K=modulo('roto',RAMA)
pos={(lane(n),key(n)):i for i,(n,_) in enumerate(ff)}
base=[('r',i,i) for i,(n,_) in enumerate(ff) if lane(n)!=RAMA]          # roto == sano
for n,_ in ff:
    if lane(n)=='a':
        for l in 'bc': base.append(('s',pos['a',key(n)],pos[l,key(n)]))   # sano: las tres ramas iguales
def correr(c):
    global bist
    a='\n'.join(f'        {"asu"}_{i}: assert ({"qr" if t=="r" else "qs"}[{x}] == qs[{y}]);' for i,(t,x,y) in enumerate(c)); b='\n'.join(f'        assume ({"qr" if t=="r" else "qs"}[{x}] == qs[{y}]);' for t,x,y in c)
    open('t.v','w').write(m1+m2+f'''module t(input clk, rst_n, tx_en, spi_cs_n, spi_sck, spi_mosi, input [{K-1}:0] x);
 wire [{N-1}:0] qs, qr; wire [4:0] ys, yr; reg past=0; always @(posedge clk) past<=1;
 sano u_s(.x(1'b0),.q(qs),.clk(clk),.rst_n(rst_n),.tx_en(tx_en),.spi_cs_n(spi_cs_n),.spi_sck(spi_sck),.spi_mosi(spi_mosi),.tx_valid(ys[0]),.tx_c1(ys[1]),.tx_c2(ys[2]),.tx_busy(ys[3]),.mbu_detected(ys[4]));
 roto u_r(.x(x),.q(qr),.clk(clk),.rst_n(rst_n),.tx_en(tx_en),.spi_cs_n(spi_cs_n),.spi_sck(spi_sck),.spi_mosi(spi_mosi),.tx_valid(yr[0]),.tx_c1(yr[1]),.tx_c2(yr[2]),.tx_busy(yr[3]),.mbu_detected(yr[4]));
 always @(*) if(!past) begin
{b}
 end else begin
{a}
 end
 always @(*) begin {bist} end
 always @(*) salida: assert (ys == yr);
endmodule
''')
    open('t.ys','w').write('read_liberty -ignore_miss_func -ignore_miss_dir /opt/pdk/share/pdk/sky130A/libs.ref/sky130_fd_sc_hd/lib/sky130_fd_sc_hd__tt_025C_1v80.lib\nread_verilog -formal -sv t.v\nhierarchy -check -top t\nproc\nflatten\nclk2fflogic -nolower\n' .replace('clk2fflogic -nolower\n','')+'opt -full\nsetundef -anyseq\nasync2sync\ndffunmap\nopt_clean\nwrite_smt2 -wires t.smt2\n')
    r=subprocess.run(['yosys','-q','t.ys'],capture_output=True,text=True)
    if r.returncode: print(r.stdout[-1500:],r.stderr[-1500:]); raise SystemExit(1)
    r=subprocess.run(['yosys-smtbmc','-s','yices','--presat','-t','2','t.smt2'],capture_output=True,text=True,timeout=900)
    return r.stdout
NB='nobist' in sys.argv; bist='' if not NB else ' '.join(f"assume (qs[{pos['a','_5658_']}] == qs[{pos[l,'_5658_']}]);" for l in 'bc')
if NB and RAMA!='a': pass
c=base; print('celdas',len(I),'salidas de la rama rota',K,'FF',N,'candidatos',len(c),flush=True)
for v in range(40):
    t0=time.time(); o=correr(c); mal={int(x) for x in re.findall(r'asu_(\d+)',o)}; sal='Assert failed' in o and 'salida' in o
    print('vuelta',v,'caen',len(mal),'salida mal' if sal else '','PASSED' if 'PASSED' in o else '',round(time.time()-t0),'s',flush=True)
    if 'PASSED' in o: break
    if not mal: print(o[-900:]); break
    c=[x for i,x in enumerate(c) if i not in mal]
fuera=[x for x in base if x not in c]; print('descartados',len(fuera),[ff[x][0] for _,x,_ in fuera][:40])
