import sys,os,glob,numpy as np
from PIL import Image,ImageFilter
D,L=sys.argv[1:3]; sys.argv=["x",D,L]
src=open(os.path.join(os.path.dirname(os.path.abspath(__file__)),"measure.py")).read().split("B=os.path")[0]; exec(src)
for v in ("sun_far","shade_far"):
    idp=load(f"{L}_{v}_id").astype(int); m=np.abs(idp-np.array((255,0,0))).sum(-1)<30; s=np.abs(idp-np.array((0,255,0))).sum(-1)<30
    dil=lambda a,n: np.asarray(Image.fromarray((a*255).astype("uint8")).filter(ImageFilter.MaxFilter(n)))>0
    for n in sorted(os.path.basename(f)[len(L)+len(v)+2:-4] for f in glob.glob(f"{D}/{L}_{v}_*.png")):
        if n in("id","raw"): continue
        im=lab(load(f"{L}_{v}_{n}")); o=[]
        for a,b in((m,s),(s,m)):
            ring=dil(a,25)&~dil(a,7)&~dil(b,7)
            A=im[a];R=im[ring]; o.append((np.linalg.norm(np.median(A,0)-np.median(R,0)),abs(np.median(A[:,0])-np.median(R[:,0]))))
        tm=np.linalg.norm(np.median(im[m],0)-np.median(im[s],0))
        print(f"{L} {v:9s} {n:6s} marine-vs-ground dE {o[0][0]:4.0f} dL {o[0][1]:4.0f} | smuggler-vs-ground dE {o[1][0]:4.0f} dL {o[1][1]:4.0f} | teams apart dE {tm:4.0f}")
