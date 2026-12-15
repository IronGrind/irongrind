from base import *
for i in [495,499,61,318,719]:
 print(re.sub(r'<w:drawing>.*?</w:drawing>| xmlns:[^=]+="[^"]+"','',E.tostring(body[i],encoding='unicode'))[:600])
for i in [9,14,15]:print(E.tostring(gs[i-1][0].find(q('wp:extent')),encoding='unicode').split(' cx=')[-1][-70:])
