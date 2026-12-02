
import sys
from PIL import Image,ImageDraw
d,out,l,views,names=sys.argv[1:6]; V=names.split(","); box=tuple(map(int,(sys.argv[6] if len(sys.argv)>6 else "420,200,1180,1080").split(",")))
cw=int(sys.argv[7]) if len(sys.argv)>7 else 420; ch=int(cw*(box[3]-box[1])/(box[2]-box[0]))
vs=views.split(","); W=Image.new("RGB",(len(V)*cw,len(vs)*(ch+18)))
for r,v in enumerate(vs):
    for i,n in enumerate(V):
        im=Image.open(f"{d}/{l}_{v}_{n}.png").convert("RGB").crop(box).resize((cw,ch),Image.LANCZOS)
        W.paste(im,(i*cw,r*(ch+18)+18)); ImageDraw.Draw(W).text((i*cw+4,r*(ch+18)+3),f"{l} {v} {n}",fill="white")
W.save(out,quality=90)
