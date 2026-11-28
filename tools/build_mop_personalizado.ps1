param([string]$Src, [string]$Dst)
# Construye templates/mop_personalizado.docx a partir del MOP HA, manteniendo
# portada, disclaimer, encabezados, pies y estilos; reemplaza el contenido variable.
$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName System.IO.Compression.FileSystem
Copy-Item $Src $Dst -Force
$W = 'http://schemas.openxmlformats.org/wordprocessingml/2006/main'

$zip = [IO.Compression.ZipFile]::Open($Dst, 'Update')
$entry = $zip.GetEntry('word/document.xml')
$sr = New-Object IO.StreamReader($entry.Open())
$x = New-Object Xml.XmlDocument
$x.PreserveWhitespace = $true
$x.LoadXml($sr.ReadToEnd()); $sr.Close()
$ns = New-Object Xml.XmlNamespaceManager($x.NameTable); $ns.AddNamespace('w', $W)

$body = $x.SelectSingleNode('//w:body', $ns)
$kids = @($body.ChildNodes)          # índice 0-based; P(n) = $kids[n-1]
function P($n) { return $kids[$n - 1] }

function Set-PText($p, $segments) {
  $runs = @($p.SelectNodes('w:r', $ns))
  $boldSample = $runs | Where-Object { $_.SelectSingleNode('w:rPr/w:b', $ns) -and $_.SelectSingleNode('w:t', $ns) } | Select-Object -First 1
  $normSample = $runs | Where-Object { -not $_.SelectSingleNode('w:rPr/w:b', $ns) -and $_.SelectSingleNode('w:t', $ns) } | Select-Object -First 1
  if (-not $normSample) { $normSample = $runs | Where-Object { $_.SelectSingleNode('w:t', $ns) } | Select-Object -First 1 }
  if (-not $boldSample) { $boldSample = $normSample }
  # quitar runs y elementos intermedios (bookmarks, proofErr) salvo pPr
  foreach ($c in @($p.ChildNodes)) { if ($c.LocalName -ne 'pPr') { [void]$p.RemoveChild($c) } }
  foreach ($seg in $segments) {
    $sample = if ($seg[1]) { $boldSample } else { $normSample }
    if ($sample) { $r = $sample.CloneNode($true) } else { $r = $x.CreateElement('w', 'r', $W) }
    foreach ($c in @($r.ChildNodes)) { if ($c.LocalName -ne 'rPr') { [void]$r.RemoveChild($c) } }
    $t = $x.CreateElement('w', 't', $W)
    $sp = $x.CreateAttribute('xml', 'space', 'http://www.w3.org/XML/1998/namespace'); $sp.Value = 'preserve'
    [void]$t.Attributes.Append($sp)
    $t.InnerText = $seg[0]
    [void]$r.AppendChild($t)
    [void]$p.AppendChild($r)
  }
}

# --- Permisos editables
Set-PText (P 20) @(,@('{{PERMISOS_LISTA}}', $false))
# --- Planificación previa: 1 viñeta clonable
(P 23).SelectNodes('.//w:t', $ns) | ForEach-Object { $_.InnerText = $_.InnerText.TrimEnd() }
Set-PText (P 25) @(,@('{{PLANIFICACION_LISTA}}', $false))
# --- Procedimiento
Set-PText (P 41) @(@('[[IF:PROC_NOTA]]Nota:', $true), @(' {{PROC_NOTA}}', $false))
Set-PText (P 44) @(,@('PASO A PASO', $false))
Set-PText (P 46) @(,@('[[IF:PASOS_INTRO]]{{PASOS_INTRO}}', $false))
Set-PText (P 47) @(,@('{{PASOS_LISTA}}', $false))
Set-PText (P 61) @(,@('[[IF:PASOS_CIERRE]]{{PASOS_CIERRE}}', $false))
# --- Acciones posteriores (opcional)
Set-PText (P 67) @(,@('[[IF:POST_TEXTO]]ACCIONES POSTERIORES', $false))
Set-PText (P 68) @(,@('[[IF:POST_TEXTO]]', $false))
Set-PText (P 69) @(,@('[[IF:POST_TEXTO]]{{POST_TEXTO}}', $false))
# --- Validación: texto opcional + paso a paso
$valIntro = (P 84).CloneNode($true)
Set-PText $valIntro @(,@('[[IF:VALIDACION_TEXTO]]{{VALIDACION_TEXTO}}', $false))
[void]$body.InsertBefore($valIntro, (P 75))
Set-PText (P 75) @(,@('[[IF:VALIDACION_LISTA]]{{VALIDACION_LISTA}}', $false))
# --- Rollback
Set-PText (P 84) @(,@('[[IF:ROLLBACK_TEXTO]]{{ROLLBACK_TEXTO}}', $false))
Set-PText (P 85) @(,@('[[IF:ROLLBACK_LISTA]]{{ROLLBACK_LISTA}}', $false))
Set-PText (P 86) @(@('[[IF:ROLLBACK_NOTA]]Nota:', $true), @(' {{ROLLBACK_NOTA}}', $false))

# --- Eliminar contenido específico de upgrade
$remove = @(24) + (26..39) + @(42, 43) + (48..59) + (62..66) + (70..73) + (76..81) + @(83)
foreach ($n in $remove) { [void]$body.RemoveChild((P $n)) }

function Set-Size11($rPr) {
  foreach ($tag in 'sz', 'szCs') {
    $n = $rPr.SelectSingleNode("w:$tag", $ns)
    if (-not $n) {
      $n = $x.CreateElement('w', $tag, $W)
      # respetar el orden del esquema: sz/szCs van antes de highlight/u/effect/.../lang
      $after = $rPr.SelectSingleNode('w:highlight|w:u|w:effect|w:bdr|w:shd|w:fitText|w:vertAlign|w:rtl|w:cs|w:em|w:lang|w:eastAsianLayout|w:specVanish|w:oMath', $ns)
      if ($tag -eq 'szCs') { $after = $rPr.SelectSingleNode('w:sz', $ns).NextSibling }
      if ($after) { [void]$rPr.InsertBefore($n, $after) } else { [void]$rPr.AppendChild($n) }
    }
    $a = $x.CreateAttribute('w', 'val', $W); $a.Value = '22'
    [void]$n.Attributes.SetNamedItem($a)
  }
}

# --- Todo contenido rellenable del cuerpo (desde DISCLAIMER, sin portada) en tamaño 11
$started = $false
foreach ($p in @($body.SelectNodes('w:p', $ns))) {
  $txt = (($p.SelectNodes('.//w:t', $ns) | ForEach-Object { $_.InnerText }) -join '')
  if ($txt -eq 'DISCLAIMER') { $started = $true }
  if (-not $started -or $txt -notmatch '\{\{') { continue }
  foreach ($r in @($p.SelectNodes('w:r', $ns))) {
    $rPr = $r.SelectSingleNode('w:rPr', $ns)
    if (-not $rPr) { $rPr = $x.CreateElement('w', 'rPr', $W); [void]$r.PrependChild($rPr) }
    Set-Size11 $rPr
  }
  $ppr = $p.SelectSingleNode('w:pPr/w:rPr', $ns)
  if ($ppr) { Set-Size11 $ppr }
}

# --- Tabla de contenidos
$toc = @($x.SelectSingleNode('//w:body/w:sdt', $ns).SelectNodes('.//w:p', $ns))
function TocText($p) { (($p.SelectNodes('.//w:t', $ns) | ForEach-Object { $_.InnerText }) -join '') }
foreach ($p in $toc) {
  $txt = TocText $p
  if ($txt -like 'REVISIÓN PREVIA*' -or $txt -like 'ROLLBACK DEL SOFTWARE*') { [void]$p.ParentNode.RemoveChild($p); continue }
  foreach ($t in $p.SelectNodes('.//w:t', $ns)) {
    $t.InnerText = $t.InnerText.Replace('PASO A PASO DEL UPGRADE', 'PASO A PASO').Replace('[[IF:SHOW_POST]]ACCIONES POST-UPGRADE', '[[IF:POST_TEXTO]]ACCIONES POSTERIORES')
  }
}

$entry.Delete()
$new = $zip.CreateEntry('word/document.xml')
$sw = New-Object IO.StreamWriter($new.Open(), (New-Object Text.UTF8Encoding($false)))
$x.Save($sw); $sw.Close()
$zip.Dispose()
"OK -> $Dst"
