from base import *
for i,p in enumerate(body):
 if 314<=i<450 or 490<=i<=725:
  if txt(p) or xp(p,'.//w:br|.//w:sectPr|.//w:drawing'): print(i,txt(p)[:27].encode('ascii','replace').decode(),[n.get(q('w:type')) for n in xp(p,'.//w:br')],len(xp(p,'.//w:sectPr')))
import pymupdf
