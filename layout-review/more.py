from base import *
for i in [*range(12,26),*range(58,69),*range(86,94),319,363,379,438,686,719,720]:
 p=body[i];print(i,txt(p)[:25].encode('ascii','replace'),[(E.QName(n).localname,list(n.attrib.values())) for n in p.findall("w:pPr/*",ns) if n.tag!=q('w:rPr')])
for g in gs[:6]:print(xp(g,'.//a:blip/@r:embed'),[E.QName(a).localname for a in g.iterancestors()])

