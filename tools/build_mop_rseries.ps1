param([string]$Src, [string]$Dst)
# Construye templates/mop_upgrade_rseries.docx a partir del MOP rSeries APROBADO
# (MOP-0063-ICBC-Upgrade_rSeries), sin tocar estilos, interlineado, colores ni tamaños:
# solo reemplaza los textos variables por los marcadores {{CAMPO}} del formulario.
# El reemplazo se hace dentro de los runs existentes (conserva el formato de cada run).
$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName System.IO.Compression.FileSystem
Copy-Item $Src $Dst -Force
$W = 'http://schemas.openxmlformats.org/wordprocessingml/2006/main'
$zip = [IO.Compression.ZipFile]::Open($Dst, 'Update')

function Load-Part($name) {
  $e = $zip.GetEntry($name); if (-not $e) { return $null }
  $sr = New-Object IO.StreamReader($e.Open()); $x = New-Object Xml.XmlDocument
  $x.PreserveWhitespace = $true; $x.LoadXml($sr.ReadToEnd()); $sr.Close(); return $x
}
function Save-Part($name, $x) {
  $zip.GetEntry($name).Delete()
  $ne = $zip.CreateEntry($name)
  $sw = New-Object IO.StreamWriter($ne.Open(), (New-Object Text.UTF8Encoding($false)))
  $x.Save($sw); $sw.Close()
}

$x = Load-Part 'word/document.xml'
$ns = New-Object Xml.XmlNamespaceManager($x.NameTable); $ns.AddNamespace('w', $W)

function TNodes($p) { @($p.SelectNodes('./w:r/w:t | ./w:hyperlink/w:r/w:t | ./w:ins/w:r/w:t | ./w:smartTag/w:r/w:t', $ns)) }
function PText($p) { (TNodes $p | ForEach-Object { $_.InnerText }) -join '' }
function Preserve($t) {
  if ($t.HasAttribute('xml:space')) { $t.SetAttribute('xml:space', 'preserve'); return }
  $a = $x.CreateAttribute('xml', 'space', 'http://www.w3.org/XML/1998/namespace'); $a.Value = 'preserve'
  [void]$t.Attributes.Append($a)
}

# Reemplaza $old por $new aunque esté repartido en varios runs; el texto nuevo queda en el
# run donde empieza la coincidencia (mismo formato que el original).
function Replace-InP($p, [string]$old, [string]$new) {
  $count = 0
  while ($true) {
    $ts = @(TNodes $p)
    $full = ($ts | ForEach-Object { $_.InnerText }) -join ''
    $idx = $full.IndexOf($old); if ($idx -lt 0) { break }
    $end = $idx + $old.Length; $pos = 0; $placed = $false
    foreach ($t in $ts) {
      $s = $pos; $e = $pos + $t.InnerText.Length; $pos = $e
      if ($e -le $idx -or $s -ge $end) { continue }
      $txt = $t.InnerText
      $a = [Math]::Max($idx, $s) - $s; $b = [Math]::Min($end, $e) - $s
      if (-not $placed) { $t.InnerText = $txt.Substring(0, $a) + $new + $txt.Substring($b); $placed = $true }
      else { $t.InnerText = $txt.Substring(0, $a) + $txt.Substring($b) }
      Preserve $t
    }
    $count++; if ($count -gt 20) { break }
    if ($new.Contains($old)) { break }
  }
  return $count
}
# Reemplaza TODO el texto del párrafo conservando el formato del primer run con texto
function Set-PText($p, [string]$new) {
  $ts = @(TNodes $p)
  $ts[0].InnerText = $new; Preserve $ts[0]
  for ($i = 1; $i -lt $ts.Count; $i++) { $ts[$i].InnerText = '' }
}

$paras = @($x.SelectNodes('//w:p', $ns))
$whole = [ordered]@{
  'El propósito de este MOP es actualizar los equipos rSeries 5900 de la versión 1.8.0 a la versión 1.8.4-HR2' = '{{PROPOSITO}}'
  'Las actividades serán realizadas en los equipos rSeries 5900 de forma remota.' = '{{UBICACION}}'
  'A-SKY-BIGIP-INT' = '{{EQUIPOS_LISTA}}'
  '30/SEPTIEMBRE/2026' = '{{VENTANA_FECHA}} – Duración estimada: {{VENTANA_DURACION}}'
}
$inline = [ordered]@{
  'Banco ICBC'                         = '{{CLIENTE}}'
  'Caso 0063: Upgrade F5'              = 'Caso: {{CASO}}'
  'Upgrade rSeries 5900'               = '{{ACTIVIDAD}}'
  '30/SEPTIEMBRE/2026'                 = '{{FECHA}}'
  'al equipo A-SKY-BIGIP-INT'          = 'a los equipos'
  'en la instancia del equipoA-SKY-BIGIP-INT' = 'en los equipos rSeries'
  'en la instancia del equipo A-SKY-BIGIP-INT' = 'en los equipos rSeries'
  '(1.8.0 en este caso)'               = '({{VERSION_ACTUAL}})'
  '1.8.4-HR2'                          = '{{VERSION}}'
  'tmsh show sys config verify'        = 'tmsh load sys config verify'
}
$log = @{}
foreach ($p in $paras) {
  $t = (PText $p).Trim()
  if (-not $t) { continue }
  if ($whole.Contains($t)) { Set-PText $p $whole[$t]; $log[$t] = 1 + [int]$log[$t]; continue }
  foreach ($k in $inline.Keys) {
    $n = Replace-InP $p $k $inline[$k]
    if ($n) { $log[$k] = $n + [int]$log[$k] }
  }
}

# Flechas: en el original son la letra "à" con fuente Wingdings (se ve como flecha en Word).
# El servidor Debian no tiene Wingdings y LibreOffice muestra "à". Se reemplaza por la
# flecha Unicode equivalente (→) y el run hereda la fuente del párrafo (Arial), igual que el texto vecino.
$arrows = 0
foreach ($r in @($x.SelectNodes('//w:r[w:rPr/w:rFonts[@w:ascii="Wingdings" or @w:hAnsi="Wingdings"]]', $ns))) {
  $t = $r.SelectSingleNode('w:t', $ns)
  if (-not $t -or $t.InnerText -notmatch '^[à\s]+$') { continue }
  $t.InnerText = $t.InnerText.Replace('à', [string][char]0x2192); Preserve $t
  $rf = $r.SelectSingleNode('w:rPr/w:rFonts', $ns)
  foreach ($a in 'ascii', 'hAnsi', 'cs', 'eastAsia', 'char') { if ($rf.GetAttribute($a, $W) -eq 'Wingdings') { [void]$rf.RemoveAttribute($a, $W) } }
  [void]$rf.RemoveAttribute('char', $W)
  if ($rf.Attributes.Count -eq 0) { [void]$rf.ParentNode.RemoveChild($rf) }
  $arrows++
}
# Símbolos insertados con w:sym (Wingdings F0E0 = flecha)
foreach ($s in @($x.SelectNodes('//w:sym[@w:font="Wingdings"]', $ns))) {
  $t = $x.CreateElement('w', 't', $W); $t.InnerText = [string][char]0x2192
  [void]$s.ParentNode.ReplaceChild($t, $s); $arrows++
}
# Unificar tamaño: en el original quedaron algunos runs de viñetas sin tamaño (salen a 12 pt
# en vez de 11 pt como el resto de la lista). Se les asigna 11 pt (sz=22).
foreach ($r in @($x.SelectNodes('//w:body/w:p[w:pPr/w:pStyle/@w:val="ListParagraph"]//w:r[w:t]', $ns))) {
  $rPr = $r.SelectSingleNode('w:rPr', $ns)
  if (-not $rPr) { $rPr = $x.CreateElement('w', 'rPr', $W); [void]$r.PrependChild($rPr) }
  if ($rPr.SelectSingleNode('w:sz', $ns)) { continue }
  $after = $rPr.SelectSingleNode('w:highlight|w:u|w:effect|w:bdr|w:shd|w:fitText|w:vertAlign|w:rtl|w:cs|w:em|w:lang|w:eastAsianLayout|w:specVanish|w:oMath', $ns)
  foreach ($tag in 'sz', 'szCs') {
    $n = $x.CreateElement('w', $tag, $W); [void]$n.SetAttribute('val', $W, '22')
    if ($after) { [void]$rPr.InsertBefore($n, $after) } else { [void]$rPr.AppendChild($n) }
  }
}

# Subtítulos de Validación ("Para el chassis:", "Para los equipos Tenant:"): en el original
# quedaron con estilo Título 3 (Calibri Light). Se pasan al mismo estilo que los demás
# subtítulos (Título 2: Arial 12, mayúsculas, mismo color e interlineado).
$ref = @($x.SelectNodes('//w:body/w:p[w:pPr/w:pStyle/@w:val="Heading2"]', $ns)) | Where-Object { (PText $_).Trim() -eq 'VALIDACIÓN' } | Select-Object -First 1
$refRPr = $ref.SelectSingleNode('w:r[w:t]/w:rPr', $ns)
foreach ($p in @($x.SelectNodes('//w:body/w:p[w:pPr/w:pStyle/@w:val="Heading3"]', $ns))) {
  $txt = (PText $p).Trim(); if (-not $txt) { continue }
  # Copia exacta del formato del subtítulo "VALIDACIÓN" (párrafo y texto)
  [void]$p.ReplaceChild($ref.SelectSingleNode('w:pPr', $ns).CloneNode($true), $p.SelectSingleNode('w:pPr', $ns))
  foreach ($r in @($p.SelectNodes('./w:r', $ns))) {
    $old = $r.SelectSingleNode('w:rPr', $ns); $new = $refRPr.CloneNode($true)
    if ($old) { [void]$r.ReplaceChild($new, $old) } else { [void]$r.PrependChild($new) }
  }
  foreach ($t in TNodes $p) { $t.InnerText = $t.InnerText.ToUpper() }
  "Subtítulo unificado: $txt"
}

Save-Part 'word/document.xml' $x
"Flechas Wingdings convertidas a Unicode: $arrows"

# El motor (ElementTree) descarta las declaraciones xmlns que no se usan; si mc:Ignorable
# nombra un prefijo no declarado, Word marca el archivo como dañado. Se dejan en
# mc:Ignorable solo los prefijos realmente usados en cada parte procesada.
foreach ($name in @('word/document.xml') + (1..4 | % { "word/header$_.xml" }) + (1..3 | % { "word/footer$_.xml" })) {
  $e = $zip.GetEntry($name); if (-not $e) { continue }
  $sr = New-Object IO.StreamReader($e.Open()); $s = $sr.ReadToEnd(); $sr.Close()
  $m = [regex]::Match($s, 'mc:Ignorable="([^"]*)"')
  if (-not $m.Success) { continue }
  $used = $m.Groups[1].Value.Split(' ', [StringSplitOptions]::RemoveEmptyEntries) | Where-Object { $s -match "<$_`:|\s$_`:[A-Za-z]+=" }
  $s = $s.Remove($m.Index, $m.Length).Insert($m.Index, 'mc:Ignorable="' + ($used -join ' ') + '"')
  $e.Delete(); $ne = $zip.CreateEntry($name)
  $sw = New-Object IO.StreamWriter($ne.Open(), (New-Object Text.UTF8Encoding($false))); $sw.Write($s); $sw.Close()
}
$zip.Dispose()
$log.GetEnumerator() | Sort-Object Name | ForEach-Object { "{0,3}  {1}" -f $_.Value, $_.Name }
"OK -> $Dst"
