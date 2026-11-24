# ==============================================================================
# Servidor Local de Prueba para Windows (Sin requerir instalar Python ni Node)
# Expone la misma interfaz web y endpoints (/api/catalog, /api/generate, /api/download)
# y utiliza el motor XML .NET + Microsoft Word local para exportar a PDF.
# ==============================================================================
param(
    [int]$Port = 8080,
    [switch]$NoBrowser
)

$ErrorActionPreference = "Stop"
Add-Type -AssemblyName System.IO.Compression
Add-Type -AssemblyName System.IO.Compression.FileSystem
Add-Type -AssemblyName System.Web

$BaseDir = Split-Path -Parent $MyInvocation.MyCommand.Path
$StaticDir = Join-Path $BaseDir "static"
$TemplatesDir = Join-Path $BaseDir "templates"
$OutputDir = Join-Path $BaseDir "output"
$CatalogPath = Join-Path $BaseDir "catalog.json"

New-Item -ItemType Directory -Force -Path $OutputDir | Out-Null

function Invoke-DocxGeneration {
    param(
        [string]$TemplatePath,
        [string]$OutputDocxPath,
        [PSCustomObject]$Data
    )

    Copy-Item -Path $TemplatePath -Destination $OutputDocxPath -Force

    $zip = [System.IO.Compression.ZipFile]::Open($OutputDocxPath, [System.IO.Compression.ZipArchiveMode]::Update)
    try {
        $entry = $zip.GetEntry("word/document.xml")
        $reader = New-Object System.IO.StreamReader($entry.Open(), [System.Text.Encoding]::UTF8)
        $xmlContent = $reader.ReadToEnd()
        $reader.Close()

        $xml = New-Object System.Xml.XmlDocument
        $xml.PreserveWhitespace = $true
        $xml.LoadXml($xmlContent)

        $ns = New-Object System.Xml.XmlNamespaceManager($xml.NameTable)
        $ns.AddNamespace("w", "http://schemas.openxmlformats.org/wordprocessingml/2006/main")

        # 00. Párrafos condicionales: [[IF:CLAVE]] se conserva solo si la casilla está tildada; [[IFNOT:CLAVE]] lo contrario
        $condRe = '\[\[(IF|IFNOT):([A-Za-z0-9_]+)\]\]'
        foreach ($p in @($xml.SelectNodes("//w:p", $ns))) {
            $pText = $p.InnerText
            $conds = [regex]::Matches($pText, $condRe)
            if ($conds.Count -eq 0) { continue }
            $keep = $true
            foreach ($c in $conds) {
                $v = [string]$Data.($c.Groups[2].Value)
                $truthy = -not ([string]::IsNullOrWhiteSpace($v) -or $v.Trim().ToLower() -in @("0", "false", "no", "off"))
                if ($truthy -ne ($c.Groups[1].Value -eq "IF")) { $keep = $false }
            }
            if (-not $keep) { [void]$p.ParentNode.RemoveChild($p); continue }
            foreach ($tNode in $p.SelectNodes(".//w:t", $ns)) {
                if ($tNode.InnerText.Contains("[[")) { $tNode.InnerText = [regex]::Replace($tNode.InnerText, $condRe, "") }
            }
        }

        # 0. Expandir tablas (ej. CONTACTOS): clona la fila <w:tr> por cada registro
        foreach ($prop in $Data.PSObject.Properties) {
            $vals = @($prop.Value)
            if (-not ($prop.Value -is [System.Array]) -or $vals.Count -eq 0 -or -not ($vals[0] -is [PSCustomObject])) { continue }
            $prefix = "{{$($prop.Name)."
            foreach ($tr in @($xml.SelectNodes("//w:tr", $ns))) {
                if (-not $tr.InnerText.Contains($prefix)) { continue }
                $parent = $tr.ParentNode
                foreach ($row in $vals) {
                    $clone = $tr.CloneNode($true)
                    foreach ($tNode in $clone.SelectNodes(".//w:t", $ns)) {
                        $txt = $tNode.InnerText
                        foreach ($m in [regex]::Matches($txt, [regex]::Escape($prefix) + '([A-Za-z0-9_]+)\}\}')) {
                            $col = $m.Groups[1].Value
                            $v = [string]$row.$col
                            if ([string]::IsNullOrWhiteSpace($v)) { $v = "-" }
                            $txt = $txt.Replace($m.Value, $v.Trim())
                        }
                        $tNode.InnerText = $txt
                    }
                    [void]$parent.InsertBefore($clone, $tr)
                }
                [void]$parent.RemoveChild($tr)
            }
        }

        # 1. Expandir listas (ej. EQUIPOS_LISTA)
        foreach ($prop in $Data.PSObject.Properties) {
            if ($prop.Value -is [System.Array] -and -not (@($prop.Value)[0] -is [PSCustomObject])) {
                $marker = "{{$($prop.Name)}}"
                $allP = $xml.SelectNodes("//w:p", $ns)
                foreach ($p in $allP) {
                    if ($p.InnerText.Contains($marker)) {
                        $parent = $p.ParentNode
                        foreach ($item in $prop.Value) {
                            $itemText = [string]$item
                            if ([string]::IsNullOrWhiteSpace($itemText)) { continue }
                            $clone = $p.CloneNode($true)
                            foreach ($tNode in $clone.SelectNodes(".//w:t", $ns)) {
                                if ($tNode.InnerText.Contains($marker)) {
                                    $tNode.InnerText = $tNode.InnerText.Replace($marker, $itemText.Trim())
                                }
                            }
                            [void]$parent.InsertBefore($clone, $p)
                        }
                        [void]$parent.RemoveChild($p)
                    }
                }
            }
        }

        # 2. Reemplazar campos escalares (CLIENTE, CASO, ACTIVIDAD, FECHA, PROPOSITO, UBICACION)
        foreach ($prop in $Data.PSObject.Properties) {
            if (-not ($prop.Value -is [System.Array])) {
                $marker = "{{$($prop.Name)}}"
                $valStr = [string]$prop.Value
                foreach ($tNode in $xml.SelectNodes("//w:t", $ns)) {
                    if ($tNode.InnerText.Contains($marker)) {
                        $tNode.InnerText = $tNode.InnerText.Replace($marker, $valStr)
                    }
                }
            }
        }

        $entry.Delete()
        $newEntry = $zip.CreateEntry("word/document.xml")
        $utf8NoBom = New-Object System.Text.UTF8Encoding($false)
        $writer = New-Object System.IO.StreamWriter($newEntry.Open(), $utf8NoBom)
        $xml.Save($writer)
        $writer.Close()
    } finally {
        $zip.Dispose()
    }
}

function Convert-DocxToPdfWindows {
    param(
        [string]$DocxPath,
        [string]$PdfPath
    )
    $word = $null
    try {
        $word = New-Object -ComObject Word.Application
        $word.Visible = $false
        $word.DisplayAlerts = 0
        $doc = $word.Documents.Open($DocxPath, $false, $true)
        $doc.SaveAs([ref]$PdfPath, [ref]17) # 17 = wdFormatPDF
        $doc.Close([ref]$false)
        return (Test-Path $PdfPath)
    } catch {
        return $false
    } finally {
        if ($null -ne $word) {
            try { $word.Quit() } catch {}
            [void][System.Runtime.InteropServices.Marshal]::ReleaseComObject($word)
        }
    }
}

$listener = New-Object System.Net.HttpListener
$urlPrefix = "http://localhost:$Port/"
$listener.Prefixes.Add($urlPrefix)
$listener.Start()

Write-Host "============================================================" -ForegroundColor Cyan
Write-Host " Automatizador de Documentos Hynet (Modo Prueba Windows)" -ForegroundColor Green
Write-Host " Servidor escuchando en: $urlPrefix" -ForegroundColor Yellow
Write-Host " Presione Ctrl+C para detener el servidor." -ForegroundColor Gray
Write-Host "============================================================" -ForegroundColor Cyan

if (-not $NoBrowser) {
    Start-Process $urlPrefix
}

try {
    while ($listener.IsListening) {
        $context = $listener.GetContext()
        $req = $context.Request
        $res = $context.Response
        $path = $req.Url.AbsolutePath
        # Evitar que el navegador use versiones viejas del formulario o del catálogo
        $res.AddHeader("Cache-Control", "no-store, no-cache, must-revalidate")

        try {
            if ($path -eq "/api/catalog" -and $req.HttpMethod -eq "GET") {
                $bytes = [System.IO.File]::ReadAllBytes($CatalogPath)
                $res.ContentType = "application/json; charset=utf-8"
                $res.OutputStream.Write($bytes, 0, $bytes.Length)
            }
            elseif ($path -eq "/api/generate" -and $req.HttpMethod -eq "POST") {
                $sr = New-Object System.IO.StreamReader($req.InputStream, [System.Text.Encoding]::UTF8)
                $bodyJson = $sr.ReadToEnd()
                $sr.Close()

                $payload = $bodyJson | ConvertFrom-Json
                $catalog = Get-Content -Path $CatalogPath -Raw -Encoding UTF8 | ConvertFrom-Json
                $docDef = $catalog.documents | Where-Object { $_.id -eq $payload.doc_id } | Select-Object -First 1

                if ($null -eq $docDef) {
                    throw "Documento no encontrado en el catálogo."
                }

                $tplPath = Join-Path $TemplatesDir $docDef.template_file

                # Tablas: quitar filas sin datos; campos opcionales vacíos -> empty_value
                foreach ($f in $docDef.fields) {
                    $cur = $payload.data.($f.key)
                    if ($f.type -eq "table") {
                        $dataCols = @($f.columns | Where-Object { -not $_.label_col } | ForEach-Object { $_.key })
                        if ($dataCols.Count -eq 0) { $dataCols = @($f.columns | ForEach-Object { $_.key }) }
                        $kept = @(@($cur) | Where-Object { $r = $_; $null -ne $r -and @($dataCols | Where-Object { -not [string]::IsNullOrWhiteSpace([string]$r.$_) }).Count -gt 0 })
                        # Tablas numeradas (ej. pasos): "1. ", "2. ", ...
                        if ($f.numbered -and $kept.Count -gt 0) {
                            $firstCol = @($f.columns)[0].key
                            for ($n = 0; $n -lt $kept.Count; $n++) {
                                $txt = [regex]::Replace([string]$kept[$n].$firstCol, '^\s*\d+\s*[\.\)\-:]\s*', '')
                                $kept[$n] | Add-Member -NotePropertyName $firstCol -NotePropertyValue ("{0}. {1}" -f ($n + 1), $txt) -Force
                            }
                        }
                        if ($kept.Count -eq 0) { $kept = @([PSCustomObject]@{}) }
                        $payload.data | Add-Member -NotePropertyName $f.key -NotePropertyValue ([object[]]$kept) -Force
                    } elseif ($null -ne $f.empty_value -and [string]::IsNullOrWhiteSpace([string]$cur)) {
                        $payload.data | Add-Member -NotePropertyName $f.key -NotePropertyValue $f.empty_value -Force
                    }
                    if ($f.required_if -and -not [string]::IsNullOrWhiteSpace([string]$payload.data.($f.required_if)) -and [string]::IsNullOrWhiteSpace([string]$cur)) {
                        throw "El campo '$($f.label)' es obligatorio para la opción seleccionada."
                    }
                }

                # Variables derivadas de la plataforma
                $plat = [string]$payload.data.PLATAFORMA
                if (-not [string]::IsNullOrWhiteSpace($plat)) {
                    $plurals = @{ "vCMP Guest" = "vCMP Guests"; "Tenant" = "Tenants"; "F5 VE" = "F5 VE"; "equipo iSeries" = "equipos iSeries"; "chasis VIPRION" = "chasis VIPRION" }
                    $plural = if ($plurals.ContainsKey($plat)) { $plurals[$plat] } else { $plat }
                    $payload.data | Add-Member -NotePropertyName PLATAFORMA_PLURAL -NotePropertyValue $plural -Force
                    $payload.data | Add-Member -NotePropertyName PLATAFORMA_MAYUS -NotePropertyValue $plat.ToUpper() -Force
                    $payload.data | Add-Member -NotePropertyName PLATAFORMA_MAYUS_PLURAL -NotePropertyValue $plural.ToUpper() -Force
                }

                # Variantes (ej. HA "1 equipo por ventana" -> MOP Ventana 1 y Ventana 2)
                $variants = @([PSCustomObject]@{ suffix = ""; set = [PSCustomObject]@{} })
                if ($docDef.variants_by) {
                    $sel = [string]$payload.data.($docDef.variants_by.field)
                    $opt = $docDef.variants_by.options.$sel
                    if ($opt) { $variants = @($opt) }
                }

                $files = @()
                $nameTpl = if ($docDef.friendly_name_template) { $docDef.friendly_name_template } else { "MOP - {CLIENTE} {CASO}" }
                $vi = 0
                foreach ($variant in $variants) {
                $vi++
                $vdata = $payload.data | ConvertTo-Json -Depth 20 | ConvertFrom-Json
                foreach ($sp in $variant.set.PSObject.Properties) { $vdata | Add-Member -NotePropertyName $sp.Name -NotePropertyValue $sp.Value -Force }
                $friendly = ([regex]::Replace($nameTpl, '\{([A-Z_]+)\}', { param($m) [string]$vdata.($m.Groups[1].Value) }).Trim()) + [string]$variant.suffix

                $stamp = (Get-Date).ToString("yyyyMMdd_HHmmss")
                $baseName = (($friendly -replace '[^A-Za-z0-9_\-]', '_') -replace '_+', '_') + "_${stamp}_$vi"

                $docxFile = "${baseName}.docx"
                $pdfFile = "${baseName}.pdf"
                $docxFull = Join-Path $OutputDir $docxFile
                $pdfFull = Join-Path $OutputDir $pdfFile

                Invoke-DocxGeneration -TemplatePath $tplPath -OutputDocxPath $docxFull -Data $vdata

                $pdfOk = $false
                $pdfErr = $null
                if ($payload.generate_pdf) {
                    $pdfOk = Convert-DocxToPdfWindows -DocxPath $docxFull -PdfPath $pdfFull
                    if (-not $pdfOk) {
                        $pdfErr = "No se pudo convertir automáticamente con Word COM; en la VM Debian lo realiza LibreOffice Headless."
                    }
                }

                $files += [ordered]@{
                    friendly_name = $friendly
                    docx_url = "/api/download/$docxFile"
                    docx_filename = "$friendly.docx"
                    pdf_ready = $pdfOk
                    pdf_url = if ($pdfOk) { "/api/download/$pdfFile" } else { $null }
                    pdf_filename = if ($pdfOk) { "$friendly.pdf" } else { $null }
                    pdf_error = $pdfErr
                }
                }

                $first = $files[0]
                $respObj = [ordered]@{
                    status = "ok"
                    friendly_name = $first.friendly_name
                    docx_url = $first.docx_url
                    docx_filename = $first.docx_filename
                    pdf_ready = $first.pdf_ready
                    pdf_url = $first.pdf_url
                    pdf_filename = $first.pdf_filename
                    pdf_error = $first.pdf_error
                    files = $files
                } | ConvertTo-Json -Compress -Depth 6

                $bytes = [System.Text.Encoding]::UTF8.GetBytes($respObj)
                $res.ContentType = "application/json; charset=utf-8"
                $res.OutputStream.Write($bytes, 0, $bytes.Length)
            }
            elseif ($path.StartsWith("/api/download/")) {
                $fileName = [System.IO.Path]::GetFileName($path.Substring("/api/download/".Length))
                $filePath = Join-Path $OutputDir $fileName
                if (-not (Test-Path $filePath)) {
                    $res.StatusCode = 404
                } else {
                    $downloadAs = $req.QueryString["download_as"]
                    if ([string]::IsNullOrWhiteSpace($downloadAs)) { $downloadAs = $fileName }
                    $res.ContentType = if ($fileName.EndsWith(".pdf")) { "application/pdf" } else { "application/vnd.openxmlformats-officedocument.wordprocessingml.document" }
                    $res.AddHeader("Content-Disposition", "attachment; filename=`"$downloadAs`"")
                    $bytes = [System.IO.File]::ReadAllBytes($filePath)
                    $res.OutputStream.Write($bytes, 0, $bytes.Length)
                }
            }
            else {
                $relPath = if ($path -eq "/") { "index.html" } else { $path.TrimStart("/") }
                $localFile = Join-Path $StaticDir $relPath
                if (Test-Path $localFile -PathType Leaf) {
                    $ext = [System.IO.Path]::GetExtension($localFile).ToLower()
                    $res.ContentType = switch ($ext) {
                        ".html" { "text/html; charset=utf-8" }
                        ".css"  { "text/css; charset=utf-8" }
                        ".js"   { "application/javascript; charset=utf-8" }
                        ".png"  { "image/png" }
                        default { "application/octet-stream" }
                    }
                    $bytes = [System.IO.File]::ReadAllBytes($localFile)
                    $res.OutputStream.Write($bytes, 0, $bytes.Length)
                } else {
                    $res.StatusCode = 404
                }
            }
        } catch {
            $res.StatusCode = 500
            $errJson = @{ detail = $_.Exception.Message } | ConvertTo-Json -Compress
            $bytes = [System.Text.Encoding]::UTF8.GetBytes($errJson)
            $res.ContentType = "application/json; charset=utf-8"
            $res.OutputStream.Write($bytes, 0, $bytes.Length)
        } finally {
            $res.Close()
        }
    }
} finally {
    $listener.Stop()
}
