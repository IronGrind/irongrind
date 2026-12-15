from base import *
for i in [2,61,62,87,288,315,318,319,495,499,718]:
 p=body[i];print(i,txt(p)[:70].encode('ascii','replace'),[(E.QName(n).localname,list(n.attrib.values())) for n in p[0] if n.tag!=q('w:rPr')])
for g in gs[:8]:print(xp(g,'.//wp:anchor/@behindDoc'),xp(g,'.//wp:positionH/wp:posOffset/text()'))
for i,s in enumerate(xp(d,'//w:sectPr')):print(i+1,xp(s,'w:pgMar/@w:header'),xp(s,'w:pgNumType/@w:start'))

