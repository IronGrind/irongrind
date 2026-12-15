import zipfile,io,sys,re,os
from lxml import etree as E
from PIL import Image
z=zipfile.ZipFile('../IronGrind-Final-Pages.docx')
d=E.fromstring(z.read('word/document.xml'))
ns=d.nsmap;ns.update(a="http://schemas.openxmlformats.org/drawingml/2006/main")
def q(s):a,b=s.split(':');return '{'+ns[a]+'}'+b
def xp(p,s):return p.xpath(s,namespaces=ns)
def txt(p):return ''.join(xp(p,'.//w:t/text()'))
body=d.find(q('w:body'))
rel={i.get('Id'):i.get('Target') for i in E.fromstring(z.read('word/_rels/document.xml.rels'))}
gs=xp(d,'//w:drawing')
if __name__=='__main__':
 for i,g in enumerate(gs,1):
  p=xp(g,'ancestor::w:p')[0]
  b=xp(g,'.//a:blip/@r:embed')
  print(i,body.index(p) if p.getparent()==body else 'nested',Image.open(io.BytesIO(z.read('word/'+rel[b[0]]))).size if b else '-',txt(p)[:25])
 for i,p in enumerate(body):
  if 'Figure' in txt(p) or (i>300 and xp(p,'.//w:drawing')):print(i,txt(p)[:55])
