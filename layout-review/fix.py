from base import *
P=list(body)
for m in xp(d,'//w:pgMar'):m.set(q('w:header'),'720')
def add(p,t,**kw):
 n=E.SubElement(p,q('w:'+t))
 for k,v in kw.items():n.set(q('w:'+k),str(v))
 return n
def fmt(p,page=False,keep=True,space=0):
 old=p.find(q('w:pPr'))
 if old is not None:p.remove(old)
 a=E.Element(q('w:pPr'));p.insert(0,a)
 if keep:add(a,'keepNext')
 add(a,'keepLines')
 if page:add(a,'pageBreakBefore')
 add(a,'spacing',before=space,after=80,line=240,lineRule='auto')
 add(a,'ind',left=0,right=0,firstLine=0)
 add(a,'jc',val='center')
def blank(i):
 p=P[i]
 if not txt(p) and not xp(p,'.//w:sectPr|.//w:drawing|.//w:bookmarkStart|.//w:bookmarkEnd|.//w:fldChar') and p.getparent() is not None:body.remove(p)
for i in range(3,16):blank(i)
for i in [66,67,68,92,686]:blank(i)
for i in range(495,718):
 if i not in [711,717]:blank(i)
for i in [364,365]:blank(i)
for i,g in enumerate(gs,1):
 if i in (7,8):continue
 p=xp(g,'ancestor::w:p')[0];idx=P.index(p)
 a=g[0];a.tag=q('wp:inline');a.attrib.clear();a.attrib.update(dict(distL="0",distR="0",distT="0",distB="0"))
 for n in list(a):
  if E.QName(n).localname not in ('extent','docPr','cNvGraphicFramePr','graphic'):a.remove(n)
 for n in xp(a,'.//a:srcRect'):n.getparent().remove(n)
 for n in xp(a,'.//a:graphicFrameLocks|.//a:picLocks'):n.set('noChangeAspect','1')
 b=xp(g,'.//a:blip/@r:embed')[0]
 w,h=Image.open(io.BytesIO(z.read('word/'+rel[b]))).size
 width=min({1:4.31,2:.52,3:.52,4:.52,5:.52,6:.52,9:5.15,15:2.94,16:2.94}.get(i,5.98), (6.15 if 14<=i<=28 else 7.55)*w/h)
 for n in xp(a,'wp:extent|.//a:xfrm/a:ext'):
  n.set('cx',str(round(width*914400)));n.set('cy',str(round(width*h/w*914400)))
 if i in [9,10,11,13,29]:
  p=E.Element(q('w:p'))
  if i==29:P[idx].addprevious(p)
  else:P[idx].addnext(p)
 if i in [2,3,4]:p=P[61]
 if i==4:
  r=E.Element(q('w:r'));p.insert(1,r)
 else:r=add(p,'r')
 if i==3:g.getparent().remove(g);continue
 r.append(g)
 fmt(p,14<=i<=30,i!=1,550 if i==1 else 0)
for i in [496,520,524,548,552,556,560,586,612,633,638,664,684,708,718,720]:fmt(P[i],False,False)

old=E.fromstring(z.read('word/document.xml'))
assert xp(d,'//w:t/text()')==xp(old,'//w:t/text()')
for path in ['//w:tbl','//w:pgNumType','//w:instrText']:
 assert [E.tostring(n) for n in xp(d,path)]==[E.tostring(n) for n in xp(old,path)]
with zipfile.ZipFile('../IronGrind-Final-Pages_fixed.docx','w',8) as out:
 for k in z.namelist():out.writestr(k,E.tostring(d,encoding='UTF-8',xml_declaration=True,standalone=True) if k=='word/document.xml' else z.read(k))


