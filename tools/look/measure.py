#!/usr/bin/env python3
"""look study numbers. usage: measure.py <dir> [light]. For each view: pixels of the raw (unlit texture) pass are
classed by colour inside each unit (skin, cloth ...); the variant's colour on the same pixels is compared with the
concept's. dE76 in Lab on medians; also chroma, hue, lit/shade split and the share of clipped pixels."""
import sys,glob,os,numpy as np
from PIL import Image
D=sys.argv[1]; L=sys.argv[2] if len(sys.argv)>2 else "noon"
def lab(a):
    a=a.astype(float)/255; a=np.where(a<=.04045,a/12.92,((a+.055)/1.055)**2.4)
    x=np.matmul(a,np.array([[.4124,.2126,.0193],[.3576,.7152,.1192],[.1805,.0722,.9505]]))/np.array([.95047,1,1.08883])
    f=np.where(x>.008856,np.cbrt(x),7.787*x+16/116)
    return np.stack([116*f[...,1]-16,500*(f[...,0]-f[...,1]),200*(f[...,1]-f[...,2])],-1)
def load(n): return np.asarray(Image.open(f"{D}/{n}.png").convert("RGB"))
# the concept images: TF_CHAR_BUILD, else tools/character_pipeline/build of this tree (readable.py execs this file up to the B line)
B=os.path.expanduser(os.environ.get("TF_CHAR_BUILD") or os.path.join(os.path.dirname(os.path.abspath(__file__)),"..","character_pipeline","build"))
def concept(path):
    a=np.asarray(Image.open(path).convert("RGB")); l=lab(a)
    bg=lab(np.median(a[:8].reshape(-1,3),0)[None])[0]
    m=np.linalg.norm(l-bg,axis=-1)>12
    return l[m]
def classes(l,unit):
    L_,a,b=l[...,0],l[...,1],l[...,2]; C=np.hypot(a,b); h=np.degrees(np.arctan2(b,a))
    skin=(L_>48)&(C>18)&(h>20)&(h<72)&(a>8)
    if unit=="marine": return {"skin":skin,"navy":(b<-6)&(L_<45)}
    return {"skin":skin&(h<62),"dark cloth":(L_<42)&(C>5)&(h>20)&(h<85)}
con={"marine":concept(B+"/marine/marine_apose_prep.png"),"smuggler":concept(B+"/smuggler/smuggler_apose_prep.png")}
fish=[f for f in glob.glob(B+"/fish_cart/*concept_prep.png")]
con["prop"]=concept(fish[0])
key={"marine":(255,0,0),"smuggler":(0,255,0),"prop":(0,0,255)}
views=[os.path.basename(f)[len(L)+1:-7] for f in sorted(glob.glob(f"{D}/{L}_*_id.png"))]
for v in views:
    idp=load(f"{L}_{v}_id").astype(int); raw=lab(load(f"{L}_{v}_raw"))
    names=sorted(os.path.basename(f)[len(L)+len(v)+2:-4] for f in glob.glob(f"{D}/{L}_{v}_*.png"))
    names=[n for n in names if n not in("id","raw")]; names.sort(key=lambda n:(n!="base",n))
    if v.endswith("far"): continue
    print(f"== {L} {v}")
    masks={}
    for u,k in key.items():
        um=(np.abs(idp-np.array(k)).sum(-1)<30)
        if u=="prop": masks[u,"all"]=um; continue
        for c,m in classes(raw,u).items(): masks[u,c]=m&um
    ref={}
    for (u,c),m in masks.items():
        ref[u,c]=np.median(con[u] if c=="all" else con[u][classes(con[u],u)[c]],0)
    hdr=[k for k in masks]
    print("  concept   "+" | ".join(f"{u[:2]} {c}: L{ref[u,c][0]:.0f} C{np.hypot(*ref[u,c][1:]):.0f}" for u,c in hdr))
    print("  px        "+" | ".join(str(int(masks[k].sum())) for k in hdr))
    for n in ["RAW"]+names:
        im=raw if n=="RAW" else lab(load(f"{L}_{v}_{n}")); row=[]
        for k in hdr:
            p=im[masks[k]]
            if len(p)<50: row.append("-"); continue
            md=np.median(p,0); d=np.linalg.norm(md-ref[k]); dh=(np.degrees(np.arctan2(md[2],md[1])-np.arctan2(ref[k][2],ref[k][1]))+180)%360-180
            row.append(f"L{md[0]:3.0f} C{np.hypot(*md[1:]):3.0f} dh{dh:+4.0f} dE{d:3.0f}")
        print(f"  {n:10s}"+" | ".join(row))
