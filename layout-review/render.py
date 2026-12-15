from base import *
import pymupdf as f
from PIL import ImageDraw
mode=sys.argv[1]
pdf=f.open('IronGrind-Final-Pages'+('_fixed' if mode=='after' else '')+'.pdf')
os.makedirs(mode,exist_ok=True)
sheet=Image.new('RGB',(1100,145*((len(pdf)+9)//10)),'#aaa')
out=open(mode+'.txt','w',encoding='utf8')
for j,p in enumerate(pdf):
 pix=p.get_pixmap(matrix=f.Matrix(1.5,1.5))
 im=Image.frombytes('RGB',(pix.width,pix.height),pix.samples)
 im.save(f'{mode}/{j+1}.png',compress_level=1)
 im.thumbnail((108,140));sheet.paste(im,(110*(j%10),145*(j//10)))
 t=p.get_text();print('PAGE',j+1,t,file=out)
 box=[tuple(round(v) for v in a['bbox']) for a in p.get_image_info()]
 caps=re.findall(r'Figure\s+[\d.]+',t)
 if box or caps or not t.strip():print(j+1,box,caps,t[:9].strip().encode('ascii','replace'))
sheet.save(mode+'.jpg',quality=90)
