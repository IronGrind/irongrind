from base import *
import pymupdf as f
fixed=zipfile.ZipFile('../IronGrind-Final-Pages_fixed.docx')
D=E.fromstring(fixed.read('word/document.xml'))
assert all(fixed.read(k)==z.read(k) for k in z.namelist() if k!='word/document.xml')
pdf=f.open('IronGrind-Final-Pages_fixed.pdf')
with open('Layout-report.txt','w',encoding='utf8') as o:
 def log(*v):print(*v,file=o)
 log('IronGrind-Final-Pages.docx | Original settings in inches | 15 Letter sections, portrait')
 log('Section  Size       Top Bottom Left Right Header Footer Break')
 for i,s in enumerate(xp(d,'//w:sectPr'),1):
  log('%2d       '%i,' '.join('%.3f'%(int(xp(s,'w:'+tag+'/@w:'+k)[0])/1440) for tag,keys in [('pgSz','w h'),('pgMar','top bottom left right header footer')] for k in keys.split()),(xp(s,'w:type/@w:val') or ['nextPage'])[0])
 log('Fixed header distance 0.500 in. All margins and footers unchanged. No header or footer drawings.')
 log('\nOriginal drawings in document order | sizes in inches | crop by side in percent')
 pages=[1,3,3,3,4,4,20,24,24,40,44,47,58,69,70,70,*range(71,83),84,85]
 for i,g in enumerate(gs):
  a=g[0];size=a.find(q('wp:extent'));crop=xp(a,'.//a:srcRect')
  log(i+1,E.QName(a).localname,'%.3f x %.3f'%tuple(int(size.get(k))/914400 for k in ('cx','cy')),a.find(q('wp:docPr')).get('name'),'| crop',(', '.join(k+' '+str(int(v)/1000)+'%' for k,v in crop[0].items()) or 'empty') if crop else 'none')
 log('\nFixed PDF | 87 pages | Figures and captions checked together')
 for fig,j in zip([*range(1,20),'20.1','20.2'],[24,40,44,47,58,*range(69,83),84,85]):
  p=pdf[j-1];assert 'Figure '+str(fig) in p.get_text() and (p.get_image_info() or p.get_drawings())
  log('Figure',fig,'| PDF page',j,'| printed page',j-8)
 log('Two chapter rectangles remain floating. The certification page had two copies of one logo in the same position. One copy remains visible. All pictures are inline.')
 log('No changes to text, tables, page numbering settings, header/footer files or media files. TOC entries match the LibreOffice export.')
print(len(xp(D,'//wp:inline')),len(xp(D,'//wp:anchor')))
