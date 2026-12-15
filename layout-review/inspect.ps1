Add-Type -AssemblyName System.IO.Compression.FileSystem
$z=[IO.Compression.ZipFile]::OpenRead((Resolve-Path ../IronGrind-Final-Pages.docx))
function Read-Part($entry){$s=[IO.StreamReader]::new($entry.Open());[xml]$doc=$s.ReadToEnd();$s.Close();return $doc}
$d=Read-Part $z.GetEntry('word/document.xml')
foreach($e in $z.Entries){if($e.Name -match '^(header|footer).*xml$'){$h=Read-Part $e; "$($e.Name) $($h.InnerText) $($h.GetElementsByTagName('w:drawing').Count) drawings"}}
foreach($s in $d.GetElementsByTagName('w:sectPr')){$s.InnerXml -replace ' xmlns:[^=]+="[^"]+"',''}
$i=0
foreach($g in $d.GetElementsByTagName('w:drawing')){$i++;$a=$g.FirstChild;"$i $($a.LocalName) $([math]::Round($a.extent.cx/914400,3)) x $([math]::Round($a.extent.cy/914400,3)) crop=$($g.GetElementsByTagName('a:srcRect').OuterXml) $($a.docPr.name)"}
