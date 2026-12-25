import bpy, math, sys, numpy as np, mathutils
from mathutils import Vector, noise as mn
from mathutils.bvhtree import BVHTree
argv=sys.argv[sys.argv.index('--')+1:] if '--' in sys.argv else sys.argv[1:]
KIND,OUT,FRAMES,RES,SAMPLES=argv[0],argv[1],argv[2],int(argv[3]),int(argv[4])
COL={'wine':((0.165,0.004,0.040),(0.42,0.02,0.13)),'blue':((0.010,0.030,0.115),(0.03,0.09,0.28))}[KIND]
bpy.ops.wm.read_factory_settings(use_empty=True)
sc=bpy.context.scene
def mesh(name,V,F,uv=None,smooth=True):
    me=bpy.data.meshes.new(name); me.from_pydata([tuple(v) for v in V],[],F); 
    if uv is not None:
        l=me.uv_layers.new(name='UVMap')
        for poly in me.polygons:
            for li in poly.loop_indices: l.data[li].uv=uv[me.loops[li].vertex_index]
    if smooth: me.polygons.foreach_set('use_smooth',[True]*len(me.polygons))
    ob=bpy.data.objects.new(name,me); sc.collection.objects.link(ob); return ob
def grid(nu,nv,close=False):
    F=[]
    for j in range(nv-1):
        for i in range(nu if close else nu-1):
            a=j*nu+i; b=j*nu+(i+1)%nu; F.append((a,b,b+nu,a+nu))
    return F
# ---- the stand's body (front = -y)
R=[(0.80,.182,.140,0),(0.90,.178,.132,.004),(1.00,.142,.108,.002),(1.07,.122,.094,0),(1.15,.130,.099,-.002),(1.24,.146,.108,-.004),(1.31,.152,.108,-.002),(1.37,.160,.098,.002),(1.415,.165,.080,.006),(1.445,.140,.064,.008),(1.465,.095,.055,.008),(1.485,.060,.052,.006),(1.52,.052,.050,.004),(1.58,.050,.049,.002)]
RA=np.array(R)
def ring(z):
    zs=RA[:,0]; 
    def c(k):  # smooth interpolation
        i=int(np.clip(np.searchsorted(zs,z)-1,0,len(zs)-2)); t=np.clip((z-zs[i])/(zs[i+1]-zs[i]),0,1)
        def sl(q): 
            q=int(np.clip(q,1,len(zs)-2)); return (RA[q+1,k]-RA[q-1,k])/(zs[q+1]-zs[q-1])
        h=zs[i+1]-zs[i]; a,b=RA[i,k],RA[i+1,k]; m0,m1=sl(i)*h,sl(i+1)*h
        return (2*t**3-3*t**2+1)*a+(t**3-2*t**2+t)*m0+(-2*t**3+3*t**2)*b+(t**3-t**2)*m1
    return c(1),c(2),c(3)
def body(th,z,off=0):
    a,b,y=ring(z); x=(a+off)*math.cos(th); yy=y+(b+off)*math.sin(th)
    if math.sin(th)<0:
        for sx in(-.066,.066): yy-=.036*math.exp(-((x-sx)**2)/(2*.036**2)-((z-1.265)**2)/(2*.042**2))
    return Vector((x,yy,z))
nu,nv=(128,120) if FRAMES!='export' else (72,60); V=[body(2*math.pi*i/nu,.80+(1.58-.80)*j/(nv-1)) for j in range(nv) for i in range(nu)]
B=mesh('body',V,grid(nu,nv,True)); 
top=[len(V)-nu+i for i in range(nu)]
bm_v=V; bvh=BVHTree.FromPolygons([tuple(v) for v in V],grid(nu,nv,True))
cap=mesh('cap',[Vector((r*math.cos(t),.002+r*math.sin(t),z)) for z,r in((1.58,.053),(1.592,.055),(1.604,.050),(1.612,.030),(1.62,.016),(1.64,.018),(1.655,.012),(1.66,.0005)) for t in np.linspace(0,2*math.pi,64,endpoint=False)],grid(64,8,True))
# ---- blouse: a shell with a round neck and short sleeves
V=[];nb=90 if FRAMES!='export' else 40
for j in range(nb):
    for i in range(nu):
        th=2*math.pi*i/nu; s=math.sin(th); front=max(0,-s); back=max(0,s)
        topz=1.462-.105*front**6-.10*back**6; z=1.118+(topz-1.135)*j/(nb-1); V.append(body(th,z,.004))
BL=mesh('blouse',V,grid(nu,nb,True))
def sleeve(sx):
    V=[];n=48;m=16
    for j in range(m):
        t=j/(m-1); c=Vector((sx*(.128+.105*t),.006,1.392-.085*t)); ax=Vector((sx*.78,0,-.62)).normalized(); e1=Vector((0,1,0)); e2=ax.cross(e1)
        r=.060-.006*t+.0015*math.sin(9*t)
        for i in range(n):
            q=2*math.pi*i/n; V.append(c+e1*r*math.cos(q)*.92+e2*r*1.08*math.sin(q))
    return mesh('sleeve',V,grid(n,m,True))
SL=[sleeve(1),sleeve(-1)]
# ---- the lower drape with front pleats
PC=-math.pi/2+.10   # pleats a little to the side of the middle
nu2,nv2=(1400,150) if FRAMES!='export' else (620,64)
def wrap(a): return (a+math.pi)%(2*math.pi)-math.pi
def drape(th,t):  # t 0 at the hem .. 1 at the waist
    z=.012+(1.075-.012)*t
    if z>=.86: a,b,y=ring(max(z,.80)); a+=.010;b+=.010
    else:
        k=(z-.012)/(.86-.012); a0,b0,y0=ring(.86); e=(1-k)**1.15
        a=a0+.010+e*(.268-a0); b=b0+.010+e*(.232-b0); y=y0
    d=wrap(th-PC); low=(1-t)
    wpl=.30+.10*low                                  # pleats: a fan, wider at the floor
    win=1/(1+math.exp((abs(d)-wpl)/.035))
    ph=d/wpl*3.5; saw=(ph%1.0); shape=(saw/.80 if saw<.80 else (1-saw)/.20)   # knife pleats
    shape=shape*shape*(3-2*shape)
    r=win*(shape-.35)*(.010+.026*low**.8)
    # loose folds elsewhere, running from the left hip to the floor
    q=th*1.0+.55*low
    r+=(1-win)*low**1.3*(.012*math.sin(7*q+.6)+.008*math.sin(12*q+1.9)+.005*math.sin(19*q+.3))
    r+=.004*mn.noise(Vector((math.cos(th)*3,math.sin(th)*3,z*4)))*(.3+low)
    if z<.10: r+=.004*math.sin(10*q)*(1-z/.10)
    return Vector(((a+r)*math.cos(th),y+(b+r)*math.sin(th),z))
V=[];UV=[]
mid=[drape(2*math.pi*i/nu2+PC+math.pi,.35) for i in range(nu2+1)]
arc=[0]
for i in range(nu2): arc.append(arc[-1]+(mid[i+1]-mid[i]).length)
for j in range(nv2):
    t=j/(nv2-1)
    for i in range(nu2+1): V.append(drape(2*math.pi*i/nu2+PC+math.pi,t)); UV.append((arc[i]/.60,t*.93))
SK=mesh('skirt',V,grid(nu2+1,nv2),UV)
# ---- the pallu: waist -> across -> over the left shoulder -> down the back
def cr(P,s):
    P=[Vector(p) for p in P]; n=len(P)-1; x=min(max(s,0),1)*n; i=min(int(x),n-1); t=x-i
    p0=P[max(i-1,0)];p1=P[i];p2=P[i+1];p3=P[min(i+2,n)]
    return .5*((2*p1)+(p2-p0)*t+(2*p0-5*p1+4*p2-p3)*t*t+(3*p1-p0-3*p2+p3)*t**3)
UP=[(-.115,.085,1.115),(-.150,.000,1.155),(-.115,-.115,1.225),(-.020,-.165,1.335),(.055,-.085,1.445),(.072,.004,1.478),(.075,.085,1.430),(.062,.135,1.28),(.050,.175,1.00),(.035,.205,.72),(.030,.215,.47)]
LO=[(-.150,.090,.960),(-.190,.000,.965),(-.150,-.140,.965),(.030,-.175,1.075),(.150,-.110,1.340),(.160,.006,1.425),(.158,.080,1.385),(.165,.130,1.25),(.185,.170,1.00),(.205,.200,.72),(.215,.212,.44)]
ns,nw=(260,150) if FRAMES!='export' else (120,120); V=[];UV=[]
cen=[(cr(UP,j/(ns-1))+cr(LO,j/(ns-1)))/2 for j in range(ns)]
L=[0]
for j in range(1,ns): L.append(L[-1]+(cen[j]-cen[j-1]).length)
for j in range(ns):
    s=j/(ns-1); u=cr(UP,s); l=cr(LO,s); tan=(cen[min(j+1,ns-1)]-cen[max(j-1,0)]).normalized()
    acr=(u-l).normalized(); nor=acr.cross(tan).normalized()
    c=cen[j]; loc,n0,_,_=bvh.find_nearest(c)
    if nor.dot(n0)<0: nor=-nor
    gather=1/(1+math.exp(-(s-.30)/.05)); amp=.0025+.0125*gather; hang=max(0,(s-.62)/.38); amp+=.010*hang
    for i in range(nw):
        w=i/(nw-1); f=w*6.0+.10*math.sin(5*s+1)*hang; saw=f%1; sh=saw/.72 if saw<.72 else (1-saw)/.28; sh=sh*sh*(3-2*sh)
        p=l+(u-l)*w
        near,nn,_,dist=bvh.find_nearest(p)
        base=near+nn*.012 if hang<=0 else p
        if hang<=0 and (p-near).dot(nn)>.012: base=p
        soft=.004*mn.noise(Vector((s*9,w*2.2,3)))+.012*hang*math.sin(3.1*s*4+w*2.0)
        p=base+nor*(amp*sh+soft)
        V.append(p); UV.append((L[j]/.60+.37,w*.98+.01))
PA=mesh('pallu',V,grid(nw,ns),[(a,b) for a,b in UV])
# keep it clear of body, blouse and skirt
def clear(ob,trees,gap):
    for v in ob.data.vertices:
        for T in trees:
            q,n,_,d=T.find_nearest(v.co)
            if q is not None and (v.co-q).dot(n)<gap and d<.09: v.co=q+n*gap
def tree(ob): return BVHTree.FromPolygons([tuple(v.co) for v in ob.data.vertices],[tuple(p.vertices) for p in ob.data.polygons])
def outward(ob):
    import bmesh
    b=bmesh.new(); b.from_mesh(ob.data); c=0
    for f in b.faces: c+=f.normal.dot(f.calc_center_median()-Vector((0,0,f.calc_center_median().z)))
    if c<0: bmesh.ops.reverse_faces(b,faces=b.faces)
    b.to_mesh(ob.data); b.free()
for o in (B,BL,SK): outward(o)
clear(PA,[tree(B),tree(BL),tree(SK)],.007)
sm=PA.modifiers.new('s','SMOOTH'); sm.factor=.5; sm.iterations=5
for o in (SK,PA):
    so=o.modifiers.new('t','SOLIDIFY'); so.thickness=.0012; so.offset=0
# tassels on the pallu's end
T=[]
end=[V[(ns-1)*nw+int(i*(nw-1)/21)] for i in range(22)]
tv=[];tf=[]
for k,e in enumerate(end):
    n=20; prof=[(0,.0008),(.010,.0012),(.013,.0052),(.018,.0056),(.022,.0034),(.030,.0060),(.050,.0082),(.062,.0088)]
    b0=len(tv); sway=Vector((.004*math.sin(k*2.1),.004*math.cos(k*1.7),0))
    for h,r in prof:
        for i in range(n):
            q=2*math.pi*i/n; rr=r*(1+.16*(i%2)*(h>.022)); tv.append(e+sway*(h/.06)+Vector((rr*math.cos(q),rr*math.sin(q),-h)))
    for j in range(len(prof)-1):
        for i in range(n): tf.append((b0+j*n+i,b0+j*n+(i+1)%n,b0+(j+1)*n+(i+1)%n,b0+(j+1)*n+i))
TS=mesh('tassels',tv,tf)

if FRAMES=='export':
    import struct, json
    dg=bpy.context.evaluated_depsgraph_get()
    PA.modifiers.remove(PA.modifiers['t']); SK.modifiers.remove(SK.modifiers['t']); dg=bpy.context.evaluated_depsgraph_get()
    allV=[];allF=[]
    parts=[(SK,'cloth',nu2+1,nv2,0,1),(PA,'cloth2',nw,ns,0,1),(BL,'plain',nu,nb,1,1),(SL[0],'plain',48,16,1,1),(SL[1],'plain',48,16,1,1),(B,'form',nu,nv,1,1),(cap,'wood',64,8,1,1),(TS,'plain',20,8,1,22)]
    data=[]
    for o,*_ in parts:
        me=o.evaluated_get(dg).to_mesh(); vs=[v.co.copy() for v in me.vertices]; ns_=[v.normal.copy() for v in me.vertices]
        uv=np.zeros((len(vs),2))
        if me.uv_layers:
            l=me.uv_layers[0].data
            for p in me.polygons:
                for li in p.loop_indices: uv[me.loops[li].vertex_index]=l[li].uv
        off=len(allV); allV+=[tuple(v) for v in vs]; allF+=[tuple(i+off for i in p.vertices) for p in me.polygons]
        data.append((vs,ns_,uv))
    T0=BVHTree.FromPolygons(allV,allF)
    import random; random.seed(1)
    dirs=[]
    for i in range(48):
        z=1-2*(i+.5)/48; r=math.sqrt(1-z*z); a=i*2.39996; dirs.append(Vector((r*math.cos(a),r*math.sin(a),z)))
    head=[];blob=b''
    for (o,mat,gu,gv,cl,cnt),(vs,ns_,uv) in zip(parts,data):
        two=mat in('cloth','cloth2'); arr=np.zeros((len(vs),8),np.int16); nb_=np.zeros((len(vs),4),np.int8)
        for i,(v,n) in enumerate(zip(vs,ns_)):
            best=0
            for sg in ((1,-1) if two else (1,)):
                n1=n*sg; hit=0;tot=0
                for d in dirs:
                    c=d.dot(n1)
                    if c<=.05: continue
                    tot+=c; q=T0.ray_cast(v+n1*.004,d,.45)
                    if q[0] is not None: hit+=c*(1-q[3]/.45*.6)
                if d is not None and v.z<.25: hit+=0
                best=max(best,1-hit/tot)
            arr[i,:3]=[round(c*16000) for c in v]; arr[i,3]=round(best*32767)
            nb_[i,:3]=[round(c*127) for c in n]; arr[i,6:8]=[round(c*2048) for c in uv[i]]
        arr[:,4:6]=nb_.view(np.int16).reshape(-1,2)
        head.append(dict(mat=mat,nu=gu,nv=gv,close=cl,count=cnt,verts=len(vs),off=len(blob))); blob+=arr.tobytes()
        assert len(vs)==gu*gv*cnt,(mat,len(vs),gu*gv*cnt)
    h=json.dumps(head).encode(); h+=b' '*((-len(h)-4)%16)
    open('saree-drape-v1.bin','wb').write(struct.pack('<I',len(h))+h+blob); print('MESH',len(blob)); sys.exit()
# ---- cloth
def cloth(name,print_=True):
    m=bpy.data.materials.new(name); m.use_nodes=True; N=m.node_tree.nodes; K=m.node_tree.links; p=N['Principled BSDF']
    uv=N.new('ShaderNodeUVMap')
    def img(f):
        t=N.new('ShaderNodeTexImage'); t.image=bpy.data.images.load(f'//{f}' if False else f'/home/claude/saree/{f}'); t.image.colorspace_settings.name='Non-Color'; t.interpolation='Cubic'; K.new(uv.outputs[0],t.inputs[0]); return t
    lw=N.new('ShaderNodeLayerWeight'); lw.inputs[0].default_value=.42
    mix=N.new('ShaderNodeMix'); mix.data_type='RGBA'; mix.inputs[6].default_value=(*COL[0],1); mix.inputs[7].default_value=(*COL[1],1); K.new(lw.outputs['Facing'],mix.inputs[0])
    col=mix.outputs[2]
    if print_:
        wv=img('tile_weave.png'); g=img('tile_mask.png')
        mul=N.new('ShaderNodeMix'); mul.data_type='RGBA'; mul.blend_type='OVERLAY'; mul.inputs[0].default_value=.55; K.new(col,mul.inputs[6]); K.new(wv.outputs[0],mul.inputs[7])
        go=N.new('ShaderNodeMix'); go.data_type='RGBA'; go.inputs[7].default_value=(.86,.64,.30,1); K.new(g.outputs[0],go.inputs[0]); K.new(mul.outputs[2],go.inputs[6]); K.new(go.outputs[2],p.inputs['Base Color'])
        K.new(g.outputs[0],p.inputs['Metallic'])
        ro=N.new('ShaderNodeMapRange'); ro.inputs[3].default_value=.36; ro.inputs[4].default_value=.30; K.new(g.outputs[0],ro.inputs[0]); K.new(ro.outputs[0],p.inputs['Roughness'])
        bu=N.new('ShaderNodeBump'); bu.inputs['Strength'].default_value=.10; bu.inputs['Distance'].default_value=.001; K.new(wv.outputs[0],bu.inputs['Height']); K.new(bu.outputs[0],p.inputs['Normal'])
    else: K.new(col,p.inputs['Base Color']); p.inputs['Roughness'].default_value=.42
    p.inputs['Sheen Weight'].default_value=.25; p.inputs['Sheen Tint'].default_value=(*[min(1,c*2.2) for c in COL[1]],1); p.inputs['Specular IOR Level'].default_value=.55
    return m
def flat(name,c,rough,metal=0):
    m=bpy.data.materials.new(name); m.use_nodes=True; p=m.node_tree.nodes['Principled BSDF']; p.inputs['Base Color'].default_value=(*c,1); p.inputs['Roughness'].default_value=rough; p.inputs['Metallic'].default_value=metal; return m
S=cloth('saree'); P=cloth('plain',False)
for o in (SK,PA): o.data.materials.append(S)
for o in (BL,*SL,TS): o.data.materials.append(P)
B.data.materials.append(flat('form',(.72,.60,.47),.75)); cap.data.materials.append(flat('wood',(.16,.07,.03),.35))
turn=bpy.data.objects.new('turn',None); sc.collection.objects.link(turn)
for o in (B,cap,BL,*SL,SK,PA,TS): o.parent=turn
# ---- room and light
FL=mesh('floor',[Vector(p) for p in((-6,-4,0),(6,-4,0),(6,2.2,0),(-6,2.2,0))],[(0,1,2,3)],smooth=False)
n=24; V=[]; 
prof=[(-4,0),(1.4,0)]+[(1.4+1.0*math.sin(a),1.0-1.0*math.cos(a)) for a in np.linspace(.05,math.pi/2,n)]+[(2.4,6)]
V=[Vector((x,y,z)) for y,z in prof for x in(-7,7)]; bpy.data.objects.remove(FL); FL=mesh('back',V,[(2*i,2*i+1,2*i+3,2*i+2) for i in range(len(prof)-1)])
FL.data.materials.append(flat('wall',(.86,.79,.68),.95))
def area(loc,size,power,col,aim=(0,0,.9)):
    l=bpy.data.lights.new('a','AREA'); l.energy=power; l.size=size; l.color=col; o=bpy.data.objects.new('a',l); o.location=loc; o.rotation_euler=(Vector(aim)-Vector(loc)).to_track_quat('-Z','Y').to_euler(); sc.collection.objects.link(o)
area((-2.2,-2.6,2.6),1.6,150,(1,.95,.88)); area((2.6,-1.8,1.7),1.2,55,(.93,.96,1)); area((1.2,1.9,2.6),.8,70,(1,.93,.82)); area((0,-3.2,.5),1.5,22,(1,.97,.93))
w=bpy.data.worlds.new('w'); sc.world=w; w.use_nodes=True; w.node_tree.nodes['Background'].inputs[0].default_value=(1,.96,.90,1); w.node_tree.nodes['Background'].inputs[1].default_value=.42
cam=bpy.data.cameras.new('c'); cam.lens=70; co=bpy.data.objects.new('c',cam); co.location=(0,-5.0,1.12); co.rotation_euler=(Vector((0,0,.815))-Vector(co.location)).to_track_quat('-Z','Y').to_euler(); sc.collection.objects.link(co); sc.camera=co
sc.render.engine='CYCLES'; c=sc.cycles; c.samples=SAMPLES; c.use_denoising=True; c.denoiser='OPENIMAGEDENOISE'; c.max_bounces=5; c.use_adaptive_sampling=True; c.adaptive_threshold=.03
sc.render.resolution_x=RES*3//4; sc.render.resolution_y=RES*4//3*3//4 if False else RES; sc.render.use_persistent_data=True
sc.view_settings.view_transform='AgX'; sc.view_settings.look='AgX - Medium High Contrast' if 'AgX - Medium High Contrast' in [i.name for i in type(sc.view_settings).bl_rna.properties['look'].enum_items] else 'None'
sc.render.image_settings.file_format='PNG'
total=36
for f in ([int(x) for x in FRAMES.split(',')] if FRAMES!='all' else range(total)):
    turn.rotation_euler=(0,0,2*math.pi*f/total); sc.render.filepath=f'{OUT}/{KIND}_{f:02d}.png'; bpy.ops.render.render(write_still=True)
