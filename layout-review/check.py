from base import *
import pymupdf as f
pdf=f.open('IronGrind-Final-Pages_fixed.pdf')
print(len(pdf))
for j,p in enumerate(pdf):
 for im in p.get_image_info():
  x,y,r,b=im['bbox']
  if x<107.8 or y<71.8 or r>540.2 or b>720.2: print('overflow',j+1,im['bbox'])
 a=Image.open(f'after/{j+1}.png').convert('L').point(lambda x:255 if x<180 else 0).getbbox()
 if a and (a[1]<45 or a[3]>1143):print('edge',j+1,a)
for l in (pdf[4].get_text()+pdf[5].get_text()).splitlines():
 m=re.search(r'(.+?)\s*\.{3,}\s*(\d+)',l)
 if not m:continue
 k,n=m.groups();n=int(n)
 if k=='INTRODUCTION':main=True
 if 'main' not in globals():continue
 hit=[j-7 for j in range(max(8,n+5),min(len(pdf),n+10)) if k.lower() in pdf[j].get_text().lower().split('\n')]
 print(k,n,hit)

